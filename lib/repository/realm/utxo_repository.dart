import 'package:coconut_lib/coconut_lib.dart' as lib;
import 'package:coconut_wallet/model/error/app_error.dart';
import 'package:coconut_wallet/model/utxo/utxo_state.dart';
import 'package:coconut_wallet/model/utxo/utxo_tag.dart';
import 'package:coconut_wallet/repository/realm/base_repository.dart';
import 'package:coconut_wallet/repository/realm/converter/utxo.dart';
import 'package:coconut_wallet/repository/realm/model/coconut_wallet_model.dart';
import 'package:coconut_wallet/repository/realm/service/realm_id_service.dart';
import 'package:coconut_wallet/utils/result.dart';
import 'package:coconut_wallet/utils/wallet_visual_style_util.dart';
import 'package:realm/realm.dart';

/// 선택된 UTXO의 상태를 나타내는 enum
enum SelectedUtxoExcludedStatus {
  used, // 일부 UTXO가 이미 사용됨
  locked, // 일부 UTXO가 잠금됨
}

typedef UtxoTagImportInfo = ({String tag, int? colorIndex});

const int _maxTagsPerUtxo = 5;

int _normalizeTagColorIndex(int colorIndex) {
  return WalletVisualStyleUtil.normalizePaletteIndex(colorIndex);
}

class UtxoRepository extends BaseRepository {
  UtxoRepository(super._realmManager);

  RealmResults<RealmIntegerId> _inflight(int walletId, String txid) =>
      realm.query<RealmIntegerId>(r'key BEGINSWITH $0', ['Inflight:$walletId:$txid:']);

  bool hasInflight(int walletId, String txid) {
    realm.refresh();
    return _inflight(walletId, txid).isNotEmpty;
  }

  Future<void> clearInflight(int walletId, String txid, {bool onlyIfMarked = false}) => realm.writeAsync(() {
    final notes = _inflight(walletId, txid);
    if (onlyIfMarked) {
      var hasOwnedInput = false;
      for (final note in notes) {
        final coin = realm.find<RealmUtxo>('$walletId:${note.key.split(':').last}');
        if (coin == null || coin.isDeleted) continue;
        hasOwnedInput = true;
        if (coin.status != 'outgoing') return;
        if (coin.spentByTransactionHash != txid && realm.find<RealmIntegerId>('Attempt:${coin.id}:$txid') == null) {
          return;
        }
      }
      if (!hasOwnedInput) return;
    }
    realm.deleteMany(notes);
  });

  ({bool hasInflight, bool needsConfirmation}) priorBroadcastState(int walletId, String txid) {
    realm.refresh();
    final hasInflight = _inflight(walletId, txid).isNotEmpty;
    return (
      hasInflight: hasInflight,
      needsConfirmation: hasInflight || realm.find<RealmIntegerId>('Unresolved:$walletId:$txid') != null,
    );
  }

  /// walletId로 RealmUtxoTag 목록을 쿼리하는 내부 메서드
  RealmResults<RealmUtxoTag> _queryUtxoTags(int walletId) {
    return realm.query<RealmUtxoTag>("walletId == '$walletId' SORT(createAt DESC)");
  }

  /// walletId 로 태그 목록 조회
  Result<List<UtxoTag>> getUtxoTags(int walletId) {
    return handleRealm<List<UtxoTag>>(() {
      return _queryUtxoTags(walletId).map(mapRealmUtxoTagToUtxoTag).toList();
    });
  }

  /// walletId 로 Realm 태그 목록 조회
  List<RealmUtxoTag> getRealmUtxoTags(int walletId) {
    return _queryUtxoTags(walletId).toList();
  }

  /// 동기화가 사용된 UTXO를 정리해도 전송 전에 선택한 태그를 원자적으로 승계한다.
  Future<Result<void>> applyInheritedTags(
    int walletId, {
    required List<String> sourceUtxoIds,
    required List<String> targetUtxoIds,
    required List<String> tagIds,
  }) async {
    return handleAsyncRealm(() async {
      final selectedTagIds = tagIds.toSet();
      final sourceIds = sourceUtxoIds.toSet();
      final targetIds = targetUtxoIds.toSet();

      await realm.writeAsync(() {
        if (selectedTagIds.length > _maxTagsPerUtxo) {
          throw ErrorCodes.withMessage(ErrorCodes.realmException, 'Too many inherited UTXO tags');
        }

        final tags = realm.query<RealmUtxoTag>(r'walletId == $0', [walletId]).toList();
        if (!tags.map((tag) => tag.id).toSet().containsAll(selectedTagIds)) {
          throw ErrorCodes.realmNotFound;
        }

        for (final targetId in targetIds) {
          final prospectiveTagCount =
              tags.where((tag) => selectedTagIds.contains(tag.id) || tag.utxoIdList.contains(targetId)).length;
          if (prospectiveTagCount > _maxTagsPerUtxo) {
            throw ErrorCodes.withMessage(ErrorCodes.realmException, 'Too many tags on an inherited UTXO');
          }
        }

        for (final tag in tags) {
          tag.utxoIdList.removeWhere(sourceIds.contains);
          if (selectedTagIds.contains(tag.id)) {
            for (final targetId in targetIds) {
              if (!tag.utxoIdList.contains(targetId)) {
                tag.utxoIdList.add(targetId);
              }
            }
          }
        }
      });
    });
  }

