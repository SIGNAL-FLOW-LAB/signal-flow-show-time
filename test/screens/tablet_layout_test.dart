import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:show_time/controllers/show_time_menu_controller.dart';
import 'package:show_time/models/app_language.dart';
import 'package:show_time/screens/show_time_screen.dart';
import 'package:show_time/widgets/main_controls.dart';
import 'package:show_time/widgets/current_time_display.dart';
import 'package:show_time/widgets/show_elapsed_display.dart';
import 'package:show_time/widgets/show_title.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:wakelock_plus_platform_interface/wakelock_plus_platform_interface.dart';

class _FakeWakelockPlatform extends WakelockPlusPlatformInterface {
  bool enabledValue = false;

  @override
  Future<void> toggle({required bool enable}) async {
    enabledValue = enable;
  }

  @override
  Future<bool> get enabled async => enabledValue;
}

// iPad 11-inch (Air/Pro) logical size.
const _iPadPortrait = Size(834, 1194);
const _iPadLandscape = Size(1194, 834);

// iPhone logical sizes, for the phone-layout regression check.
const _iPhonePortrait = Size(390, 844);
const _iPhoneLandscape = Size(844, 390);

// A narrow Split View-style column on an iPad (roughly 1/3 width).
const _iPadSplitViewNarrow = Size(320, 834);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    wakelockPlusPlatformInstance = _FakeWakelockPlatform();
  });

  Future<ShowTimeMenuController> pumpAt(
    WidgetTester tester,
    Size logicalSize,
  ) async {
    // No debugDefaultTargetPlatformOverride needed: under `flutter test`,
    // defaultTargetPlatform already defaults to TargetPlatform.android
    // (see _platform_io.dart), which is not in isDesktopPlatform's list
    // (macOS/Windows/Linux only) — exactly the "non-desktop" behavior these
    // tablet/phone layout tests need, with nothing to reset afterwards.
    tester.view.physicalSize = logicalSize;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    // Force any previously-mounted ShowTimeScreen to fully unmount first.
    // Flutter reconciles a same-type widget at the same tree position by
    // updating the existing State (skipping initState) rather than
    // recreating it, so calling pumpAt a second time in one test would
    // otherwise silently reuse the old State and never re-run the
    // SharedPreferences-driven settings/session load.
    await tester.pumpWidget(const SizedBox.shrink());

    final menuController = ShowTimeMenuController();
    addTearDown(menuController.dispose);

    await tester.pumpWidget(
      MaterialApp(home: ShowTimeScreen(menuController: menuController)),
    );
    // Flush the async settings/session load futures.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    return menuController;
  }

  void expectNoOverflow(WidgetTester tester) {
    expect(tester.takeException(), isNull);
  }

  void expectWithinScreen(WidgetTester tester, Finder finder, Size screen) {
    final rect = tester.getRect(finder);
    expect(rect.left, greaterThanOrEqualTo(-0.5));
    expect(rect.top, greaterThanOrEqualTo(-0.5));
    expect(rect.right, lessThanOrEqualTo(screen.width + 0.5));
    expect(rect.bottom, lessThanOrEqualTo(screen.height + 0.5));
  }

  Future<void> enterBreak(WidgetTester tester, Size size) async {
    final breakEndsAt = DateTime.now().add(const Duration(minutes: 10));
    SharedPreferences.setMockInitialValues({
      'session.timer.elapsedMilliseconds': 60000,
      'session.timer.isOnBreak': true,
      'session.timer.breakEndsAtMilliseconds':
          breakEndsAt.millisecondsSinceEpoch,
    });
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.withData({
          'break_feature_enabled': true,
          'break_duration_minutes': 15,
        });
    await pumpAt(tester, size);
  }

  group('iPad landscape: two-column Time Schedule layout', () {
    testWidgets('idle: no overflow, key elements visible on screen', (
      tester,
    ) async {
      await pumpAt(tester, _iPadLandscape);
      expectNoOverflow(tester);

      expect(find.text('公演時間'), findsOneWidget);
      expect(find.text('現在時刻'), findsOneWidget);
      expect(find.byType(MainControls), findsOneWidget);
      expect(find.byIcon(Icons.settings), findsOneWidget);

      expectWithinScreen(tester, find.byType(MainControls), _iPadLandscape);
      expectWithinScreen(tester, find.byIcon(Icons.settings), _iPadLandscape);
    });

    testWidgets('running: START then the button stays fully on screen', (
      tester,
    ) async {
      await pumpAt(tester, _iPadLandscape);
      await tester.tap(find.text('スタート'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expectNoOverflow(tester);
      expect(find.text('一時停止'), findsOneWidget);
      expectWithinScreen(tester, find.byType(MainControls), _iPadLandscape);
    });

    testWidgets('paused: no overflow and RESUME/RESET both on screen', (
      tester,
    ) async {
      await pumpAt(tester, _iPadLandscape);
      await tester.tap(find.text('スタート'));
      await tester.pump();
      await tester.tap(find.text('一時停止'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expectNoOverflow(tester);
      expect(find.text('再開'), findsOneWidget);
      expect(find.text('リセット'), findsOneWidget);
      expectWithinScreen(tester, find.byType(MainControls), _iPadLandscape);
    });

    testWidgets('on break: resume-time shows below show time and Resume '
        'Now button fits on screen', (tester) async {
      await enterBreak(tester, _iPadLandscape);

      expectNoOverflow(tester);
      expect(find.text('再開予定'), findsOneWidget);
      expect(find.text('今すぐ再開'), findsOneWidget);
      expectWithinScreen(tester, find.byType(MainControls), _iPadLandscape);
      expectWithinScreen(tester, find.text('再開予定'), _iPadLandscape);

      final resumeTop = tester.getRect(find.text('再開予定')).top;
      final showTimeBottom = tester
          .getRect(find.byType(ShowElapsedDisplay))
          .bottom;
      expect(resumeTop, greaterThanOrEqualTo(showTimeBottom));
    });

    testWidgets('break ending within 1 minute uses no overflow either', (
      tester,
    ) async {
      final breakEndsAt = DateTime.now().add(const Duration(seconds: 30));
      SharedPreferences.setMockInitialValues({
        'session.timer.elapsedMilliseconds': 60000,
        'session.timer.isOnBreak': true,
        'session.timer.breakEndsAtMilliseconds':
            breakEndsAt.millisecondsSinceEpoch,
      });
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.withData({
            'break_feature_enabled': true,
            'break_duration_minutes': 15,
          });

      await pumpAt(tester, _iPadLandscape);

      expectNoOverflow(tester);
      expect(find.text('再開予定'), findsOneWidget);
    });

    testWidgets('English labels render without overflow', (tester) async {
      final menuController = await pumpAt(tester, _iPadLandscape);
      menuController.setLanguage!(AppLanguage.english);
      await tester.pump();

      expectNoOverflow(tester);
      expect(find.text('SHOW TIME'), findsOneWidget);
      expect(find.text('CURRENT TIME'), findsOneWidget);
    });

    testWidgets('a 16-line / 140-character comment does not overflow', (
      tester,
    ) async {
      final comment = List.generate(
        16,
        (i) => 'あ' * (i < 12 ? 9 : 8),
      ).join('\n');
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.withData({'show_title': comment});

      await pumpAt(tester, _iPadLandscape);

      expectNoOverflow(tester);
      final richText = find.descendant(
        of: find.byType(ShowTitle),
        matching: find.byType(RichText),
      );
      final paragraph = tester.renderObject<RenderParagraph>(richText);
      expect(paragraph.didExceedMaxLines, isFalse);
    });

    testWidgets(
      'the main column takes roughly 68-70% and the sidebar 30-32% of '
      'the content width, separated by a thin divider',
      (tester) async {
        await pumpAt(tester, _iPadLandscape);
        expectNoOverflow(tester);

        final mainWidth = tester
            .getSize(find.byKey(const ValueKey('tablet-landscape-main-column')))
            .width;
        final sidebarWidth = tester
            .getSize(find.byKey(const ValueKey('tablet-landscape-sidebar')))
            .width;
        final divider = tester.getSize(
          find.byKey(const ValueKey('tablet-landscape-divider')),
        );
        final total = mainWidth + sidebarWidth;

        expect(mainWidth / total, greaterThanOrEqualTo(0.66));
        expect(mainWidth / total, lessThanOrEqualTo(0.72));
        expect(sidebarWidth / total, greaterThanOrEqualTo(0.28));
        expect(sidebarWidth / total, lessThanOrEqualTo(0.34));
        // Thin divider.
        expect(divider.width, lessThanOrEqualTo(2));

        // Sidebar sits to the right of the main column, right of the divider.
        final mainRect = tester.getRect(
          find.byKey(const ValueKey('tablet-landscape-main-column')),
        );
        final sidebarRect = tester.getRect(
          find.byKey(const ValueKey('tablet-landscape-sidebar')),
        );
        expect(sidebarRect.left, greaterThan(mainRect.right));
      },
    );

    testWidgets(
      'current time sits at the upper-left of the main column, comment '
      'lives in the right sidebar',
      (tester) async {
        await pumpAt(tester, _iPadLandscape);
        expectNoOverflow(tester);

        final mainRect = tester.getRect(
          find.byKey(const ValueKey('tablet-landscape-main-column')),
        );
        final sidebarRect = tester.getRect(
          find.byKey(const ValueKey('tablet-landscape-sidebar')),
        );
        final currentTimeRect = tester.getRect(find.text('現在時刻'));
        final commentRect = tester.getRect(
          find.byKey(const ValueKey('tablet-landscape-comment')),
        );

        expect(currentTimeRect.left, closeTo(mainRect.left, 1));
        expect(currentTimeRect.top, closeTo(mainRect.top, 1));
        expect(commentRect.left, greaterThanOrEqualTo(sidebarRect.left - 1));
      },
    );
  });

  group('iPad landscape: break does not move clocks, comment, or controls', () {
    Future<Map<String, Rect>> rects(WidgetTester tester) async {
      return {
        'currentTime': tester.getRect(find.text('現在時刻')),
        'showTime': tester.getRect(find.byType(ShowElapsedDisplay)),
        'comment': tester.getRect(
          find.byKey(const ValueKey('tablet-landscape-comment')),
        ),
        'button': tester.getRect(find.byType(MainControls)),
      };
    }

    testWidgets(
      'current time, show time, comment, and button do not move when '
      'entering, or leaving, break',
      (tester) async {
        await pumpAt(tester, _iPadLandscape);
        final normal = await rects(tester);

        await enterBreak(tester, _iPadLandscape);
        expectNoOverflow(tester);
        expect(find.text('今すぐ再開'), findsOneWidget);
        final onBreak = await rects(tester);

        expect(onBreak['currentTime'], normal['currentTime']);
        expect(onBreak['showTime'], normal['showTime']);
        expect(onBreak['comment'], normal['comment']);
        expect(onBreak['button'], normal['button']);

        await tester.tap(find.text('今すぐ再開'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        expectNoOverflow(tester);
        final afterResume = await rects(tester);

        expect(afterResume['currentTime'], normal['currentTime']);
        expect(afterResume['showTime'], normal['showTime']);
        expect(afterResume['comment'], normal['comment']);
        expect(afterResume['button'], normal['button']);
      },
    );

    testWidgets(
      'the resume-time slot reserves the same height whether on break '
      'or not (only its contents are hidden)',
      (tester) async {
        await pumpAt(tester, _iPadLandscape);
        final offBreakHeight = tester
            .getSize(find.byKey(const ValueKey('tablet-landscape-resume')))
            .height;
        expect(find.text('再開予定'), findsNothing);

        await enterBreak(tester, _iPadLandscape);
        expectNoOverflow(tester);
        final onBreakHeight = tester
            .getSize(find.byKey(const ValueKey('tablet-landscape-resume')))
            .height;
        expect(find.text('再開予定'), findsOneWidget);

        expect(onBreakHeight, offBreakHeight);
      },
    );

    testWidgets(
      'show time stays mathematically vertically centered in the main '
      'clock area whether on break or not',
      (tester) async {
        await pumpAt(tester, _iPadLandscape);
        final normalCenter = tester
            .getRect(find.byType(ShowElapsedDisplay))
            .center
            .dy;

        await enterBreak(tester, _iPadLandscape);
        expectNoOverflow(tester);
        final breakCenter = tester
            .getRect(find.byType(ShowElapsedDisplay))
            .center
            .dy;

        expect(breakCenter, closeTo(normalCenter, 0.5));
      },
    );
  });

  group('iPad landscape: keyboard-stable comment editing', () {
    testWidgets(
      'opening the comment editor does not move clocks or controls, '
      'even while the keyboard is shown',
      (tester) async {
        await pumpAt(tester, _iPadLandscape);
        final clock = tester.getRect(find.byType(CurrentTimeDisplay));
        final counter = tester.getRect(find.byType(ShowElapsedDisplay));
        final controls = tester.getRect(find.byType(MainControls));

        await tester.tap(find.byIcon(Icons.edit));
        await tester.pumpAndSettle();
        expect(find.byType(TextField), findsOneWidget);

        for (final keyboardHeight in [300.0, 380.0, 0.0]) {
          tester.view.viewInsets = FakeViewPadding(bottom: keyboardHeight);
          await tester.pumpAndSettle();
          expectNoOverflow(tester);
          expect(tester.getRect(find.byType(CurrentTimeDisplay)), clock);
          expect(tester.getRect(find.byType(ShowElapsedDisplay)), counter);
        }
        tester.view.viewInsets = const FakeViewPadding();

        await tester.tap(find.text('キャンセル'));
        await tester.pumpAndSettle();
        expect(tester.getRect(find.byType(CurrentTimeDisplay)), clock);
        expect(tester.getRect(find.byType(ShowElapsedDisplay)), counter);
        expect(tester.getRect(find.byType(MainControls)), controls);
      },
    );
  });

  group('iPad portrait: single left-aligned hierarchy', () {
    testWidgets('idle: no overflow, key elements visible on screen', (
      tester,
    ) async {
      await pumpAt(tester, _iPadPortrait);
      expectNoOverflow(tester);

      expect(find.text('公演時間'), findsOneWidget);
      expect(find.text('現在時刻'), findsOneWidget);
      expect(find.byType(MainControls), findsOneWidget);
      expectWithinScreen(tester, find.byType(MainControls), _iPadPortrait);
    });

    testWidgets(
      'current time, show time, resume-time, and comment share one '
      'common left edge',
      (tester) async {
        await enterBreak(tester, _iPadPortrait);
        expectNoOverflow(tester);

        final currentTimeLeft = tester.getRect(find.text('現在時刻')).left;
        final showTimeLeft = tester.getRect(find.text('公演時間')).left;
        final resumeLeft = tester.getRect(find.text('再開予定')).left;
        final commentSlotLeft = tester
            .getRect(find.byKey(const ValueKey('tablet-portrait-comment-slot')))
            .left;

        expect(showTimeLeft, closeTo(currentTimeLeft, 0.5));
        expect(resumeLeft, closeTo(currentTimeLeft, 0.5));
        expect(commentSlotLeft, closeTo(currentTimeLeft, 0.5));
      },
    );

    testWidgets(
      'show time is the largest element (bigger than current time)',
      (tester) async {
        await pumpAt(tester, _iPadPortrait);
        expectNoOverflow(tester);

        final currentTimeFontSize = tester
            .widget<CurrentTimeDisplay>(find.byType(CurrentTimeDisplay))
            .timeFontSize;
        final showTimeFontSize = tester
            .widget<ShowElapsedDisplay>(find.byType(ShowElapsedDisplay))
            .fontSize;

        expect(showTimeFontSize, greaterThan(currentTimeFontSize));
      },
    );

    testWidgets(
      'a thin divider sits between the resume slot and the comment area',
      (tester) async {
        await pumpAt(tester, _iPadPortrait);
        expectNoOverflow(tester);

        final resumeSlotBottom = tester
            .getRect(find.byKey(const ValueKey('tablet-portrait-resume-area')))
            .bottom;
        final dividerRect = tester.getRect(
          find.byKey(const ValueKey('tablet-portrait-divider')),
        );
        final commentSlotTop = tester
            .getRect(find.byKey(const ValueKey('tablet-portrait-comment-slot')))
            .top;

        expect(dividerRect.height, lessThanOrEqualTo(2));
        expect(dividerRect.top, greaterThanOrEqualTo(resumeSlotBottom));
        expect(commentSlotTop, greaterThanOrEqualTo(dividerRect.bottom));
      },
    );

    testWidgets(
      'the control button stays anchored near the bottom with a safe '
      'margin above the edge',
      (tester) async {
        await pumpAt(tester, _iPadPortrait);
        expectNoOverflow(tester);
        final buttonRect = tester.getRect(find.byType(MainControls));

        expect(
          _iPadPortrait.height - buttonRect.bottom,
          greaterThanOrEqualTo(_iPadPortrait.height * 0.045),
        );
      },
    );

    testWidgets('on break: resume-time shows below show time at its usual '
        'size, and the Resume Now button fits on screen', (tester) async {
      await enterBreak(tester, _iPadPortrait);
      expectNoOverflow(tester);
      expect(find.text('再開予定'), findsOneWidget);
      expect(find.text('今すぐ再開'), findsOneWidget);
      expectWithinScreen(tester, find.byType(MainControls), _iPadPortrait);

      final resumeTop = tester.getRect(find.text('再開予定')).top;
      final showTimeBottom = tester
          .getRect(find.byType(ShowElapsedDisplay))
          .bottom;
      expect(resumeTop, greaterThanOrEqualTo(showTimeBottom));

      final resumeTimeText = tester.widget<Text>(
        find.byKey(const ValueKey('break-resume-time')),
      );
      final currentTimeFontSize = tester
          .widget<CurrentTimeDisplay>(find.byType(CurrentTimeDisplay))
          .timeFontSize;
      expect(
        resumeTimeText.style!.fontSize,
        closeTo(currentTimeFontSize, 0.01),
      );
    });

    testWidgets('after the break ends, the resume text disappears cleanly', (
      tester,
    ) async {
      await enterBreak(tester, _iPadPortrait);
      expect(find.text('今すぐ再開'), findsOneWidget);

      await tester.tap(find.text('今すぐ再開'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expectNoOverflow(tester);
      expect(find.text('再開予定'), findsNothing);
      expect(find.text('一時停止'), findsOneWidget);
    });
  });

  group('iPad portrait: break does not move clocks, comment, or controls', () {
    testWidgets(
      'current time, show time, comment slot, and button do not move '
      'or resize when entering break',
      (tester) async {
        await pumpAt(tester, _iPadPortrait);
        final currentTimeRect = tester.getRect(find.text('現在時刻'));
        final showTimeRect = tester.getRect(find.byType(ShowElapsedDisplay));
        final commentSlot = tester.getRect(
          find.byKey(const ValueKey('tablet-portrait-comment-slot')),
        );
        final button = tester.getRect(find.byType(MainControls));

        await enterBreak(tester, _iPadPortrait);
        expectNoOverflow(tester);

        expect(tester.getRect(find.text('現在時刻')), currentTimeRect);
        expect(tester.getRect(find.byType(ShowElapsedDisplay)), showTimeRect);
        expect(
          tester.getRect(
            find.byKey(const ValueKey('tablet-portrait-comment-slot')),
          ),
          commentSlot,
        );
        expect(tester.getRect(find.byType(MainControls)), button);
      },
    );

    testWidgets(
      'the resume-time slot reserves the same height whether on break '
      'or not (only its contents are hidden)',
      (tester) async {
        await pumpAt(tester, _iPadPortrait);
        final offBreakHeight = tester
            .getSize(find.byKey(const ValueKey('tablet-portrait-resume-area')))
            .height;
        expect(find.text('再開予定'), findsNothing);

        await enterBreak(tester, _iPadPortrait);
        expectNoOverflow(tester);
        final onBreakHeight = tester
            .getSize(find.byKey(const ValueKey('tablet-portrait-resume-area')))
            .height;
        expect(find.text('再開予定'), findsOneWidget);

        expect(onBreakHeight, offBreakHeight);
      },
    );
  });

  group('iPad portrait: 16-line / 140-character comments', () {
    testWidgets('an 8-line, 140-character comment does not overflow '
        'and stays above the button', (tester) async {
      final comment = List.generate(
        8,
        (i) => 'あ' * (i < 5 ? 17 : 16),
      ).join('\n');
      expect(comment.characters.length, 140);
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.withData({'show_title': comment});

      await pumpAt(tester, _iPadPortrait);
      expectNoOverflow(tester);

      final richText = find.descendant(
        of: find.byType(ShowTitle),
        matching: find.byType(RichText),
      );
      final paragraph = tester.renderObject<RenderParagraph>(richText);
      expect(paragraph.didExceedMaxLines, isFalse);
      // 文字サイズはもう自動縮小しないため、8行はきちんと確保された
      // 行数の範囲内に収まっている必要があります（縮小の代わりに、
      // 収まりきらない分だけ行数を減らす設計のため、上限は16固定では
      // なくなりました）。
      expect(
        tester.widget<ShowTitle>(find.byType(ShowTitle)).maxLines,
        greaterThanOrEqualTo(8),
      );

      final textRect = tester.getRect(richText);
      final buttonTop = tester.getRect(find.byType(MainControls)).top;
      expect(textRect.bottom, lessThan(buttonTop));
    });

    testWidgets(
      '16 raw newlines (one char each) never cause a layout overflow, even '
      'when they do not all fit and get truncated instead of shrunk',
      (tester) async {
        final comment = List.generate(16, (i) => '${i + 1}').join('\n');
        SharedPreferencesAsyncPlatform.instance =
            InMemorySharedPreferencesAsync.withData({'show_title': comment});

        await pumpAt(tester, _iPadPortrait);
        expectNoOverflow(tester);

        final richText = find.descendant(
          of: find.byType(ShowTitle),
          matching: find.byType(RichText),
        );
        final paragraph = tester.renderObject<RenderParagraph>(richText);
        final showTitle = tester.widget<ShowTitle>(find.byType(ShowTitle));

        // 16行すべてが収まりきる場合のみdidExceedMaxLinesはfalseになり、
        // 収まらない場合はtrueになりますが、いずれにせよ文字サイズ自体は
        // 縮小されず一定のままです（次のテストで検証）。
        expect(paragraph.didExceedMaxLines, showTitle.maxLines < 16);
      },
    );

    testWidgets(
      'the portrait note text keeps the exact same font size as the '
      'comment edit field, however long the comment is',
      (tester) async {
        await pumpAt(tester, _iPadPortrait);

        // 「表示コメントを編集」ダイアログの入力欄の実際のフォントサイズ。
        await tester.tap(find.byIcon(Icons.edit));
        await tester.pumpAndSettle();
        final editFontSize = tester
            .widget<TextField>(find.byType(TextField))
            .style!
            .fontSize;
        await tester.tap(find.text('キャンセル'));
        await tester.pumpAndSettle();
        expect(editFontSize, isNotNull);

        for (final lineCount in [1, 8, 16]) {
          SharedPreferencesAsyncPlatform.instance =
              InMemorySharedPreferencesAsync.withData({
                'show_title': List.generate(
                  lineCount,
                  (i) => 'コメント行$i',
                ).join('\n'),
              });
          await pumpAt(tester, _iPadPortrait);
          expectNoOverflow(tester);

          final richText = find.descendant(
            of: find.byType(ShowTitle),
            matching: find.byType(RichText),
          );
          final style = tester
              .renderObject<RenderParagraph>(richText)
              .text
              .style;
          expect(style!.fontSize, editFontSize);
        }
      },
    );

    testWidgets(
      'a long comment does not shift the button position (bounded height)',
      (tester) async {
        await pumpAt(tester, _iPadPortrait);
        final shortButtonTop = tester.getRect(find.byType(MainControls)).top;

        SharedPreferencesAsyncPlatform.instance =
            InMemorySharedPreferencesAsync.withData({
              'show_title': List.generate(16, (i) => 'コメント行 $i').join('\n'),
            });
        await pumpAt(tester, _iPadPortrait);
        expectNoOverflow(tester);
        final longButtonTop = tester.getRect(find.byType(MainControls)).top;

        expect(longButtonTop, shortButtonTop);
      },
    );
  });

  group('iPad portrait: keyboard-stable comment editing', () {
    testWidgets(
      'opening the comment editor does not move clocks or controls, '
      'even while the keyboard is shown',
      (tester) async {
        await pumpAt(tester, _iPadPortrait);
        final clock = tester.getRect(find.byType(CurrentTimeDisplay));
        final counter = tester.getRect(find.byType(ShowElapsedDisplay));
        final controls = tester.getRect(find.byType(MainControls));

        await tester.tap(find.byIcon(Icons.edit));
        await tester.pumpAndSettle();
        expect(find.byType(TextField), findsOneWidget);

        for (final keyboardHeight in [300.0, 380.0, 0.0]) {
          tester.view.viewInsets = FakeViewPadding(bottom: keyboardHeight);
          await tester.pumpAndSettle();
          expectNoOverflow(tester);
          expect(tester.getRect(find.byType(CurrentTimeDisplay)), clock);
          expect(tester.getRect(find.byType(ShowElapsedDisplay)), counter);
        }
        tester.view.viewInsets = const FakeViewPadding();

        await tester.tap(find.text('キャンセル'));
        await tester.pumpAndSettle();
        expect(tester.getRect(find.byType(CurrentTimeDisplay)), clock);
        expect(tester.getRect(find.byType(ShowElapsedDisplay)), counter);
        expect(tester.getRect(find.byType(MainControls)), controls);
      },
    );

    testWidgets(
      '8 lines / 140 characters can still be saved and displayed',
      (tester) async {
        await pumpAt(tester, _iPadPortrait);
        await tester.tap(find.byIcon(Icons.edit));
        await tester.pumpAndSettle();
        final field = tester.widget<TextField>(find.byType(TextField));
        expect(field.maxLines, 16);
        expect(field.maxLength, 140);

        final comment = List.generate(
          8,
          (i) => 'あ' * (i < 5 ? 17 : 16),
        ).join('\n');
        expect(comment.characters.length, 140);
        await tester.enterText(find.byType(TextField), comment);
        expect(field.controller!.text, comment);
        await tester.tap(find.text('保存'));
        await tester.pumpAndSettle();

        expectNoOverflow(tester);
        expect(find.text(comment), findsOneWidget);
        expect(find.byIcon(Icons.edit), findsNothing);
      },
    );
  });

  group('iPad controls use phone-like outer breathing room', () {
    for (final size in [
      const Size(768, 1024),
      _iPadPortrait,
      const Size(1032, 1376),
    ]) {
      testWidgets('$size portrait controls stay raised in every state', (
        tester,
      ) async {
        await pumpAt(tester, size);
        final idleRect = tester.getRect(find.byType(MainControls));
        expect(size.height - idleRect.bottom, greaterThan(size.height * 0.04));

        await tester.tap(find.text('スタート'));
        await tester.pump();
        final runningRect = tester.getRect(find.byType(MainControls));
        expect(runningRect, idleRect);

        await tester.tap(find.text('一時停止'));
        await tester.pump();
        final pausedRect = tester.getRect(find.byType(MainControls));
        expect(pausedRect, idleRect);
        expectNoOverflow(tester);
      });
    }

    for (final size in [
      const Size(1024, 768),
      _iPadLandscape,
      const Size(1376, 1032),
    ]) {
      testWidgets('$size landscape controls stay within the main column', (
        tester,
      ) async {
        await pumpAt(tester, size);
        final idleRect = tester.getRect(find.byType(MainControls));
        final mainRect = tester.getRect(
          find.byKey(const ValueKey('tablet-landscape-main-column')),
        );
        expect(idleRect.left, greaterThanOrEqualTo(mainRect.left - 1));
        expect(idleRect.right, lessThanOrEqualTo(mainRect.right + 1));
        expect(
          size.height - idleRect.bottom,
          greaterThanOrEqualTo(size.height * 0.03),
        );

        await tester.tap(find.text('スタート'));
        await tester.pump();
        final runningRect = tester.getRect(find.byType(MainControls));
        expect(runningRect, idleRect);

        await tester.tap(find.text('一時停止'));
        await tester.pump();
        final pausedRect = tester.getRect(find.byType(MainControls));
        expect(pausedRect, idleRect);
        expectNoOverflow(tester);
      });
    }
  });

  group('iPhone landscape is unaffected', () {
    // iPhone layouts are untouched by this iPad-only redesign.
    testWidgets('iPhone portrait still renders without overflow', (
      tester,
    ) async {
      await pumpAt(tester, _iPhonePortrait);
      expectNoOverflow(tester);
      expect(find.byType(MainControls), findsOneWidget);
    });

    testWidgets('iPhone landscape (2-column layout) still renders without '
        'overflow', (tester) async {
      await pumpAt(tester, _iPhoneLandscape);
      expectNoOverflow(tester);
      expect(find.byType(MainControls), findsOneWidget);
    });
  });

  group('iPad Split View (narrow column)', () {
    testWidgets('a narrow iPad column falls back to a compact layout '
        'without overflow', (tester) async {
      await pumpAt(tester, _iPadSplitViewNarrow);
      expectNoOverflow(tester);
      expect(find.byType(MainControls), findsOneWidget);
      expectWithinScreen(
        tester,
        find.byType(MainControls),
        _iPadSplitViewNarrow,
      );
    });
  });

  group('iPad portrait: comment pencil icon shows only when empty', () {
    testWidgets('an empty comment shows the pencil icon placeholder', (
      tester,
    ) async {
      await pumpAt(tester, _iPadPortrait);
      expectNoOverflow(tester);

      expect(find.byIcon(Icons.edit), findsOneWidget);
      expect(find.text('コメントを入力'), findsNothing);
    });

    testWidgets('a filled comment does not show the pencil icon '
        'placeholder', (tester) async {
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.withData({'show_title': 'テストコメント'});
      await pumpAt(tester, _iPadPortrait);
      expectNoOverflow(tester);

      expect(find.byIcon(Icons.edit), findsNothing);
      expect(find.text('テストコメント'), findsOneWidget);
    });
  });

  group('iPad landscape: comment pencil icon lives with the sidebar', () {
    testWidgets('an empty comment shows the pencil icon inside the sidebar '
        'region, clear of the settings gear', (tester) async {
      await pumpAt(tester, _iPadLandscape);
      expectNoOverflow(tester);

      final pencil = tester.getRect(find.byIcon(Icons.edit));
      final gear = tester.getRect(find.byIcon(Icons.settings));
      final sidebarRect = tester.getRect(
        find.byKey(const ValueKey('tablet-landscape-sidebar')),
      );

      expect(pencil.left, greaterThanOrEqualTo(sidebarRect.left - 12));
      // Clearly separated from the top-right settings gear.
      expect(gear.left - pencil.right, greaterThan(40));
    });

    testWidgets('a filled comment does not show the pencil icon '
        'placeholder', (tester) async {
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.withData({'show_title': 'テストコメント'});
      await pumpAt(tester, _iPadLandscape);
      expectNoOverflow(tester);

      expect(find.byIcon(Icons.edit), findsNothing);
      expect(find.text('テストコメント'), findsOneWidget);
    });
  });
}
