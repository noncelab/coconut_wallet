import 'dart:async';
import 'dart:io';

import 'package:coconut_wallet/core/bip/329/bip329_converter.dart';
import 'package:coconut_wallet/core/bip/329/bip329_record.dart';
import 'package:coconut_wallet/model/label/label_result.dart';
import 'package:coconut_wallet/model/utxo/utxo_state.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/repository/shared_preference/safety_store.dart';
import 'package:coconut_wallet/repository/shared_preference/shared_prefs_repository.dart';
import 'package:coconut_wallet/services/label_file_service.dart';
import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

class LabelExportViewModel extends ChangeNotifier {
  final WalletProvider _walletProvider;
  final LabelFileService _fileService;
  final Bip329Converter _converter;

  LabelExportViewModel({
    required WalletProvider walletProvider,
    LabelFileService fileService = const LabelFileService(),
    Bip329Converter converter = const Bip329Converter(),
  }) : _walletProvider = walletProvider,
       _fileService = fileService,
       _converter = converter;

  Future<List<File>> getImportableLabelFiles() async {
    return _fileService.getImportableLabelFiles();
  }

  List<Bip329Record> _getRecordsForWallet(int walletId) {
    final wallet = _walletProvider.getWalletById(walletId);
    final txMemos = _walletProvider.getAllTransactionMemos(walletId);
    final utxoStates = _walletProvider.getUtxoList(walletId);
    final utxoTags = _walletProvider.getUtxoTags(walletId);

    return _converter.generateRecordsForWallet(
      descriptor: wallet.descriptor,
      txMemos: txMemos.map((m) => (txHash: m.transactionHash, memo: m.memo)),
      utxoTags: utxoTags.map((t) => (name: t.name, utxoIds: t.utxoIdList.toList(), colorIndex: t.colorIndex)),
      lockedUtxoIds: utxoStates.where((u) => u.status == UtxoStatus.locked).map((u) => u.utxoId),
    );
  }

  /// Checks if a wallet has any exportable labels (transaction memos, utxo tags, or locked UTXOs).
  bool hasExportableLabelsForWallet(int walletId) {
    return _getRecordsForWallet(walletId).isNotEmpty;
  }

  /// Exports labels for a single wallet and saves to file. Returns XFile if labels exist.
  Future<XFile?> exportLabelsForWallet(int walletId) async {
    final records = _getRecordsForWallet(walletId);
    if (records.isEmpty) {
      return null;
    }

    final jsonLString = _converter.encodeToJsonL(records);
    final xFile = await _fileService.saveLabelFile(jsonLString);
    _recordMetadataExport([walletId], records);
    return xFile;
  }

  /// Exports labels for multiple wallets and returns single XFile.
  Future<LabelExportResult> exportLabelsForWallets(List<int> walletIds) async {
    final List<Bip329Record> allRecords = [];

    for (final walletId in walletIds) {
      allRecords.addAll(_getRecordsForWallet(walletId));
    }

    if (allRecords.isEmpty) {
      return LabelExportResult(xFile: null);
    }

    final jsonLString = _converter.encodeToJsonL(allRecords);
    final xFile = await _fileService.saveLabelFile(jsonLString);
    _recordMetadataExport(walletIds, allRecords);
    return LabelExportResult(xFile: xFile);
  }

  /// 파일을 만들지 않고 라벨 내용(JSONL)만 돌려준다. 내보낼 것이 없으면 null.
  /// 부른 쪽이 공유를 마친 뒤 [markExported]를 불러야 백업 기록이 남는다.
  ({String content, void Function() markExported})? buildLabelsForWallets(List<int> walletIds) {
    final records = [for (final walletId in walletIds) ..._getRecordsForWallet(walletId)];
    if (records.isEmpty) return null;
    return (content: _converter.encodeToJsonL(records), markExported: () => _recordMetadataExport(walletIds, records));
  }

  /// 메모·태그 백업 기준(Wallet Health 점검)은 라벨이 있는 지갑을 모두 내보냈을 때만 남긴다.
  /// 점검은 모든 지갑의 라벨 수와 비교하므로, 일부만 내보내면 이전 기록을 그대로 둔다
  void _recordMetadataExport(List<int> exportedWalletIds, List<Bip329Record> records) {
    final coversAllLabels = _walletProvider.walletItemList.every(
      (wallet) => exportedWalletIds.contains(wallet.id) || !hasExportableLabelsForWallet(wallet.id),
    );
    if (!coversAllLabels) return;
    unawaited(
      SafetyStore(SharedPrefsRepository())
          .recordMetadataExport(
            tagCount: records.where((r) => r.type == Bip329Type.output && (r.label?.isNotEmpty ?? false)).length,
            memoCount: records.where((r) => r.type == Bip329Type.tx && (r.label?.isNotEmpty ?? false)).length,
          )
          .catchError((_) {}),
    );
  }

  /// Exports labels for all wallets.
  Future<LabelExportResult> exportLabelsForAllWallets() async {
    final allWalletIds = _walletProvider.walletItemList.map((w) => w.id).toList();
    return exportLabelsForWallets(allWalletIds);
  }

  /// Builds export summary results for selected wallets.
  List<LabelExportResult> buildExportResults(List<int> walletIds, XFile xFile) {
    return walletIds.map((walletId) {
      final wallet = _walletProvider.getWalletById(walletId);
      return LabelExportResult(
        xFile: xFile,
        wallet: wallet,
        txMemoCount: _walletProvider.getAllTransactionMemos(walletId).where((m) => m.memo.isNotEmpty).length,
        utxoTagCount: _walletProvider.getUtxoTags(walletId).fold(0, (sum, tag) => sum + tag.utxoIdList.length),
        utxoLockCount: _walletProvider.getUtxoList(walletId).where((u) => u.status == UtxoStatus.locked).length,
      );
    }).toList();
  }

  Future<void> shareFiles(List<File> files, {Rect? sharePositionOrigin}) async {
    final xFiles = files.map((file) => _fileService.createXFileFromFile(file)).toList();
    await _fileService.shareFiles(xFiles, sharePositionOrigin: sharePositionOrigin);
  }

  Future<void> shareFile(XFile file, {Rect? sharePositionOrigin}) async {
    await _fileService.shareFile(file, sharePositionOrigin: sharePositionOrigin);
  }

  Future<void> deleteFiles(List<File> files) async {
    await _fileService.deleteFiles(files);
  }
}