  /// walletId 로 조회된 태그 목록에서 utxoId($txHash$Index)를 포함하고 있는 태그 목록 조회
  Result<List<UtxoTag>> getUtxoTagsByTxHash(int walletId, String utxoId) {
    return handleRealm<List<UtxoTag>>(() {
      final tags = realm.query<RealmUtxoTag>("walletId == '$walletId' SORT(createAt DESC)");

      return tags.where((tag) => tag.utxoIdList.contains(utxoId)).map(mapRealmUtxoTagToUtxoTag).toList();
    });
  }

  /// 태그 추가
  Result<UtxoTag> createUtxoTag(String id, int walletId, String name, int colorIndex) {
    return handleRealm<UtxoTag>(() {
      final tag = RealmUtxoTag(id, walletId, name, colorIndex, DateTime.now());
      realm.write(() {
        realm.add(tag);
      });
      return mapRealmUtxoTagToUtxoTag(tag);
    });
  }

  /// id 로 조회된 태그의 속성 업데이트
  Result<UtxoTag> updateUtxoTag(String id, String name, int colorIndex) {
    return handleRealm<UtxoTag>(() {
      final tags = realm.query<RealmUtxoTag>("id == '$id'");

      if (tags.isEmpty) {
        throw ErrorCodes.realmNotFound;
      }

      final tag = tags.first;

      realm.write(() {
        tag.name = name;
        tag.colorIndex = colorIndex;
      });
      return mapRealmUtxoTagToUtxoTag(tag);
    });
  }

  /// id 로 조회된 태그 삭제
  Result<UtxoTag> deleteUtxoTag(String id) {
    return handleRealm<UtxoTag>(() {
      final tag = realm.find<RealmUtxoTag>(id);

      if (tag == null) {
        throw ErrorCodes.realmNotFound;
      }

      final removeTag = mapRealmUtxoTagToUtxoTag(tag);

      realm.write(() {
        realm.delete(tag);
      });

      return removeTag;
    });
  }

  /// utxoIdList 변경
  /// - [walletId] 목록 검색
  /// - [utxoId] Utxo Id
  /// - [newUtxoTags] 추가할 UtxoTag 목록
  /// - [selectedTagNames] 선택된 태그명 목록
  Result<bool> createTagAndUpdateTagsOfUtxo(
    int walletId,
    String utxoId,
    List<UtxoTag> newUtxoTags,
    List<String> selectedTagNames,
  ) {
    return handleRealm<bool>(() {
      realm.write(() {
        // 새로운 태그 추가
        final now = DateTime.now();
        for (var utxoTag in newUtxoTags) {
          final tag = RealmUtxoTag(utxoTag.id, walletId, utxoTag.name, utxoTag.colorIndex, now);
          realm.add(tag);
        }

        // 태그 적용
        final tags = realm.query<RealmUtxoTag>("walletId == '$walletId'");
        for (var tag in tags) {
          if (selectedTagNames.contains(tag.name)) {
            // 태그 이름이 선택된 경우
            if (!tag.utxoIdList.contains(utxoId)) {
              // 해당 태그의 utxoIdList에 utxoId가 없는 경우
              tag.utxoIdList.add(utxoId);
            }
          } else {
            tag.utxoIdList.remove(utxoId);
          }
        }
      });

      return true;
    });
  }

  /// utxo tag의 utxoIdList 변경
  /// - [walletId] 목록 검색
  /// - [utxoId] 업데이트할 Utxo Id
  /// - [selectedTagNames] 선택된 태그명 목록
  Result<bool> updateUtxoTagList(int walletId, String utxoId, List<String> selectedTagNames) {
    return handleRealm<bool>(() {
      realm.write(() {
        // 적용된 태그
        final tags = realm.query<RealmUtxoTag>(r'walletId == $0', [walletId]);
        for (var tag in tags) {
          final shouldHaveTag = selectedTagNames.contains(tag.name);
          final alreadyHasTag = tag.utxoIdList.contains(utxoId);

          if (shouldHaveTag && !alreadyHasTag) {
            // 태그가 있어야 하는데 없는 경우 - 추가
            tag.utxoIdList.add(utxoId);
          } else if (!shouldHaveTag && alreadyHasTag) {
            // 태그가 없어야 하는데 있는 경우 - 제거
            tag.utxoIdList.remove(utxoId);
          }
        }
      });

      return true;
    });
  }

