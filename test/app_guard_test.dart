import 'dart:async';

import 'package:coconut_wallet/app_guard.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  tearDown(AppGuard.enablePrivacyScreen);

  test('작업 중에만 화면 보호를 끄고 완료 후 이전 활성 상태로 복원한다', () async {
    AppGuard.enablePrivacyScreen();

    final result = await AppGuard.runWithoutPrivacyScreen(() async {
      expect(AppGuard.isPrivacyEnabled, isFalse);
      return 'completed';
    });

    expect(result, 'completed');
    expect(AppGuard.isPrivacyEnabled, isTrue);
  });

  test('작업이 실패해도 화면 보호 상태를 복원한다', () async {
    AppGuard.enablePrivacyScreen();

    await expectLater(
      AppGuard.runWithoutPrivacyScreen<void>(() async {
        expect(AppGuard.isPrivacyEnabled, isFalse);
        throw StateError('failed');
      }),
      throwsStateError,
    );

    expect(AppGuard.isPrivacyEnabled, isTrue);
  });

  test('기존에 화면 보호가 꺼져 있었다면 작업 후에도 꺼진 상태를 유지한다', () async {
    AppGuard.disablePrivacyScreen();

    await AppGuard.runWithoutPrivacyScreen(() async {
      expect(AppGuard.isPrivacyEnabled, isFalse);
    });

    expect(AppGuard.isPrivacyEnabled, isFalse);
  });

  test('먼저 끝난 작업은 자기 예외만 풀고, 아직 진행 중인 다른 작업의 예외는 남긴다', () async {
    AppGuard.enablePrivacyScreen();
    final read = Completer<void>();
    final permission = Completer<void>();

    // 취소된 비밀 읽기가 끝나는 동안 다른 화면의 권한 창이 아직 떠 있다.
    final reading = AppGuard.runWithoutPrivacyScreen(() => read.future);
    final asking = AppGuard.runWithoutPrivacyScreen(() => permission.future);
    read.complete();
    await reading;
    expect(AppGuard.isPrivacyEnabled, isFalse);

    permission.complete();
    await asking;
    expect(AppGuard.isPrivacyEnabled, isTrue);
  });

  test('작업 중에 다른 화면이 가림을 직접 켜면 바로 켜진다', () async {
    AppGuard.enablePrivacyScreen();
    final read = Completer<void>();
    final reading = AppGuard.runWithoutPrivacyScreen(() => read.future);

    // 받기 화면의 지갑 선택 시트
    AppGuard.enablePrivacyScreen();
    expect(AppGuard.isPrivacyEnabled, isTrue);

    read.complete();
    await reading;
    expect(AppGuard.isPrivacyEnabled, isTrue);
  });

  test('작업 중에 직접 꺼도, 켜진 채 시작한 작업은 끝날 때 이전처럼 다시 켠다', () async {
    AppGuard.enablePrivacyScreen();
    final read = Completer<void>();
    final reading = AppGuard.runWithoutPrivacyScreen(() => read.future);

    // 받기 QR, 라벨 공유
    AppGuard.disablePrivacyScreen();
    read.complete();
    await reading;
    expect(AppGuard.isPrivacyEnabled, isTrue);
  });

  test('겹친 작업 사이의 직접 요청이 마지막 상태를 정한다', () async {
    for (final enable in [true, false]) {
      AppGuard.enablePrivacyScreen();
      final first = Completer<void>();
      final second = Completer<void>();
      final one = AppGuard.runWithoutPrivacyScreen(() => first.future);
      final two = AppGuard.runWithoutPrivacyScreen(() => second.future);
      first.complete();
      await one;
      enable ? AppGuard.enablePrivacyScreen() : AppGuard.disablePrivacyScreen();
      expect(AppGuard.isPrivacyEnabled, enable);
      second.complete();
      await two;
      expect(AppGuard.isPrivacyEnabled, enable);
    }
  });

  test('작업 1~3개와 직접 설정을 섞은 모든 순서에서 이전 방식과 같은 값으로 끝난다', () async {
    // 사건: +n 작업 n 시작, -n 작업 n 끝, 'on'/'off' 직접 설정
    List<List<Object>> orders(List<Object> pending, Set<int> started) {
      if (pending.isEmpty) return [[]];
      return [
        for (final event in pending)
          if (event is! int || event > 0 || started.contains(-event))
            for (final rest in orders([...pending]..remove(event), {...started, if (event is int && event > 0) event}))
              [event, ...rest],
      ];
    }

    var checked = 0;
    for (var tasks = 1; tasks <= 3; tasks++) {
      for (final direct in <String?>[null, 'on', 'off']) {
        final events = <Object>[
          for (var task = 1; task <= tasks; task++) ...[task, -task],
          if (direct != null) direct,
        ];
        for (final order in orders(events, {})) {
          for (final initiallyOn in [true, false]) {
            initiallyOn ? AppGuard.enablePrivacyScreen() : AppGuard.disablePrivacyScreen();
            // 이전 방식: 값 하나. 작업은 시작할 때의 값을 기억했다가, 켜져 있었으면 끝날 때 다시 켠다.
            var before = initiallyOn;
            final remembered = <int, bool>{};
            final gates = <int, Completer<void>>{};
            final running = <int, Future<void>>{};
            for (final event in order) {
              if (event == 'on' || event == 'off') {
                before = event == 'on';
                before ? AppGuard.enablePrivacyScreen() : AppGuard.disablePrivacyScreen();
              } else if ((event as int) > 0) {
                remembered[event] = before;
                before = false;
                gates[event] = Completer<void>();
                running[event] = AppGuard.runWithoutPrivacyScreen(() => gates[event]!.future);
              } else {
                if (remembered[-event]!) before = true;
                gates[-event]!.complete();
                await running.remove(-event);
              }
              // 달라도 되는 것은 하나뿐: 먼저 끝난 작업이 아직 진행 중인 작업의 예외까지 풀어 일찍 켜던 경우.
              if (AppGuard.isPrivacyEnabled != before) {
                expect(running, isNotEmpty, reason: '$order (처음 $initiallyOn)');
                expect((before, AppGuard.isPrivacyEnabled), (true, false), reason: '$order (처음 $initiallyOn)');
              }
            }
            expect(AppGuard.isPrivacyEnabled, before, reason: '$order (처음 $initiallyOn)');
            checked++;
          }
        }
      }
    }
    expect(checked, greaterThan(1000));
  });

  group('BackgroundResumePolicy', () {
    late DateTime now;
    late BackgroundResumePolicy policy;

    setUp(() {
      now = DateTime(2026, 11, 2, 12);
      policy = BackgroundResumePolicy(now: () => now);
    });

    ResumeConnectionCheck resumeAfter(Duration background) {
      policy.onPaused();
      now = now.add(background);
      return policy.onResumed();
    }

    test('30초 안에 돌아오면 연결을 확인하지 않는다', () {
      expect(resumeAfter(const Duration(seconds: 29)), ResumeConnectionCheck.none);
    });

    test('30초부터 5분 전까지는 소켓만 확인한다', () {
      expect(resumeAfter(const Duration(seconds: 30)), ResumeConnectionCheck.probeSocket);
      expect(resumeAfter(const Duration(minutes: 4, seconds: 59)), ResumeConnectionCheck.probeSocket);
    });

    test('5분 이상이면 모든 지갑을 다시 동기화한다', () {
      expect(resumeAfter(const Duration(minutes: 5)), ResumeConnectionCheck.resyncWallets);
      expect(resumeAfter(const Duration(hours: 3)), ResumeConnectionCheck.resyncWallets);
    });

    test('paused 없이 inactive → resumed만 거친 복귀에는 이전 백그라운드 시간을 다시 쓰지 않는다', () {
      expect(resumeAfter(const Duration(minutes: 6)), ResumeConnectionCheck.resyncWallets);

      now = now.add(const Duration(minutes: 10));
      expect(policy.onResumed(), ResumeConnectionCheck.none);
    });

    test('paused 기록 없이 resumed가 오면 연결을 확인하지 않는다', () {
      expect(policy.onResumed(), ResumeConnectionCheck.none);
    });
  });
}
