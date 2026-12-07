import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:coconut_wallet/app_guard.dart';
import 'package:coconut_wallet/services/report/image_pdf.dart';
import 'package:coconut_wallet/widgets/features/report/report_pages.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

/// [unconfirmed]: 플랫폼이 공유됐는지 알려 주지 않았다. 화면에서는 끝난 것으로 다루지만 공유했다고 기록하지는 않는다
enum ReportShareResult { shared, unconfirmed, dismissed }

/// 거래 기록 파일(CSV, 라벨, PDF)을 임시 폴더에 만들고, 공유가 끝나면 지운다. 네트워크는 쓰지 않는다.
/// 파일은 작업마다 따로 만든 폴더에 둬서 동시에 도는 다른 내보내기와 겹치지 않는다.
class ReportFileService {
  const ReportFileService();

  /// A4 150dpi 안팎(1240×1754)
  static const pdfPixelRatio = 1240 / 794;

  /// 공유받은 앱이 파일을 늦게 열 수 있어서 이만큼은 남겨 둔다
  static const sharedCopyLifetime = Duration(hours: 1);

  /// 화면에 붙이지 않고 리포트 한 쪽을 그림으로 굽는다. 쪽은 글자와 도형뿐이라 한 프레임에 끝난다
  Future<ui.Image> renderPage(Widget page, ui.FlutterView view, {double pixelRatio = pdfPixelRatio}) async {
    final boundary = RenderRepaintBoundary();
    final renderView = RenderView(
      view: view,
      child: RenderPositionedBox(alignment: Alignment.topLeft, child: boundary),
      configuration: ViewConfiguration(
        logicalConstraints: BoxConstraints.tight(reportPageSize),
        physicalConstraints: BoxConstraints.tight(reportPageSize * pixelRatio),
        devicePixelRatio: pixelRatio,
      ),
    );
    final pipelineOwner = PipelineOwner()..rootNode = renderView;
    final buildOwner = BuildOwner(focusManager: FocusManager());
    renderView.prepareInitialFrame();
    final root = RenderObjectToWidgetAdapter<RenderBox>(
      container: boundary,
      child: page,
    ).attachToRenderTree(buildOwner);
    try {
      buildOwner
        ..buildScope(root)
        ..finalizeTree();
      pipelineOwner
        ..flushLayout()
        ..flushCompositingBits()
        ..flushPaint();
      return await boundary.toImage(pixelRatio: pixelRatio);
    } finally {
      // 화면에 붙인 적 없는 트리라 뿌리만 떼면 함께 버려진다
      pipelineOwner.rootNode = null;
    }
  }

  /// 쪽을 하나씩 굽고 압축해(다른 isolate) 바로 파일에 이어 쓴다. 메모리에는 한 쪽만 머문다
  Future<File> writePdf(List<Widget> pages, ui.FlutterView view, String fileName) => _write(fileName, (file) async {
    final sink = await file.open(mode: FileMode.write);
    try {
      final writer = ImagePdfWriter(sink.writeFromSync, pages.length);
      for (final page in pages) {
        final image = await renderPage(page, view);
        try {
          final rgba = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!.buffer.asUint8List();
          writer.addPage(await deflatePdfImage(rgba), image.width, image.height);
        } finally {
          image.dispose();
        }
      }
      writer.finish();
    } finally {
      await sink.close();
    }
  });

  Future<File> writeText(String content, String fileName) =>
      _write(fileName, (file) => file.writeAsString(content, flush: true));

  /// 공유할 파일을 잠깐 두는 임시 폴더
  Future<Directory> exportDirectory() async => Directory(p.join((await getTemporaryDirectory()).path, 'tx_export'));

  /// Android의 share_plus가 공유할 때 파일을 복사해 두는 캐시 폴더. 다른 플랫폼은 복사본이 없다
  Future<Directory?> sharedCopyDirectory() async =>
      Platform.isAndroid ? Directory(p.join((await getTemporaryDirectory()).path, 'share_plus')) : null;

  Future<File> _write(String fileName, Future<void> Function(File file) write) async {
    final job = Random.secure().nextInt(1 << 32).toRadixString(16).padLeft(8, '0');
    final directory = Directory(p.join((await exportDirectory()).path, job));
    await directory.create(recursive: true);
    final file = File(p.join(directory.path, fileName));
    try {
      await write(file);
      return file;
    } catch (_) {
      // 쓰다 만 파일을 남기지 않는다
      if (await directory.exists()) await directory.delete(recursive: true);
      rethrow;
    }
  }

  /// 만든 파일과 그 작업 폴더를 지운다
  Future<void> discard(File file) async {
    final directory = file.parent;
    if (await directory.exists()) await directory.delete(recursive: true);
  }

  /// 공유 시트를 띄우고, 끝나면(취소·오류 포함) 임시 파일을 지운다.
  /// 취소하면 Android의 공유용 복사본도 바로 지운다. 공유했으면 받는 앱이 읽을 수 있게 두고 [sweepExpired]가 나중에 지운다.
  Future<ReportShareResult> shareAndDelete(File file, String mimeType, {ui.Rect? sharePositionOrigin}) async {
    AppGuard.disablePrivacyScreen();
    var result = ReportShareResult.dismissed;
    try {
      final shared = await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path, name: p.basename(file.path), mimeType: mimeType)],
          sharePositionOrigin: sharePositionOrigin,
        ),
      );
      result = switch (shared.status) {
        ShareResultStatus.success => ReportShareResult.shared,
        ShareResultStatus.unavailable => ReportShareResult.unconfirmed,
        ShareResultStatus.dismissed => ReportShareResult.dismissed,
      };
      return result;
    } finally {
      AppGuard.enablePrivacyScreen();
      await discard(file);
      if (result == ReportShareResult.dismissed) {
        final copies = await sharedCopyDirectory();
        if (copies != null && await copies.exists()) await copies.delete(recursive: true);
      }
    }
  }

  /// 오래된 내보내기 파일을 지운다: 끝내지 못한 작업의 임시 파일과, 공유한 지 [sharedCopyLifetime]이 지난 복사본.
  /// 거래 내역 화면과 내보내기 시트를 열 때 부른다.
  Future<void> sweepExpired({DateTime? now}) async {
    final limit = (now ?? DateTime.now()).subtract(sharedCopyLifetime);
    for (final directory in [await exportDirectory(), await sharedCopyDirectory()]) {
      if (directory == null || !await directory.exists()) continue;
      await for (final entry in directory.list()) {
        try {
          if ((await entry.stat()).modified.isBefore(limit)) await entry.delete(recursive: true);
        } on FileSystemException {
          // 다른 작업이 먼저 지웠다
        }
      }
    }
  }
}