  Future<Result<void>> addUtxoToTag(int walletId, String tagName, String utxoId, {int? colorIndex}) async {
    return handleAsyncRealm(() async {
      await realm.writeAsync(() {
        final existingTags = realm.query<RealmUtxoTag>(r'walletId == $0', [walletId]).toList();
        final attachedTagCount = existingTags.where((tag) => tag.utxoIdList.contains(utxoId)).length;
        var tag = existingTags.where((tag) => tag.name == tagName).firstOrNull;
        final isAlreadyAttached = tag?.utxoIdList.contains(utxoId) ?? false;

        if (!isAlreadyAttached && attachedTagCount >= _maxTagsPerUtxo) {
          return;
        }

        if (tag == null) {
          int newColorIndex;
          if (colorIndex != null) {
            newColorIndex = _normalizeTagColorIndex(colorIndex);
          } else {
            final usedColorIndexes = existingTags.map((t) => t.colorIndex).toSet();

            newColorIndex = 0;
            while (usedColorIndexes.contains(newColorIndex)) {
              newColorIndex++;
            }
          }

          tag = RealmUtxoTag(Uuid.v4().toString(), walletId, tagName, newColorIndex, DateTime.now());
          realm.add(tag);
        }

        if (colorIndex != null) {
          final normalizedColorIndex = _normalizeTagColorIndex(colorIndex);
          if (tag.colorIndex != normalizedColorIndex) {
            tag.colorIndex = normalizedColorIndex;
          }
        }

        if (!tag.utxoIdList.contains(utxoId)) {
          tag.utxoIdList.add(utxoId);
        }
      });
    });
  }

  Future<Result<void>> addUtxosToTags(int walletId, Map<String, Set<UtxoTagImportInfo>> utxoTags) async {
    if (utxoTags.isEmpty) return Result.success(null);

    return handleAsyncRealm(() async {
      await realm.writeAsync(() {
        final existingTags = realm.query<RealmUtxoTag>(r'walletId == $0', [walletId]).toList();
        final tagsByName = {for (final tag in existingTags) tag.name: tag};
        final usedColorIndexes = existingTags.map((tag) => tag.colorIndex).toSet();
        final attachedTagNamesByUtxoId = <String, Set<String>>{};
        for (final tag in existingTags) {
          for (final utxoId in tag.utxoIdList) {
            attachedTagNamesByUtxoId.putIfAbsent(utxoId, () => {}).add(tag.name);
          }
        }

        int nextAvailableColorIndex() {
          var colorIndex = 0;
          while (usedColorIndexes.contains(colorIndex)) {
            colorIndex++;
          }
          usedColorIndexes.add(colorIndex);
          return colorIndex;
        }

        for (final entry in utxoTags.entries) {
          final utxoId = entry.key;
          final attachedTagNames = attachedTagNamesByUtxoId.putIfAbsent(utxoId, () => {});

          for (final tagInfo in entry.value) {
            var tag = tagsByName[tagInfo.tag];
            final isAlreadyAttached = attachedTagNames.contains(tagInfo.tag);

            if (!isAlreadyAttached && attachedTagNames.length >= _maxTagsPerUtxo) {
              continue;
            }

            if (tag == null) {
              final colorIndex =
                  tagInfo.colorIndex == null ? nextAvailableColorIndex() : _normalizeTagColorIndex(tagInfo.colorIndex!);
              if (tagInfo.colorIndex != null) {
                usedColorIndexes.add(colorIndex);
              }

              tag = RealmUtxoTag(Uuid.v4().toString(), walletId, tagInfo.tag, colorIndex, DateTime.now());
              realm.add(tag);
              tagsByName[tagInfo.tag] = tag;
            }

            if (tagInfo.colorIndex != null) {
              final normalizedColorIndex = _normalizeTagColorIndex(tagInfo.colorIndex!);
              if (tag.colorIndex != normalizedColorIndex) {
                tag.colorIndex = normalizedColorIndex;
              }
            }

            if (!tag.utxoIdList.contains(utxoId)) {
              tag.utxoIdList.add(utxoId);
              attachedTagNames.add(tagInfo.tag);
            }
          }
        }
      });
    });
  }

  int _reservationNumber(int walletId) => realm.find<RealmIntegerId>('Reservation:$walletId')?.value ?? 0;
  int getReservationNumber(int walletId) {
    realm.refresh();
    return _reservationNumber(walletId);
  }

  void _reserve(int walletId) =>
      realm.add(RealmIntegerId('Reservation:$walletId', _reservationNumber(walletId) + 1), update: true);

  Iterable<String> _inputIds(lib.Transaction tx) =>
      tx.inputs.map((input) => getUtxoId(input.transactionHash, input.index));

  Future<bool> recordBroadcastAttempt(int walletId, lib.Transaction tx, {required bool ended}) => realm.writeAsync(() {
    if (realm.find<RealmWalletBase>(walletId) == null) return false;
    final txid = tx.transactionHash;
    if (ended && realm.find<RealmIntegerId>('Broadcast:$walletId:$txid') == null) return false;
    _reserve(walletId);
    final now = DateTime.now().millisecondsSinceEpoch;
    realm.add(RealmIntegerId('Broadcast:$walletId:$txid', ended ? now : -1), update: true);
    if (!ended) {
      for (final id in _inputIds(tx)) {
        realm.add(RealmIntegerId('Inflight:$walletId:$txid:$id', now), update: true);
      }
    }
    return true;
  });
  bool broadcastEndedBefore(int walletId, String txid, DateTime before, {bool recoverInterrupted = false}) {
    realm.refresh();
    if (recoverInterrupted && realm.find<RealmIntegerId>('Broadcast:$walletId:$txid')?.value == -1) {
      realm.write(() {
        final attempt = realm.find<RealmIntegerId>('Broadcast:$walletId:$txid');
        if (attempt?.value == -1) attempt!.value = DateTime.now().millisecondsSinceEpoch;
      });
    }
    final ended = realm.find<RealmIntegerId>('Broadcast:$walletId:$txid')?.value;
    // No local broadcast means a history-discovered spend; listunspent can restore it as on develop.
    return ended == null || (ended >= 0 && ended <= before.millisecondsSinceEpoch);
  }

