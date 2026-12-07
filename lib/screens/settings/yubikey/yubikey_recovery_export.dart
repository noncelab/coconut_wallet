import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

const _directoryPrefix = 'yubikey-export-';
const _pdfPrefix = 'Coconut-YubiKey-';
final _exportDirectory = RegExp(r'^yubikey-export-([A-Za-z0-9_-]+)$');
final _exportFile = RegExp(r'^Coconut-YubiKey-([A-Za-z0-9_-]+)\.pdf$');
final _activeExports = <String>{};

/// Reaps files left by a previous process, or by a failed deletion.
Future<void> cleanupYubikeyRecoveryExports() async {
  try {
    await _cleanupPreviousExports(await getTemporaryDirectory());
  } on Exception {
    // Retry when a download is next requested.
  }
}

Future<void> _cleanupPreviousExports(Directory cache) async {
  await _removeInactive(cache, _exportDirectory, (entry) => entry is Directory);
  await _removeInactive(Directory(path.join(cache.path, 'share_plus')), _exportFile, (entry) => entry is File);
}

Future<void> _removeInactive(Directory parent, RegExp names, bool Function(FileSystemEntity) isExpectedType) async {
  try {
    await for (final entry in parent.list(followLinks: false)) {
      final id = names.firstMatch(path.basename(entry.path))?.group(1);
      if (id == null || !isExpectedType(entry) || _activeExports.contains(id)) continue;
      try {
        await _delete(entry);
      } on FileSystemException {
        // Keep trying the other entries. A later cleanup can retry this one.
      }
    }
  } on FileSystemException {
    // The system may have reclaimed the cache or be holding the directory open.
  }
}

Future<void> _delete(FileSystemEntity entry) async {
  try {
    await entry.delete(recursive: entry is Directory);
  } on PathNotFoundException {
    // The OS, the export, or the plugin already cleared this path.
  }
}

Future<void> shareYubikeyRecoveryCode(
  String Function() readCode,
  Rect origin,
  bool Function() isCurrent, {
  Future<void> Function(Future<void> Function())? present,
}) async {
  final cache = await getTemporaryDirectory();
  if (!isCurrent()) return;
  await _cleanupPreviousExports(cache);
  if (!isCurrent()) return;
  // Allocate and claim the unique name together, so another in-flight sweep skips it.
  final directory = cache.createTempSync(_directoryPrefix);
  final id = path.basename(directory.path).substring(_directoryPrefix.length);
  _activeExports.add(id);
  final name = '$_pdfPrefix$id.pdf';
  final file = File(path.join(directory.path, name));
  final pluginCopy = File(path.join(cache.path, 'share_plus', name));
  try {
    if (!isCurrent()) return;
    await file.writeAsString(_printableCode(readCode()));
    if (!isCurrent()) return;
    Future<void> showShareSheet() async {
      try {
        await SharePlus.instance.share(
          ShareParams(files: [XFile(file.path, mimeType: 'application/pdf')], sharePositionOrigin: origin),
        );
      } finally {
        // The Android plugin owns this FileProvider copy and may finish after we cancel.
        await _delete(pluginCopy);
      }
    }

    await (present == null ? showShareSheet() : present(showShareSheet));
  } finally {
    try {
      await _delete(directory);
    } finally {
      try {
        await _delete(pluginCopy);
      } finally {
        _activeExports.remove(id);
      }
    }
  }
}

// The code is ASCII hex. A one-page PDF makes the exported file printable through the system.
String _printableCode(String code) {
  if (code.length != 39 || !RegExp(r'^(?:[0-9A-F]{4}-){7}[0-9A-F]{4}$').hasMatch(code)) {
    throw const FormatException('Invalid recovery code format');
  }
  final groups = code.split('-');
  final firstRow = groups.take(4).join('  ');
  final secondRow = groups.skip(4).join('  ');
  final content =
      'BT /F1 16 Tf 56 730 Td (Coconut Wallet - YubiKey) Tj '
      '/F1 20 Tf 0 -64 Td ($firstRow) Tj 0 -28 Td ($secondRow) Tj ET\n';
  final objects = [
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Contents 4 0 R '
        '/Resources << /Font << /F1 5 0 R >> >> >>',
    '<< /Length ${content.length} >>\nstream\n${content}endstream',
    '<< /Type /Font /Subtype /Type1 /BaseFont /Courier >>',
  ];
  final file = StringBuffer('%PDF-1.4\n');
  final offsets = <int>[];
  for (final (index, object) in objects.indexed) {
    offsets.add(file.length);
    file.write('${index + 1} 0 obj\n$object\nendobj\n');
  }
  final xref = file.length;
  file.write('xref\n0 6\n0000000000 65535 f \n');
  for (final offset in offsets) {
    file.write('${offset.toString().padLeft(10, '0')} 00000 n \n');
  }
  file.write('trailer\n<< /Size 6 /Root 1 0 R >>\nstartxref\n$xref\n%%EOF\n');
  return file.toString();
}
