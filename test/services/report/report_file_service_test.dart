import 'dart:io';

import 'package:coconut_wallet/services/report/report_file_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:share_plus/share_plus.dart';
// ignore: depend_on_referenced_packages
import 'package:share_plus_platform_interface/share_plus_platform_interface.dart' show SharePlatform;

class _Service extends ReportFileService {
  _Service(this.root);
  final Directory root;

  @override
  Future<Directory> exportDirectory() async => Directory('${root.path}/tx_export');

  /// Android에서 share_plus가 복사본을 두는 폴더 자리
  @override
  Future<Directory?> sharedCopyDirectory() async => Directory('${root.path}/share_plus');
}

/// Android의 share_plus처럼 공유할 파일을 캐시 폴더에 복사해 둔다
class _Share extends SharePlatform {
  late Directory copies;
  ShareResultStatus status = ShareResultStatus.success;
  Object? error;

  @override
  Future<ShareResult> share(ShareParams params) async {
    await copies.create(recursive: true);
    for (final file in params.files!) {
      await File(file.path).copy('${copies.path}/${file.name}');
    }
    if (error != null) throw error!;
    return ShareResult('', status);
  }
}

void main() {
  late Directory root;
  late _Service service;
  // SharePlus는 처음 쓸 때의 플랫폼을 붙잡아 두므로 하나를 계속 쓴다
  final share = _Share();
  final previous = SharePlatform.instance;

  setUpAll(() => SharePlatform.instance = share);
  tearDownAll(() => SharePlatform.instance = previous);
  setUp(() async {
    root = await Directory.systemTemp.createTemp('report_file_service');
    service = _Service(root);
    share
      ..copies = Directory('${root.path}/share_plus')
      ..status = ShareResultStatus.success
      ..error = null;
  });
  tearDown(() => root.delete(recursive: true));

  List<FileSystemEntity> exports() {
    final directory = Directory('${root.path}/tx_export');
    return directory.existsSync() ? directory.listSync(recursive: true) : [];
  }

  test('같은 이름의 파일도 작업마다 다른 폴더에 만든다', () async {
    final a = await service.writeText('a', 'coconut_transactions.csv');
    final b = await service.writeText('b', 'coconut_transactions.csv');
    expect(a.path, isNot(b.path));
    expect(a.readAsStringSync(), 'a');
    expect(b.readAsStringSync(), 'b');
    await service.discard(a);
    expect(a.parent.existsSync(), isFalse);
    expect(b.existsSync(), isTrue);
  });

  test('쓰다 실패하면 남기지 않는다', () async {
    await expectLater(service.writeText('x', 'no/such/folder.csv'), throwsA(isA<FileSystemException>()));
    expect(exports(), isEmpty);
  });

  test('공유했으면 원본은 지우고, 받는 앱이 읽을 복사본은 남긴다', () async {
    final file = await service.writeText('x', 'a.csv');
    expect(await service.shareAndDelete(file, 'text/csv'), ReportShareResult.shared);
    expect(exports(), isEmpty);
    expect(File('${share.copies.path}/a.csv').existsSync(), isTrue);
  });

  test('플랫폼이 결과를 알려 주지 않으면 공유했다고 치지 않되, 복사본은 남긴다', () async {
    share.status = ShareResultStatus.unavailable;
    final file = await service.writeText('x', 'a.csv');
    expect(await service.shareAndDelete(file, 'text/csv'), ReportShareResult.unconfirmed);
    expect(exports(), isEmpty);
    expect(File('${share.copies.path}/a.csv').existsSync(), isTrue);
  });

  test('취소하면 원본과 공유용 복사본을 모두 지운다', () async {
    share.status = ShareResultStatus.dismissed;
    final file = await service.writeText('x', 'a.csv');
    expect(await service.shareAndDelete(file, 'text/csv'), ReportShareResult.dismissed);
    expect(exports(), isEmpty);
    expect(share.copies.existsSync(), isFalse);
  });

  test('공유가 오류로 끝나도 원본과 복사본을 지운다', () async {
    share.error = StateError('share failed');
    final file = await service.writeText('x', 'a.csv');
    await expectLater(service.shareAndDelete(file, 'text/csv'), throwsStateError);
    expect(exports(), isEmpty);
    expect(share.copies.existsSync(), isFalse);
  });

  test('한 시간이 지난 복사본과 끝내지 못한 작업의 파일을 치운다', () async {
    final stale = await service.writeText('x', 'stale.csv');
    final fresh = await service.writeText('y', 'fresh.csv');
    await share.copies.create();
    final oldCopy = File('${share.copies.path}/old.pdf')..writeAsStringSync('old');
    final newCopy = File('${share.copies.path}/new.pdf')..writeAsStringSync('new');
    final twoHoursAgo = DateTime.now().subtract(const Duration(hours: 2));
    oldCopy.setLastModifiedSync(twoHoursAgo);

    await service.sweepExpired(now: DateTime.now());
    expect(oldCopy.existsSync(), isFalse);
    expect(newCopy.existsSync(), isTrue);
    expect(stale.existsSync(), isTrue);

    // 두 시간 뒤: 끝내지 못한 작업의 파일과 남은 복사본도 치운다
    await service.sweepExpired(now: DateTime.now().add(const Duration(hours: 2)));
    expect(stale.existsSync(), isFalse);
    expect(fresh.existsSync(), isFalse);
    expect(newCopy.existsSync(), isFalse);
  });
}