  bool hasUnresolvedSend(int walletId, {String? exceptTxid}) => unresolvedSends(walletId, exceptTxid).isNotEmpty;

  RealmResults<RealmIntegerId> unresolvedSends(int walletId, String? exceptTxid) {
    if (!realm.isInTransaction) realm.refresh();
    return realm.query<RealmIntegerId>(r'key BEGINSWITH $0 AND key != $1', [
      'Unresolved:$walletId:',
      'Unresolved:$walletId:$exceptTxid',
    ]);
  }

  Future<void> recoverInterruptedBroadcasts() async {
    final notes = realm.query<RealmIntegerId>(r'key BEGINSWITH $0', ['Inflight:']);
    if (notes.isEmpty) return;
    await realm.writeAsync(() => _recoverBroadcastsInWrite(notes, restarted: true));
  }

  void recoverWalletBroadcastsInWrite(int walletId) {
    final notes = realm.query<RealmIntegerId>(r'key BEGINSWITH $0', ['Inflight:$walletId:']);
    _recoverBroadcastsInWrite(notes, restarted: false);
  }

  void _recoverBroadcastsInWrite(RealmResults<RealmIntegerId> notes, {required bool restarted}) {
    final inputs = <(int, String), List<String>>{};
    for (final note in notes) {
      final parts = note.key.split(':');
      (inputs[(int.parse(parts[1]), parts[2])] ??= []).add(parts[3]);
    }
    for (final entry in inputs.entries) {
      final (walletId, txid) = entry.key;
      _markInputsInWrite(walletId, txid, entry.value, unresolved: true, restarted: restarted);
    }
    realm.deleteMany(notes);
  }

  static void clearSendStateInWrite(Realm realm, int walletId, {bool unresolved = false}) {
    realm.deleteMany(
      realm.query<RealmIntegerId>(r'key == $0 OR key BEGINSWITH $1 OR key BEGINSWITH $2 OR key BEGINSWITH $3', [
        'Reservation:$walletId',
        'Broadcast:$walletId:',
        'Attempt:$walletId:',
        'Inflight:$walletId:',
      ]),
    );
    if (unresolved) realm.deleteMany(realm.query<RealmIntegerId>(r'key BEGINSWITH $0', ['Unresolved:$walletId:']));
  }

  List<UtxoState> getReservedUtxos(int walletId) =>
      getUtxosByStatus(walletId, UtxoStatus.outgoing).where((u) => u.spentByTransactionHash != null).toList();

  Set<String> getLocalSpenders(int walletId, UtxoState utxo) => {
    if (utxo.spentByTransactionHash != null) utxo.spentByTransactionHash!,
    ...realm
        .query<RealmIntegerId>(r'key BEGINSWITH $0', ['Attempt:$walletId:${utxo.utxoId}:'])
        .map((row) => row.key.split(':').last),
  };

  bool hasLocalAttempt(int walletId, String txid) =>
      realm.query<RealmIntegerId>(r'key BEGINSWITH $0 AND key ENDSWITH $1', [
        'Attempt:$walletId:',
        ':$txid',
      ]).isNotEmpty;

  void _clearCoinAttempts(String id) =>
      realm.deleteMany(realm.query<RealmIntegerId>(r'key BEGINSWITH $0', ['Attempt:$id:']));

  static void clearTxSendStateInWrite(Realm realm, int walletId, String txid, {bool finalSpend = false}) {
    final prefix = 'Attempt:$walletId:';
    final attempts = realm.query<RealmIntegerId>(r'key BEGINSWITH $0 AND key ENDSWITH $1', [prefix, ':$txid']).toList();
    for (final attempt in attempts) {
      final coinId = attempt.key.substring('Attempt:'.length, attempt.key.length - txid.length - 1);
      final coin = realm.find<RealmUtxo>(coinId);
      if (finalSpend || coin == null || coin.spentByTransactionHash == txid) realm.delete(attempt);
    }
    realm.deleteMany(realm.query<RealmIntegerId>(r'key == $0', ['Unresolved:$walletId:$txid']));
  }

  static void clearUnusedBroadcasts(Realm realm, int walletId, Iterable<String> txids) {
    final broadcasts = realm.query<RealmIntegerId>(r'key IN $0', [
      txids.map((txid) => 'Broadcast:$walletId:$txid').toList(),
    ]);
    if (broadcasts.isEmpty) return;
    final candidates = broadcasts.map((row) => row.key.split(':').last).toList();
    const coinQuery = r'walletId == $0 AND isDeleted == false AND spentByTransactionHash IN $1';
    final prefix = 'Attempt:$walletId:';
    final used = {
      for (final coin in realm.query<RealmUtxo>(coinQuery, [walletId, candidates])) coin.spentByTransactionHash,
      for (final txid in candidates)
        if (realm.query<RealmIntegerId>(r'key BEGINSWITH $0 AND key ENDSWITH $1', [prefix, ':$txid']).isNotEmpty) txid,
    };
    realm.deleteMany(broadcasts.where((row) => !used.contains(row.key.split(':').last)));
  }

  /// 모든 UTXO 추가
  Future<Result<bool>> addAllUtxos(
    int walletId,
    List<UtxoState> utxos, {
    ({int number, Map<String, String> outpoints, bool Function() current})? release,
  }) async {
    realm.refresh();
    return handleAsyncRealm<bool>(() async {
      final existingUtxos = realm.query<RealmUtxo>(r'walletId == $0', [walletId]);

      // v9 개발 과정에서 outpoint만 primary key로 저장된 데이터도 정리한다.
      // 배포 사용자는 v9 마이그레이션에서 초기화되지만, 이미 v9 DB를 사용 중인
      // 개발 기기는 마이그레이션이 다시 실행되지 않으므로 동기화 시 복구가 필요하다.
      final legacyUtxos =
          existingUtxos.where((utxo) => utxo.id != getRealmUtxoId(walletId, utxo.transactionHash, utxo.index)).toList();

      final existingUtxoMap = Map<String, RealmUtxo>.fromEntries(
        existingUtxos
            .where((utxo) => !legacyUtxos.contains(utxo))
            .map((realmUtxo) => MapEntry(getUtxoId(realmUtxo.transactionHash, realmUtxo.index), realmUtxo)),
      );
      final newUtxos =
          utxos
              .where((utxo) => !existingUtxoMap.containsKey(utxo.utxoId))
              .map((utxo) => mapUtxoToRealmUtxo(walletId, utxo))
              .toList();

      final toUpdateUtxos =
          utxos
              .where((utxo) => existingUtxoMap.containsKey(utxo.utxoId))
              .map((utxo) => mapUtxoToRealmUtxo(walletId, utxo))
              .toList();

      await realm.writeAsync(() {
        final released = <String>{};
        final allowed =
            release != null && release.number == _reservationNumber(walletId) && release.current()
                ? release.outpoints
                : const <String, String>{};
        realm.deleteMany(legacyUtxos);
        for (final toUpdateUtxo in [...newUtxos, ...toUpdateUtxos]) {
          final existingUtxo = realm.find<RealmUtxo>(toUpdateUtxo.id);
          if (existingUtxo == null) {
            realm.add(toUpdateUtxo);
            continue;
          }
          if (existingUtxo.isDeleted) {
            if (toUpdateUtxo.blockHeight > 0 && existingUtxo.spentByTransactionHash == null) {
              existingUtxo.isDeleted = false;
              existingUtxo.blockHeight = toUpdateUtxo.blockHeight;
              existingUtxo.timestamp = toUpdateUtxo.timestamp;
              existingUtxo.status = toUpdateUtxo.status;
            }
            continue;
          }
          final reserved = existingUtxo.status == 'outgoing' && existingUtxo.spentByTransactionHash != null;
          final releaseMatches =
              allowed[existingUtxo.id] == existingUtxo.spentByTransactionHash && toUpdateUtxo.status != 'outgoing';
          if (!reserved || releaseMatches) {
            if (reserved) released.addAll(getLocalSpenders(walletId, mapRealmToUtxoState(existingUtxo)));
            existingUtxo.blockHeight = toUpdateUtxo.blockHeight;
            existingUtxo.timestamp = toUpdateUtxo.timestamp;
            if (existingUtxo.status != 'locked' || toUpdateUtxo.status != 'unspent') {
              existingUtxo.status = toUpdateUtxo.status;
            }
            existingUtxo.spentByTransactionHash = toUpdateUtxo.spentByTransactionHash;
            if (reserved && releaseMatches) _clearCoinAttempts(existingUtxo.id);
          }
        }
        realm.addAll<RealmUtxo>(newUtxos.where((utxo) => realm.find<RealmUtxo>(utxo.id) == null));
        clearUnusedBroadcasts(realm, walletId, released);
      });

      return true;
    });
  }

  // UTXO 상태를 "출금 중(outgoing)"으로 표시
  Future<bool> _markUtxoAsOutgoing(int walletId, String utxoId, String pendingTxHash, int? number) async {
    final utxoToMark = realm.find<RealmUtxo>('$walletId:$utxoId');
    if (utxoToMark == null) return true;
    return realm.writeAsync(() {
      if (!utxoToMark.isValid || utxoToMark.isDeleted) return true;
      if (number != null &&
          number != _reservationNumber(walletId) &&
          utxoToMark.status == 'outgoing' &&
          utxoToMark.spentByTransactionHash != pendingTxHash) {
        return false;
      }
      final previous = utxoToMark.spentByTransactionHash;
      if (previous != null && previous != pendingTxHash) {
        realm.add(RealmIntegerId('Attempt:${utxoToMark.id}:$previous', 0), update: true);
      }
      utxoToMark.status = utxoStatusToString(UtxoStatus.outgoing);
      utxoToMark.spentByTransactionHash = pendingTxHash;
      if (realm.query<RealmTransaction>(r'walletId == $0 AND transactionHash == $1', [
        walletId,
        pendingTxHash,
      ]).isNotEmpty) {
        realm.deleteMany(realm.query<RealmIntegerId>(r'key == $0', ['Attempt:${utxoToMark.id}:$pendingTxHash']));
      }
      return true;
    });
  }

  List<UtxoState> getUtxoStateList(int walletId) {
    realm.refresh();
    final realmUtxos = realm.query<RealmUtxo>(r'walletId == $0 AND isDeleted == false', [walletId]);
    return realmUtxos.map((e) => mapRealmToUtxoState(e)).toList();
  }

  // 특정 상태의 UTXO 목록만 조회
  List<UtxoState> getUtxosByStatus(int walletId, UtxoStatus status) {
    realm.refresh();
    final statusStr = utxoStatusToString(status);
    final realmUtxos = realm.query<RealmUtxo>(r'walletId == $0 AND status == $1 AND isDeleted == false', [
      walletId,
      statusStr,
    ]);
    return realmUtxos.map((e) => mapRealmToUtxoState(e)).toList();
  }

  /// 특정 UTXO 조회
  UtxoState? getUtxoState(int walletId, String utxoId, {bool includeDeleted = false}) {
    realm.refresh();
    final realmUtxo =
        realm.query<RealmUtxo>(
          includeDeleted ? r'walletId == $0 AND id == $1' : r'walletId == $0 AND id == $1 AND isDeleted == false',
          [walletId, '$walletId:$utxoId'],
        ).firstOrNull;

    if (realmUtxo == null) {
      return null;
    }

    return mapRealmToUtxoState(realmUtxo);
  }

  Future<Result<void>> toggleUtxoLockStatus(int walletId, String utxoId) async {
    return handleAsyncRealm(() async {
      final utxo =
          realm.query<RealmUtxo>(r'walletId == $0 AND id == $1 AND isDeleted == false', [
            walletId,
            '$walletId:$utxoId',
          ]).firstOrNull;

      if (utxo == null) return;

      await realm.writeAsync(() {
        if (utxo.status == utxoStatusToString(UtxoStatus.locked)) {
          utxo.status = utxoStatusToString(UtxoStatus.unspent);
        } else if (utxo.status == utxoStatusToString(UtxoStatus.unspent)) {
          utxo.status = utxoStatusToString(UtxoStatus.locked);
        }
      });
    });
  }

  Future<Result<void>> lockAllUtxos(int walletId, List<String> utxoIds) async {
    if (utxoIds.isEmpty) return Result.success(null);
    return handleAsyncRealm(() async {
      final realmUtxoIds = utxoIds.map((utxoId) => '$walletId:$utxoId').toList();
      final utxosToLock =
          realm
              .query<RealmUtxo>(r'walletId == $0 AND id IN $1 AND isDeleted == false', [walletId, realmUtxoIds])
              .where((u) => u.status != utxoStatusToString(UtxoStatus.locked))
              .toList();

      if (utxosToLock.isEmpty) return;

      final lockedStr = utxoStatusToString(UtxoStatus.locked);
      await realm.writeAsync(() {
        for (final utxo in utxosToLock) {
          if (!utxo.isValid || utxo.isDeleted) continue;
          if (utxo.status == 'outgoing') {
            final id = getUtxoId(utxo.transactionHash, utxo.index);
            realm.add(RealmPendingUtxoLock(utxo.id, walletId, id), update: true);
          } else if (utxo.status == 'unspent' || utxo.status == 'incoming') {
            utxo.status = lockedStr;
          }
        }
      });
    });
  }

  /// 재동기화 시작 전 호출. 잠금된 UTXO id 집합을 메모리로만 반환한다(Realm에 저장하지 않음).
  Set<String> snapshotLockedUtxoIds(int walletId) {
    return getUtxosByStatus(walletId, UtxoStatus.locked).map((u) => u.utxoId).toSet();
  }

  /// 재동기화 완료 후 호출. 스냅샷 중 새로 동기화된 상태가 unspent인 것만 다시 locked로 되돌린다.
  /// 이미 spent/incoming으로 바뀐 UTXO는 절대 강제로 잠그지 않는다.
  Future<void> restoreLockedUtxos(int walletId, Set<String> lockedUtxoIdsSnapshot) async {
    if (lockedUtxoIdsSnapshot.isEmpty) return;

    final realmUtxoIds = lockedUtxoIdsSnapshot.map((utxoId) => '$walletId:$utxoId').toList();
    final toRelock = realm.query<RealmUtxo>(r'walletId == $0 AND id IN $1 AND status == $2 AND isDeleted == false', [
      walletId,
      realmUtxoIds,
      utxoStatusToString(UtxoStatus.unspent),
    ]);

    if (toRelock.isEmpty) return;

    await realm.writeAsync(() {
      for (final utxo in toRelock) {
        utxo.status = utxoStatusToString(UtxoStatus.locked);
      }
    });
  }

  /// 앱 업데이트 마이그레이션에서 보관한 잠금 설정을 최신 UTXO 동기화 결과에 적용한다.
  /// 잠금 복원이 확인된 항목만 제거하고, 미조회·미확정 항목은 다음 동기화를 위해 유지한다.
  Future<void> restorePendingUtxoLocks(int walletId) async {
    await realm.writeAsync(() {
      final pendingLocks = realm.query<RealmPendingUtxoLock>(r'walletId == $0', [walletId]).toList();
      for (final pendingLock in pendingLocks) {
        final utxo = realm.find<RealmUtxo>(pendingLock.id);
        if (utxo == null || utxo.walletId != walletId || utxo.isDeleted) continue;

        if (utxo.status == utxoStatusToString(UtxoStatus.unspent)) {
          utxo.status = utxoStatusToString(UtxoStatus.locked);
        }
        if (utxo.status == utxoStatusToString(UtxoStatus.locked)) {
          realm.delete(pendingLock);
        }
      }
    });
  }

  Future<void> updateUtxoStatus(int walletId, List<String> utxoList, UtxoStatus status) async {
    final statusStr = utxoStatusToString(status);
    final realmUtxoIds = utxoList.map((utxoId) => '$walletId:$utxoId').toList();
    final utxosToUpdate = realm.query<RealmUtxo>(r'walletId == $0 AND id IN $1 AND isDeleted == false', [
      walletId,
      realmUtxoIds,
    ]);

    if (utxosToUpdate.isEmpty) return;

    await realm.writeAsync(() {
      for (var utxo in utxosToUpdate) {
        if (utxo.status == 'unspent' || utxo.status == 'locked') utxo.status = statusStr;
      }
    });
  }

  Set<String> _deleteCoinsInWrite(int walletId, RealmResults<RealmUtxo> coins, {String? spentBy}) {
    final ids = coins.map((coin) => coin.id).toSet();
    final wallet = realm.query<RealmIntegerId>(r'key BEGINSWITH $0', ['Attempt:$walletId:']);
    // Read the wallet's Attempt rows or query each coin's prefix, whichever is smaller.
    final attempts =
        wallet.length <= ids.length
            ? wallet.where((a) => ids.contains(a.key.substring('Attempt:'.length, a.key.lastIndexOf(':')))).toList()
            : ids.expand((id) => realm.query<RealmIntegerId>(r'key BEGINSWITH $0', ['Attempt:$id:'])).toList();
    final spenders = {
      for (final coin in coins)
        if (coin.spentByTransactionHash != null) coin.spentByTransactionHash!,
      for (final attempt in attempts) attempt.key.split(':').last,
    };
    realm.deleteMany(attempts);
    realm.deleteMany(realm.query<RealmPendingUtxoLock>(r'id IN $0', [ids.toList()]));
    for (final coin in coins) {
      coin.isDeleted = true;
      coin.spentByTransactionHash = spentBy;
    }
    return spenders;
  }

  Future<void> deleteUtxoList(
    int walletId,
    List<String> utxoIds, {
    bool preserveUnresolved = false,
    String? spentBy,
  }) async {
    final realmUtxoIds = utxoIds.map((utxoId) => '$walletId:$utxoId').toList();
    final utxosToDelete = realm.query<RealmUtxo>(r'walletId == $0 AND id IN $1', [walletId, realmUtxoIds]);

    if (utxosToDelete.isEmpty) return;

    final deletedIds = utxosToDelete.map((e) => getUtxoId(e.transactionHash, e.index)).toList();

    await realm.writeAsync(() {
      final spenders = _deleteCoinsInWrite(walletId, utxosToDelete, spentBy: spentBy);
      if (!preserveUnresolved) {
        for (final txid in spenders) {
          clearTxSendStateInWrite(realm, walletId, txid, finalSpend: true);
        }
      }
      clearUnusedBroadcasts(realm, walletId, spenders);

      final tags = realm.query<RealmUtxoTag>(r'walletId == $0', [walletId]);
      for (var tag in tags) {
        if (tag.utxoIdList.isEmpty) continue;
        tag.utxoIdList.removeWhere((id) => deletedIds.contains(id));
      }
    });
  }

  Future<void> deleteUtxosByReplacedTransactionHashSet(int walletId, Set<String> replacedTxHashSet) async {
    final utxosToDelete = realm.query<RealmUtxo>(r'walletId == $0 AND transactionHash IN $1', [
      walletId,
      replacedTxHashSet,
    ]);

    if (utxosToDelete.isEmpty) return;

    final deletedIds = utxosToDelete.map((e) => getUtxoId(e.transactionHash, e.index)).toList();

    await realm.writeAsync(() {
      final spenders = _deleteCoinsInWrite(walletId, utxosToDelete);
      clearUnusedBroadcasts(realm, walletId, spenders);

      final tags = realm.query<RealmUtxoTag>(r'walletId == $0', [walletId]);
      for (var tag in tags) {
        if (tag.utxoIdList.isEmpty) continue;
        tag.utxoIdList.removeWhere((id) => deletedIds.contains(id));
      }
    });
  }

  Future<bool> markUtxoAsOutgoing(int walletId, lib.Transaction transaction, {int? reservationNumber}) async {
    var matched = true;

    /// 트랜잭션에 사용된 UTXO의 상태를 업데이트합니다.
    for (var input in transaction.inputs) {
      // UTXO 소유 지갑 ID 찾기
      final utxoId = getUtxoId(input.transactionHash, input.index);
      final utxo = getUtxoState(walletId, utxoId);

      // UTXO가 자기 자신을 참조하지 않는지 확인
      if (utxo?.spentByTransactionHash == transaction.transactionHash) {
        continue;
      }

      if (utxo == null) {
        continue;
      }

      // UTXO를 outgoing 상태로 표시하고 RBF 관련 정보 저장
      if (!await _markUtxoAsOutgoing(walletId, utxoId, transaction.transactionHash, reservationNumber)) matched = false;
    }
    return matched;
  }

  bool _recorded(int walletId, String txid) =>
      realm.query<RealmTransaction>(r'walletId == $0 AND transactionHash == $1', [walletId, txid]).isNotEmpty;

  Future<bool> markUnspentInputsAsOutgoing(
    int walletId,
    lib.Transaction transaction, {
    bool unresolved = false,
    Map<String, int> approvedWarnings = const {},
    bool dispatchNoteConsumed = false,
  }) => realm.writeAsync(() {
    final txid = transaction.transactionHash;
    final notes = _inflight(walletId, txid);
    final hadNote = notes.isNotEmpty;
    _markInputsInWrite(walletId, txid, _inputIds(transaction), unresolved: unresolved);
    if (approvedWarnings.isNotEmpty && (hadNote || dispatchNoteConsumed)) {
      realm.deleteMany(unresolvedSends(walletId, txid).where((m) => approvedWarnings[m.key] == m.value).toList());
    }
    realm.deleteMany(notes);
    return hadNote;
  });

  void _markInputsInWrite(
    int walletId,
    String txid,
    Iterable<String> inputIds, {
    required bool unresolved,
    bool restarted = false,
  }) {
    if (realm.find<RealmWalletBase>(walletId) == null) return;
    _reserve(walletId);
    if (unresolved) {
      final now = DateTime.now();
      final warning = 'Unresolved:$walletId:$txid';
      if (!_recorded(walletId, txid) && realm.find<RealmIntegerId>(warning) == null) {
        realm.add(RealmIntegerId(warning, now.microsecondsSinceEpoch));
      }
      final key = 'Broadcast:$walletId:$txid';
      final clock = realm.find<RealmIntegerId>(key);
      if (clock == null || (restarted && clock.value == -1)) {
        realm.add(RealmIntegerId(key, now.millisecondsSinceEpoch), update: true);
      }
    }
    for (final id in inputIds) {
      final row = realm.find<RealmUtxo>('$walletId:$id');
      if (row == null || row.isDeleted) continue;
      if (row.status == 'outgoing') {
        // Keep the predecessor for RBF detection and every later local attempt's release deadline.
        if (row.spentByTransactionHash != null && row.spentByTransactionHash != txid) {
          realm.add(RealmIntegerId('Attempt:${row.id}:$txid', 0), update: true);
        }
        continue;
      }
      if (!['unspent', 'incoming', 'locked'].contains(row.status)) continue;
      if (row.status == 'locked') {
        realm.add(RealmPendingUtxoLock(row.id, walletId, id), update: true);
      }
      row.status = 'outgoing';
      row.spentByTransactionHash = txid;
    }
    clearUnusedBroadcasts(realm, walletId, [txid]);
  }

  Future<void> deleteUtxosByTransaction(int walletId, lib.Transaction transaction) async {
    final utxoIds = transaction.inputs.map((input) => getUtxoId(input.transactionHash, input.index)).toList();

    await deleteUtxoList(walletId, utxoIds, spentBy: transaction.transactionHash);
  }

  /// 선택된 UTXO의 상태를 확인하고 유효한 UTXO 목록과 제외된 상태를 반환
  /// - 사용 가능한 UTXO만 validUtxoList에 포함
  /// - 사용되었거나 잠긴 UTXO가 있으면 excludedStatus에 해당 상태 반환
  (List<UtxoState> validUtxoList, SelectedUtxoExcludedStatus? excludedStatus) getValidatedSelectedUtxoList(
    int walletId,
    List<String> selectedUtxoIds, {
    String? spendingTxid,
  }) {
    if (selectedUtxoIds.isEmpty) return ([], null);

    final utxoList = getUtxoStateList(walletId);

    final List<UtxoState> validatedList = [];
    final Set<String> foundIds = {};
    bool hasLocked = false;

    for (final utxo in utxoList) {
      if (selectedUtxoIds.contains(utxo.utxoId)) {
        if (utxo.status == UtxoStatus.outgoing &&
            (spendingTxid == null || utxo.spentByTransactionHash != spendingTxid)) {
          continue;
        }

        if (utxo.status == UtxoStatus.locked) {
          hasLocked = true;
        } else {
          validatedList.add(utxo);
        }
        foundIds.add(utxo.utxoId);
      }
    }

    final bool hasUsed = foundIds.length < selectedUtxoIds.length;

    SelectedUtxoExcludedStatus? excludedStatus;
    if (hasUsed) {
      excludedStatus = SelectedUtxoExcludedStatus.used;
    } else if (hasLocked) {
      excludedStatus = SelectedUtxoExcludedStatus.locked;
    }

    return (validatedList, excludedStatus);
  }
}
