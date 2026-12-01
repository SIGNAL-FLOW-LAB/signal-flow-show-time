import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:window_manager/window_manager.dart';

import '../controllers/show_time_menu_controller.dart';
import '../controllers/show_timer_controller.dart';
import '../models/app_language.dart';
import '../models/comment_alignment.dart';
import '../models/show_timer_status.dart';
import '../platform/platform_support.dart';
import '../services/session_service.dart';
import '../services/settings_service.dart';
import '../widgets/about_dialog.dart';
import '../widgets/break_resume_display.dart';
import '../widgets/current_time_display.dart';
import '../widgets/hold_reset_button.dart';
import '../widgets/main_controls.dart';
import '../widgets/section_display_style.dart';
import '../widgets/settings_sheet.dart';
import '../widgets/show_elapsed_display.dart';
import '../widgets/show_title.dart';

class ShowTimeScreen extends StatefulWidget {
  const ShowTimeScreen({super.key, required this.menuController});

  final ShowTimeMenuController menuController;

  @override
  State<ShowTimeScreen> createState() => _ShowTimeScreenState();
}

class _ShowTimeScreenState extends State<ShowTimeScreen> with WindowListener {
  static const Duration _controlHideDelay = Duration(milliseconds: 2500);
  static const Duration _windowSaveDelay = Duration(milliseconds: 300);

  final SettingsService _settingsService = SettingsService();
  final SessionService _sessionService = SessionService();
  final FocusNode _shortcutFocusNode = FocusNode();

  late final ShowTimerController _timerController;
  late final AppLifecycleListener _lifecycleListener;

  ShowTimerStatus _lastPersistedTimerStatus = ShowTimerStatus.idle;

  Timer? _controlHideTimer;
  Timer? _windowSaveTimer;

  Offset? _lastPointerPosition;

  String _showTitle = '';
  bool _isTitleDialogOpen = false;
  bool _isSettingsOpen = false;
  bool _isAboutOpen = false;
  bool _isBreakDialogOpen = false;
  bool _isClosingWindow = false;

  bool _isAlwaysOnTop = false;
  bool _showCurrentTime = true;
  bool _showCurrentSeconds = true;
  bool _use24Hour = true;

  bool _breakFeatureEnabled = false;
  Duration _breakDuration = const Duration(minutes: 15);

  AppLanguage _language = AppLanguage.japanese;

  CommentAlignment _commentAlignment = CommentAlignment.center;

  bool _controlsVisible = true;

  @override
  void initState() {
    super.initState();

    widget.menuController.openSettings = _openSettings;
    widget.menuController.openAbout = _openAbout;
    widget.menuController.toggleAlwaysOnTop = () {
      unawaited(_toggleAlwaysOnTop());
    };
    widget.menuController.primaryAction = _handlePrimaryShortcut;
    widget.menuController.setLanguage = (value) {
      unawaited(_setLanguage(value));
    };

    _timerController = ShowTimerController();
    _timerController.addListener(_handleTimerChanged);

    if (isDesktopPlatform) {
      windowManager.addListener(this);
    }

    _lifecycleListener = AppLifecycleListener(
      onResume: _handleAppResume,
      onShow: _handleAppResume,
      onDetach: _handleAppDetach,
    );

    _enableWakelock();
    unawaited(_loadSavedSettings());
    unawaited(_loadSavedTimerState());
  }

  Future<void> _setCommentAlignment(CommentAlignment value) async {
    setState(() {
      _commentAlignment = value;
    });

    await _settingsService.saveCommentAlignment(value);
  }

  Future<void> _loadSavedSettings() async {
    final settings = await _settingsService.load();

    if (isDesktopPlatform) {
      await windowManager.setAlwaysOnTop(settings.alwaysOnTop);
    }

    if (!mounted) {
      return;
    }

    setState(() {
      _showTitle = settings.showTitle;
      _isAlwaysOnTop = settings.alwaysOnTop;
      _showCurrentTime = settings.showCurrentTime;
      _showCurrentSeconds = settings.showCurrentSeconds;
      _use24Hour = settings.use24Hour;
      _language = settings.language;
      _commentAlignment = settings.commentAlignment;
      _breakFeatureEnabled = settings.breakFeatureEnabled;
      _breakDuration = settings.breakDuration;
    });

    widget.menuController.language.value = _language;
    widget.menuController.alwaysOnTop.value = _isAlwaysOnTop;
  }

  Future<void> _loadSavedTimerState() async {
    final savedTimerState = await _sessionService.loadTimerState();

    if (!mounted) {
      return;
    }

    _timerController.restoreState(
      elapsed: savedTimerState.elapsed,
      isOnBreak: savedTimerState.isOnBreak,
      breakEndsAt: savedTimerState.breakEndsAt,
    );
  }

  Future<void> _saveTimerState() async {
    await _sessionService.saveTimerState(
      elapsed: _timerController.elapsed,
      isOnBreak: _timerController.isOnBreak,
      breakEndsAt: _timerController.breakEndsAt,
    );
  }

  Future<void> _saveWindowState() async {
    if (!isDesktopPlatform) {
      return;
    }

    final position = await windowManager.getPosition();
    final size = await windowManager.getSize();

    await _sessionService.saveWindowState(position: position, size: size);
  }

  Future<void> _saveSession() async {
    await Future.wait([
      _saveTimerState(),
      if (isDesktopPlatform) _saveWindowState(),
    ]);
  }

  void _scheduleWindowStateSave() {
    if (!isDesktopPlatform || _isClosingWindow) {
      return;
    }

    _windowSaveTimer?.cancel();
    _windowSaveTimer = Timer(_windowSaveDelay, () {
      unawaited(_saveWindowState());
    });
  }

  void _enableWakelock() {
    if (kIsWeb) {
      return;
    }

    unawaited(WakelockPlus.enable());
  }

  void _disableWakelock() {
    if (kIsWeb) {
      return;
    }

    unawaited(WakelockPlus.disable());
  }

  void _handleTimerChanged() {
    if (!mounted) {
      return;
    }

    setState(() {});

    final currentStatus = _timerController.status;

    // 休憩終了予定時刻に達した自動再開など、ボタン操作を経ない状態遷移も保存します。
    if (currentStatus != _lastPersistedTimerStatus) {
      _lastPersistedTimerStatus = currentStatus;
      unawaited(_saveTimerState());

      // 休憩の自動終了などボタン操作を経ずに進行中へ戻った場合も、
      // 一時停止・休憩ボタンを一定時間後に自動で非表示にします。
      if (currentStatus == ShowTimerStatus.running) {
        _scheduleControlHide();
      }
    }
  }

  void _handleAppResume() {
    _timerController.refreshAfterResume();
    _lastPointerPosition = null;
    _enableWakelock();
  }

  void _handleAppDetach() {
    unawaited(_saveSession());
  }

  @override
  void onWindowMove() {
    _scheduleWindowStateSave();
  }

  @override
  void onWindowResize() {
    _scheduleWindowStateSave();
  }

  @override
  void onWindowClose() {
    if (_isClosingWindow) {
      return;
    }

    _isClosingWindow = true;
    _windowSaveTimer?.cancel();

    unawaited(
      _saveSession().whenComplete(() async {
        await windowManager.destroy();
      }),
    );
  }

  @override
  void dispose() {
    if (isDesktopPlatform) {
      windowManager.removeListener(this);
    }

    _timerController.removeListener(_handleTimerChanged);
    _timerController.dispose();
    _controlHideTimer?.cancel();
    _windowSaveTimer?.cancel();

    _lifecycleListener.dispose();

    _shortcutFocusNode.dispose();

    widget.menuController.openSettings = null;
    widget.menuController.openAbout = null;
    widget.menuController.toggleAlwaysOnTop = null;
    widget.menuController.primaryAction = null;
    widget.menuController.setLanguage = null;

    _disableWakelock();

    super.dispose();
  }

  String _t(String japanese, String english) {
    return _language == AppLanguage.japanese ? japanese : english;
  }

  // ---------------------------------------------------------------------------
  // 表示コメント
  // ---------------------------------------------------------------------------

  Future<void> _showTitleEditDialog() async {
    if (_isTitleDialogOpen ||
        _isSettingsOpen ||
        _isAboutOpen ||
        _isBreakDialogOpen) {
      return;
    }

    _controlHideTimer?.cancel();

    setState(() {
      _isTitleDialogOpen = true;
      _controlsVisible = false;
    });

    final result = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) {
        return _ShowCommentEditDialog(
          initialText: _showTitle,
          language: _language,
        );
      },
    );

    if (!mounted) {
      return;
    }

    setState(() {
      _isTitleDialogOpen = false;
    });

    _shortcutFocusNode.requestFocus();

    if (result != null) {
      setState(() {
        _showTitle = result;
      });

      await _settingsService.saveShowTitle(result);
    }
  }

  // ---------------------------------------------------------------------------
  // ストップウォッチ
  // ---------------------------------------------------------------------------

  void _startShowTime() {
    _timerController.start();
    unawaited(_saveTimerState());
    setState(() {
      _controlsVisible = true;
    });
    _scheduleControlHide();
  }

  void _pauseShowTime() {
    if (!_timerController.isRunning) {
      return;
    }

    _controlHideTimer?.cancel();
    _timerController.pause();
    unawaited(_saveTimerState());
    setState(() {
      _controlsVisible = true;
    });
  }

  void _resumeShowTime() {
    if (!_timerController.isPaused) {
      return;
    }

    _timerController.resume();
    unawaited(_saveTimerState());
    setState(() {
      _controlsVisible = true;
    });
    _scheduleControlHide();
  }

  void _resetShowTime() {
    _controlHideTimer?.cancel();
    _timerController.reset();
    unawaited(_saveTimerState());
    if (mounted) {
      setState(() {
        _controlsVisible = true;
      });
    }
  }

  Future<void> _startBreakFlow() async {
    if (!_timerController.isRunning ||
        !_breakFeatureEnabled ||
        _isBreakDialogOpen ||
        _isTitleDialogOpen ||
        _isSettingsOpen ||
        _isAboutOpen) {
      return;
    }

    _controlHideTimer?.cancel();

    setState(() {
      _isBreakDialogOpen = true;
      _controlsVisible = true;
    });

    final resumeAt = DateTime.now().add(_breakDuration);

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return _BreakConfirmDialog(
          language: _language,
          breakDuration: _breakDuration,
          resumeAt: resumeAt,
          formatTime: _formatClockTime,
        );
      },
    );

    if (!mounted) {
      return;
    }

    setState(() {
      _isBreakDialogOpen = false;
    });

    _shortcutFocusNode.requestFocus();

    if (confirmed == true && _timerController.isRunning) {
      _timerController.startBreak(_breakDuration);
      unawaited(_saveTimerState());
      setState(() {
        _controlsVisible = true;
      });
    } else if (_timerController.status == ShowTimerStatus.running) {
      _scheduleControlHide();
    }
  }

  void _resumeFromBreakNow() {
    if (!_timerController.isOnBreak) {
      return;
    }

    _timerController.resumeFromBreakNow();
    unawaited(_saveTimerState());
    setState(() {
      _controlsVisible = true;
    });
    _scheduleControlHide();
  }

  void _handlePrimaryShortcut() {
    if (_isTitleDialogOpen ||
        _isSettingsOpen ||
        _isAboutOpen ||
        _isBreakDialogOpen) {
      return;
    }

    switch (_timerController.status) {
      case ShowTimerStatus.idle:
        _startShowTime();
        return;
      case ShowTimerStatus.running:
        _pauseShowTime();
        return;
      case ShowTimerStatus.paused:
        _resumeShowTime();
        return;
      case ShowTimerStatus.onBreak:
        _resumeFromBreakNow();
        return;
    }
  }

  // ---------------------------------------------------------------------------
  // 操作ボタンの自動非表示
  // ---------------------------------------------------------------------------

  void _showControlsTemporarily() {
    if (_timerController.status != ShowTimerStatus.running ||
        _isTitleDialogOpen ||
        _isBreakDialogOpen) {
      return;
    }

    if (!_controlsVisible && mounted) {
      setState(() {
        _controlsVisible = true;
      });
    }

    _scheduleControlHide();
  }

  void _scheduleControlHide() {
    _controlHideTimer?.cancel();

    if (_timerController.status != ShowTimerStatus.running ||
        _isTitleDialogOpen ||
        _isBreakDialogOpen) {
      return;
    }

    _controlHideTimer = Timer(_controlHideDelay, () {
      if (!mounted ||
          _timerController.status != ShowTimerStatus.running ||
          _isTitleDialogOpen ||
          _isBreakDialogOpen) {
        return;
      }

      setState(() {
        _controlsVisible = false;
      });
    });
  }

  void _handlePointerHover(PointerHoverEvent event) {
    final previous = _lastPointerPosition;
    _lastPointerPosition = event.position;

    if (previous == null) {
      return;
    }

    if ((event.position - previous).distance < 2) {
      return;
    }

    _showControlsTemporarily();
  }

  // ---------------------------------------------------------------------------
  // 設定
  // ---------------------------------------------------------------------------

  Future<void> _toggleAlwaysOnTop() async {
    if (!isDesktopPlatform) {
      return;
    }

    final newValue = !_isAlwaysOnTop;

    await windowManager.setAlwaysOnTop(newValue);
    await _settingsService.saveAlwaysOnTop(newValue);

    if (!mounted) {
      return;
    }

    setState(() {
      _isAlwaysOnTop = newValue;
    });

    widget.menuController.alwaysOnTop.value = newValue;
  }

  Future<void> _setBreakFeatureEnabled(bool value) async {
    setState(() {
      _breakFeatureEnabled = value;
    });

    await _settingsService.saveBreakFeatureEnabled(value);
  }

  Future<void> _setBreakDuration(Duration value) async {
    setState(() {
      _breakDuration = value;
    });

    await _settingsService.saveBreakDuration(value);
  }

  Future<void> _setShowCurrentTime(bool value) async {
    setState(() {
      _showCurrentTime = value;
    });

    await _settingsService.saveShowCurrentTime(value);
  }

  Future<void> _setShowCurrentSeconds(bool value) async {
    setState(() {
      _showCurrentSeconds = value;
    });

    await _settingsService.saveShowCurrentSeconds(value);
  }

  Future<void> _setUse24Hour(bool value) async {
    setState(() {
      _use24Hour = value;
    });

    await _settingsService.saveUse24Hour(value);
  }

  Future<void> _setLanguage(AppLanguage value) async {
    setState(() {
      _language = value;
    });

    widget.menuController.language.value = value;

    await _settingsService.saveLanguage(value);
  }

  void _openAbout() {
    if (_isAboutOpen || _isSettingsOpen || _isBreakDialogOpen) {
      return;
    }

    _controlHideTimer?.cancel();
    setState(() {
      _isAboutOpen = true;
      _controlsVisible = true;
    });

    showShowTimeAboutDialog(context: context, language: _language).whenComplete(
      () {
        if (!mounted) {
          return;
        }

        setState(() {
          _isAboutOpen = false;
        });
        _shortcutFocusNode.requestFocus();
        if (_timerController.status == ShowTimerStatus.running) {
          _scheduleControlHide();
        }
      },
    );
  }

  void _openSettings() {
    if (_isSettingsOpen || _isBreakDialogOpen) {
      return;
    }

    _controlHideTimer?.cancel();

    setState(() {
      _isSettingsOpen = true;
      _controlsVisible = false;
    });

    showSettingsSheet(
      context: context,
      language: _language,
      commentAlignment: _commentAlignment,
      showCurrentTime: _showCurrentTime,
      showCurrentSeconds: _showCurrentSeconds,
      use24Hour: _use24Hour,
      isAlwaysOnTop: _isAlwaysOnTop,
      showAlwaysOnTopOption: isDesktopPlatform,
      breakFeatureEnabled: _breakFeatureEnabled,
      breakDuration: _breakDuration,
      onLanguageChanged: _setLanguage,
      onCommentAlignmentChanged: _setCommentAlignment,
      onShowCurrentTimeChanged: _setShowCurrentTime,
      onShowCurrentSecondsChanged: _setShowCurrentSeconds,
      onUse24HourChanged: _setUse24Hour,
      onAlwaysOnTopChanged: (value) async {
        if (value != _isAlwaysOnTop) {
          await _toggleAlwaysOnTop();
        }
      },
      onBreakFeatureEnabledChanged: _setBreakFeatureEnabled,
      onBreakDurationChanged: _setBreakDuration,
    ).whenComplete(() {
      if (!mounted) {
        return;
      }

      setState(() {
        _isSettingsOpen = false;
      });

      _shortcutFocusNode.requestFocus();

      if (_timerController.status == ShowTimerStatus.running) {
        _scheduleControlHide();
      }
    });
  }

  // ---------------------------------------------------------------------------
  // 表示フォーマット
  // ---------------------------------------------------------------------------

  Color get _showTimeColor {
    switch (_timerController.status) {
      case ShowTimerStatus.idle:
        return Colors.white;
      case ShowTimerStatus.running:
        return const Color(0xFF69F0AE);
      case ShowTimerStatus.paused:
        return const Color(0xFFFFC107);
      case ShowTimerStatus.onBreak:
        return const Color(0xFFFF9100);
    }
  }

  double _clamp(double value, double minimum, double maximum) {
    return value.clamp(minimum, maximum).toDouble();
  }

  String _formatClockTime(DateTime time) {
    final hours = _use24Hour
        ? time.hour.toString()
        : (() {
            var displayHour = time.hour % 12;
            if (displayHour == 0) {
              displayHour = 12;
            }
            return displayHour.toString();
          })();

    final minutes = time.minute.toString().padLeft(2, '0');

    if (_use24Hour) {
      return '$hours:$minutes';
    }

    final period = time.hour >= 12 ? 'PM' : 'AM';
    return '$hours:$minutes $period';
  }

  // ---------------------------------------------------------------------------
  // 上部アイコン
  // ---------------------------------------------------------------------------

  Widget _buildTopRightControls() {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Tooltip(
          message: _t('表示設定', 'Display Settings'),
          child: IconButton(
            onPressed: _openSettings,
            iconSize: 23,
            splashRadius: 22,
            color: Colors.white54,
            icon: const Icon(Icons.settings),
          ),
        ),
        if (isDesktopPlatform)
          Tooltip(
            message: _isAlwaysOnTop
                ? _t('最前面固定を解除', 'Disable Always on Top')
                : _t('常に最前面に固定', 'Enable Always on Top'),
            child: IconButton(
              onPressed: _toggleAlwaysOnTop,
              iconSize: 23,
              splashRadius: 22,
              color: _isAlwaysOnTop ? const Color(0xFF69F0AE) : Colors.white38,
              icon: Icon(
                _isAlwaysOnTop ? Icons.push_pin : Icons.push_pin_outlined,
              ),
            ),
          ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // 表示コメント
  // ---------------------------------------------------------------------------

  Widget _buildShowTitle({
    required double fontSize,
    required double availableWidth,
    int maxLines = 2,
    bool showEmptyIcon = true,
    double textRightPadding = 18,
  }) {
    final textAlign = switch (_commentAlignment) {
      CommentAlignment.left => TextAlign.left,
      CommentAlignment.center => TextAlign.center,
      CommentAlignment.right => TextAlign.right,
    };

    return ShowTitle(
      title: _showTitle,
      fontSize: fontSize,
      availableWidth: availableWidth,
      maxLines: maxLines,
      showEmptyIcon: showEmptyIcon,
      textRightPadding: textRightPadding,
      textAlign: textAlign,
      emptyTitleLabel: _t('コメントを入力', 'Enter Comment'),
      editTitleLabel: _t('表示コメントを編集', 'Edit Display Comment'),
      onBeginEditing: _showTitleEditDialog,
    );
  }

  // ---------------------------------------------------------------------------
  // 操作ボタン
  // ---------------------------------------------------------------------------

  // iPadとiPhone横画面の未入力アイコンはコメント表示から
  // 独立させ、歯車と同じ48pxのタップ領域・画面端余白で配置します。
  Widget _buildCornerCommentIcon() {
    return IconButton(
      tooltip: _t('コメントを入力', 'Enter Comment'),
      onPressed: _showTitleEditDialog,
      iconSize: 23,
      color: Colors.white38,
      icon: const Icon(Icons.edit),
    );
  }

  // ---------------------------------------------------------------------------
  // 休憩中の再開予定時刻
  // ---------------------------------------------------------------------------

  DateTime? get _breakEndsAt => _timerController.breakEndsAt;

  bool get _isOnBreakWithEndTime =>
      _timerController.isOnBreak && _breakEndsAt != null;

  bool get _isBreakEndingSoon {
    final endsAt = _breakEndsAt;
    if (!_isOnBreakWithEndTime || endsAt == null) {
      return false;
    }

    final remaining = endsAt.difference(DateTime.now());
    return !remaining.isNegative && remaining <= const Duration(minutes: 1);
  }

  // 休憩中の再開予定時刻。「再開予定」ラベル＋大きな時刻の2段表示。
  // timeFontSizeは現在時刻表示の50〜65%を目安に、currentTimeFontSizeから算出します。
  Widget _buildBreakResumeArea({
    required double currentTimeFontSize,
    required double labelFontSize,
    required double labelGap,
    required double outerGap,
    double? maxWidth,
  }) {
    final breakEndsAt = _breakEndsAt;
    final isOnBreak = _isOnBreakWithEndTime;

    return AnimatedSize(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: !isOnBreak
          ? const SizedBox.shrink()
          : Padding(
              padding: EdgeInsets.symmetric(vertical: outerGap),
              child: BreakResumeDisplay(
                resumeAt: breakEndsAt!,
                use24Hour: _use24Hour,
                isEndingSoon: _isBreakEndingSoon,
                label: _t('再開予定', 'RESUMES AT'),
                labelFontSize: labelFontSize,
                timeFontSize: currentTimeFontSize * 0.58,
                labelGap: labelGap,
                maxWidth: maxWidth,
              ),
            ),
    );
  }

  // ---------------------------------------------------------------------------
  // iPad横画面（Time Schedule系アプリと共通の視覚言語）
  // 左(約69%): メイン情報列。上から現在時刻→公演時間（最も大きく強調）→
  //            再開予定（常に高さを予約し、休憩中だけ中身を表示）→
  //            操作ボタン（列の下端）。すべて左揃え・共通のリーディング
  //            エッジで統一します。
  // 右(約31%): コメント欄。細い縦の仕切り線で左と分離します。
  // ---------------------------------------------------------------------------

  Widget _buildTabletLandscapeLayout({
    required BuildContext layoutContext,
    required double width,
    required double height,
  }) {
    const dividerColor = Colors.white12;
    const labelColor = Colors.white54;

    final horizontalPadding = _clamp(width * 0.045, 32, 64);
    final verticalPadding = _clamp(height * 0.040, 24, 40);
    final columnGap = _clamp(width * 0.035, 28, 48);

    final contentWidth = width - (horizontalPadding * 2);
    final contentHeight = height - (verticalPadding * 2);

    final rawMainWidth = (contentWidth - columnGap) * 0.69;
    final rawSidebarWidth = (contentWidth - columnGap) * 0.31;
    final rawCommentFontSize = _clamp(rawSidebarWidth * 0.075, 18, 26);

    // メモ欄との境界線を、メモ文字およそ1文字分（フォントサイズ相当の
    // 全角文字の送り幅を近似）だけ左へ動かし、メモ欄を少し広げます。
    final boundaryShift = rawCommentFontSize;
    final mainWidth = rawMainWidth - boundaryShift;
    final sidebarWidth = rawSidebarWidth + boundaryShift;

    // 日本語の140文字を8行程度に収められる折り返し幅を確保します。
    final commentFontSize = _clamp(sidebarWidth * 0.075, 18, 26);
    // 入力上限は8行のまま。各入力行が折り返した場合も8行目まで
    // 省略せず表示できるよう、描画側には最大2行分ずつ確保します。
    const commentMaxLines = 16;

    final buttonHeight = _clamp(contentHeight * 0.13, 56, 84);
    final buttonWidth = _clamp(mainWidth * 0.55, 280, 380);
    final buttonFontSize = _clamp(mainWidth * 0.060, 19, 26);
    final buttonGap = _clamp(contentHeight * 0.028, 12, 24);
    final buttonBottomGap = _clamp(contentHeight * 0.045, 32, 44);

    final labelFontSize = _clamp(mainWidth * 0.032, 15, 20);
    final labelGap = _clamp(contentHeight * 0.007, 4, 8);
    final currentTimeFontSize = _clamp(mainWidth * 0.130, 40, 64);
    final showTimeFontSize = _clamp(mainWidth * 0.260, 84, 148);
    final blockGap = _clamp(contentHeight * 0.020, 8, 20);

    final isOnBreak = _isOnBreakWithEndTime;

    // 再開予定は公演時間の下に常に同じ高さのスロットとして予約し
    // （休憩中でなくても高さは変わらず、中身だけ非表示にする）、休憩の
    // 開始・終了で現在時刻・公演時間の位置やサイズが変化しないように
    // します。現在時刻・公演時間・再開予定はいずれも「ラベル→値」の
    // 縦積みパターンで統一します。数字のフォントサイズも現在時刻と
    // 再開予定で完全に揃えます。
    final resumeTimeFontSize = currentTimeFontSize;
    final resumeAreaHeight =
        (labelFontSize * 1.3) +
        labelGap +
        (resumeTimeFontSize * SectionDisplayStyle.valueBoxHeightFactor);
    // 公演時間タイマーの直下（再開予定まで）は、他のブロック間より
    // 詰めた間隔にします。
    final resumeGap = _clamp(blockGap * 0.2, 3, 5);

    // 現在時刻→公演時間、公演時間→再開予定の間隔をそれぞれ約5mm
    // 詰めます。iPad(A16, 10.9インチ/11インチ級, 論理解像度換算で
    // 約5.2pt/mm)を基準に、5mm ≒ 26ptとして計算しています。現在時刻
    // 自体の位置・サイズはここでは変更していません。
    const double gapReductionStep = 26.0;

    // 公演時間の自然な高さ（ラベル1行＋間隔＋ShowElapsedDisplay本体）。
    // Align.centerで画面（メイン列の時計エリア）に対して常に垂直中央に
    // 配置するため、再開予定の縦位置を求めるのにこの値を使います。
    final showTimeNaturalHeight =
        labelFontSize * 1.2 +
        labelGap +
        showTimeFontSize * SectionDisplayStyle.valueBoxHeightFactor;

    // コメント欄の先頭は現在時刻のラベル上端と高さを揃えます
    // （ShowTitle内のテキスト上余白12pxを相殺）。
    final commentTop = (_showCurrentTime ? 0.0 : 40.0) - 12;

    final controlsAreVisible =
        _controlsVisible &&
        !_isTitleDialogOpen &&
        !_isSettingsOpen &&
        !_isAboutOpen &&
        !_isBreakDialogOpen;

    final currentTimeDisplay = _showCurrentTime
        ? Align(
            key: const ValueKey('tablet-landscape-current-time'),
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: mainWidth,
              child: CurrentTimeDisplay(
                label: _t('現在時刻', 'CURRENT TIME'),
                showSeconds: _showCurrentSeconds,
                use24Hour: _use24Hour,
                labelFontSize: labelFontSize,
                timeFontSize: currentTimeFontSize,
                labelGap: labelGap,
                crossAxisAlignment: CrossAxisAlignment.start,
                valueAlignment: Alignment.centerLeft,
                labelColor: labelColor,
                labelFontWeight: SectionDisplayStyle.labelFontWeight,
                labelLetterSpacing: SectionDisplayStyle.labelLetterSpacing,
                valueBoxHeightFactor: SectionDisplayStyle.valueBoxHeightFactor,
              ),
            ),
          )
        : const SizedBox.shrink();

    final showTimeDisplay = Transform.translate(
      // 現在時刻との間隔を約5mm詰めるため、本来の中央揃え位置から
      // gapReductionStep分だけ上へ描画位置をずらします（現在時刻自体は
      // 動きません）。
      offset: const Offset(0, -gapReductionStep),
      child: Align(
        key: const ValueKey('tablet-landscape-show-time'),
        alignment: Alignment.centerLeft,
        child: SizedBox(
          width: mainWidth,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _t('公演時間', 'SHOW TIME'),
                style: SectionDisplayStyle.label(
                  fontSize: labelFontSize,
                  color: labelColor,
                ),
              ),
              SizedBox(height: labelGap),
              ShowElapsedDisplay(
                elapsed: _timerController.elapsed,
                color: _showTimeColor,
                fontSize: showTimeFontSize,
                // 下端をボックスの下端に揃え、値ボックス内の余白を
                // ラベル側だけに寄せることで、再開予定との間隔が
                // 見かけの余白の影響を受けず詰まって見えるようにします。
                alignment: Alignment.bottomLeft,
                boxHeightFactor: SectionDisplayStyle.valueBoxHeightFactor,
              ),
            ],
          ),
        ),
      ),
    );

    final resumeDisplay = Positioned(
      key: const ValueKey('tablet-landscape-resume'),
      left: 0,
      width: mainWidth,
      // 公演時間がgapReductionStep分上へ移動したのに追従しつつ、
      // 公演時間→再開予定の間隔もさらにgapReductionStep分（合計約
      // 10mm＝5mm×2）詰めます。今すぐ再開ボタンの位置はここでは
      // 一切参照していないため動きません。
      top:
          (contentHeight / 2) +
          (showTimeNaturalHeight / 2) +
          resumeGap -
          (gapReductionStep * 2),
      height: resumeAreaHeight,
      child: !isOnBreak
          ? const SizedBox.shrink()
          : FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: BreakResumeDisplay(
                resumeAt: _breakEndsAt!,
                use24Hour: _use24Hour,
                isEndingSoon: _isBreakEndingSoon,
                label: _t('再開予定', 'RESUMES AT'),
                labelFontSize: labelFontSize,
                timeFontSize: resumeTimeFontSize,
                labelGap: labelGap,
                maxWidth: mainWidth,
                crossAxisAlignment: CrossAxisAlignment.start,
                labelTextAlign: TextAlign.left,
                valueAlignment: Alignment.centerLeft,
                labelColor: labelColor,
                valueFontWeight: SectionDisplayStyle.valueFontWeight,
                valueBoxHeightFactor: SectionDisplayStyle.valueBoxHeightFactor,
              ),
            ),
    );

    final mainColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Stack(
            clipBehavior: Clip.none,
            children: [currentTimeDisplay, showTimeDisplay, resumeDisplay],
          ),
        ),
        SizedBox(
          key: const ValueKey('tablet-landscape-gap-clock-button'),
          height: buttonGap,
        ),
        Align(
          key: const ValueKey('tablet-landscape-button'),
          alignment: Alignment.center,
          child: SizedBox(
            width: buttonWidth,
            height: buttonHeight,
            child: AnimatedSwitcher(
              duration: Duration.zero,
              child: MainControls(
                status: _timerController.status,
                controlsVisible: controlsAreVisible,
                width: buttonWidth,
                height: buttonHeight,
                fontSize: buttonFontSize,
                onStart: _startShowTime,
                onPause: _pauseShowTime,
                onResume: _resumeShowTime,
                breakFeatureEnabled: _breakFeatureEnabled,
                onStartBreak: () {
                  unawaited(_startBreakFlow());
                },
                onResumeFromBreakNow: _resumeFromBreakNow,
                startLabel: _t('スタート', 'START'),
                pauseLabel: _t('一時停止', 'PAUSE'),
                resumeLabel: _t('再開', 'RESUME'),
                breakLabel: _t('休憩', 'Start Break'),
                resumeFromBreakLabel: _t('今すぐ再開', 'Resume Now'),
                resetButton: HoldResetButton(
                  width: (buttonWidth - 12) / 2,
                  height: buttonHeight,
                  fontSize: buttonFontSize,
                  onReset: _resetShowTime,
                  resetLabel: _t('リセット', 'RESET'),
                  holdLabel: _t('ホールド', 'HOLD'),
                ),
              ),
            ),
          ),
        ),
        SizedBox(
          key: const ValueKey('tablet-landscape-button-bottom-gap'),
          height: buttonBottomGap,
        ),
      ],
    );

    final sidebar = Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned(
          top: commentTop,
          left: 0,
          right: 0,
          bottom: 0,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.topLeft,
            child: SizedBox(
              key: const ValueKey('tablet-landscape-comment'),
              width: sidebarWidth,
              child: _buildShowTitle(
                fontSize: commentFontSize,
                availableWidth: sidebarWidth,
                maxLines: commentMaxLines,
                showEmptyIcon: false,
              ),
            ),
          ),
        ),
      ],
    );

    return Stack(
      fit: StackFit.expand,
      children: [
        Padding(
          padding: EdgeInsets.symmetric(
            horizontal: horizontalPadding,
            vertical: verticalPadding,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                key: const ValueKey('tablet-landscape-main-column'),
                width: mainWidth,
                child: mainColumn,
              ),
              SizedBox(
                width: columnGap,
                child: Center(
                  child: Container(
                    key: const ValueKey('tablet-landscape-divider'),
                    width: 1,
                    color: dividerColor,
                  ),
                ),
              ),
              SizedBox(
                key: const ValueKey('tablet-landscape-sidebar'),
                width: sidebarWidth,
                child: sidebar,
              ),
            ],
          ),
        ),
        if (_showTitle.trim().isEmpty)
          Positioned(
            // サイドバー左端に鉛筆を置き、右上の歯車とは別の位置にします。
            left: horizontalPadding + mainWidth + columnGap - 4,
            top: 10 - (8 - MediaQuery.paddingOf(context).top).clamp(0, 8),
            child: _buildCornerCommentIcon(),
          ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // iPad縦画面（Time Schedule系アプリと共通の視覚言語）
  // 単一のリーディングエッジに左揃え: 現在時刻 → 公演時間（最も大きく
  // 強調） → 再開予定（常に高さを予約し、休憩中だけ中身を表示） →
  // 細い横の仕切り線 → コメント（最大16行）。操作ボタンは下部中央に
  // 従来どおりの安全マージンで固定します。
  // ---------------------------------------------------------------------------

  Widget _buildTabletPortraitLayout({
    required double width,
    required double height,
  }) {
    const dividerColor = Colors.white12;
    const labelColor = Colors.white54;

    final horizontalPadding = _clamp(width * 0.060, 32, 72);
    final topPadding = _clamp(height * 0.035, 20, 40);
    // iPhoneと同じようにホームインジケータから十分離して配置します。
    final bottomPadding = _clamp(height * 0.065, 60, 88);

    final contentWidth = width - (horizontalPadding * 2);

    final labelFontSize = _clamp(contentWidth * 0.026, 16, 22);
    final labelGap = _clamp(height * 0.003, 3, 5);
    final currentTimeFontSize = _clamp(contentWidth * 0.110, 44, 64);
    // 公演時間は縦画面で最も大きく強調する主役の要素です。
    final showTimeFontSize = _clamp(contentWidth * 0.260, 110, 180);
    final blockGap = _clamp(height * 0.016, 12, 22);
    // 公演時間タイマーの直下（再開予定スロットまで）は、他のブロック間
    // より詰めた間隔にします。
    final showTimeToResumeGap = _clamp(blockGap * 0.25, 3, 6);
    // 公演時間タイマーの値ボックスは下端揃え（再開予定との間隔を詰める
    // ため）にしているので、余白係数を横画面より少し小さくすることで
    // 「公演時間」ラベルから数字までの間隔（＝ボックス上端の余白）も
    // 詰めます。横画面はこの対象外（現状のバランスを維持）です。
    const showTimeBoxHeightFactor = 1.14;

    final isOnBreak = _isOnBreakWithEndTime;

    // 再開予定は公演時間の下に常に同じ高さで予約し（休憩でなくても
    // 高さは変わらず、中身だけ非表示にする）、休憩の開始・終了で
    // 現在時刻・公演時間・コメント・ボタンの位置が動きません。数字の
    // フォントサイズも現在時刻と再開予定で完全に揃えます。
    final resumeTimeFontSize = currentTimeFontSize;
    final resumeAreaHeight =
        (labelFontSize * 1.3) +
        labelGap +
        (resumeTimeFontSize * SectionDisplayStyle.valueBoxHeightFactor);

    final dividerGap = _clamp(height * 0.014, 10, 18);

    // 「表示コメントを編集」ダイアログの入力欄と同じ文字サイズに揃えます
    // （_ShowCommentEditDialogStateのpreviewFontSize・isTablet分岐と同じ式）。
    // ダイアログはMediaQuery.of(context).size（画面全体の論理サイズ）を
    // 基準にしているため、SafeAreaで狭められたLayoutBuilderのwidthでは
    // なく、こちらも画面全体の幅を使って揃えます。縦画面ではFittedBoxに
    // よる自動縮小をやめ、常にこのサイズで表示し、収まりきらない分は
    // 下のcommentMaxLinesで行数を減らして対応します。
    final commentFontSize = _clamp(
      MediaQuery.sizeOf(context).width * 0.032,
      22,
      32,
    );

    final buttonHeight = _clamp(height * 0.075, 60, 84);
    final buttonWidth = _clamp(width * 0.65, 320, 680);
    final buttonFontSize = _clamp(contentWidth * 0.045, 22, 30);
    final buttonTopGap = _clamp(height * 0.020, 16, 26);

    // コメント欄の上端（鉛筆アイコンの位置決めに使用）。ここまでの要素は
    // すべて固定高さのため、LayoutBuilderなしで解析的に求まります。
    final naturalHeightAboveComment =
        topPadding +
        (_showCurrentTime
            ? labelFontSize * 1.2 +
                  labelGap +
                  currentTimeFontSize *
                      SectionDisplayStyle.valueBoxHeightFactor +
                  blockGap
            : 0) +
        labelFontSize * 1.2 +
        labelGap +
        showTimeFontSize * showTimeBoxHeightFactor +
        showTimeToResumeGap +
        resumeAreaHeight +
        dividerGap +
        1 +
        dividerGap;

    // コメント欄（Expanded）に実際に使える高さ。naturalHeightAboveComment
    // にはtopPaddingが含まれているため、ここではbottomPaddingとボタン分
    // だけを追加で差し引きます。文字サイズは固定のまま、収まる行数だけを
    // _resolveCommentMaxLinesで決め、自動縮小は行いません。
    final availableCommentHeight =
        height -
        naturalHeightAboveComment -
        buttonTopGap -
        buttonHeight -
        bottomPadding;

    final commentMaxLines = _resolveCommentMaxLines(
      candidates: const [16, 14, 12, 10, 8, 6, 4, 2, 1],
      fontSize: commentFontSize,
      availableHeight: availableCommentHeight,
    );

    final controlsAreVisible =
        _controlsVisible &&
        !_isTitleDialogOpen &&
        !_isSettingsOpen &&
        !_isAboutOpen &&
        !_isBreakDialogOpen;

    final content = Padding(
      padding: EdgeInsets.fromLTRB(
        horizontalPadding,
        topPadding,
        horizontalPadding,
        bottomPadding,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_showCurrentTime) ...[
            SizedBox(
              key: const ValueKey('tablet-portrait-current-time'),
              width: contentWidth,
              child: CurrentTimeDisplay(
                label: _t('現在時刻', 'CURRENT TIME'),
                showSeconds: _showCurrentSeconds,
                use24Hour: _use24Hour,
                labelFontSize: labelFontSize,
                timeFontSize: currentTimeFontSize,
                labelGap: labelGap,
                crossAxisAlignment: CrossAxisAlignment.start,
                valueAlignment: Alignment.centerLeft,
                labelColor: labelColor,
                labelFontWeight: SectionDisplayStyle.labelFontWeight,
                labelLetterSpacing: SectionDisplayStyle.labelLetterSpacing,
                valueBoxHeightFactor: SectionDisplayStyle.valueBoxHeightFactor,
              ),
            ),
            SizedBox(height: blockGap),
          ],

          SizedBox(
            key: const ValueKey('tablet-portrait-show-time'),
            width: contentWidth,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _t('公演時間', 'SHOW TIME'),
                  style: SectionDisplayStyle.label(
                    fontSize: labelFontSize,
                    color: labelColor,
                  ),
                ),
                SizedBox(height: labelGap),
                ShowElapsedDisplay(
                  elapsed: _timerController.elapsed,
                  color: _showTimeColor,
                  fontSize: showTimeFontSize,
                  alignment: Alignment.centerLeft,
                  // 固定高さのボックスをやめ、数字の自然な高さで表示します。
                  // 見えない余白がゼロになるため、ラベル→数字の間隔は
                  // labelGapのみで決まり、数字→再開予定の間隔は
                  // showTimeToResumeGapのみで決まります（どちらも
                  // 数字のフォントサイズの影響を受けません）。
                  constrainHeight: false,
                ),
              ],
            ),
          ),

          SizedBox(height: showTimeToResumeGap),

          SizedBox(
            key: const ValueKey('tablet-portrait-resume-area'),
            width: contentWidth,
            height: resumeAreaHeight,
            child: !isOnBreak
                ? null
                : FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: BreakResumeDisplay(
                      resumeAt: _breakEndsAt!,
                      use24Hour: _use24Hour,
                      isEndingSoon: _isBreakEndingSoon,
                      label: _t('再開予定', 'RESUMES AT'),
                      labelFontSize: labelFontSize,
                      timeFontSize: resumeTimeFontSize,
                      labelGap: labelGap,
                      maxWidth: contentWidth,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      labelTextAlign: TextAlign.left,
                      valueAlignment: Alignment.centerLeft,
                      labelColor: labelColor,
                      valueFontWeight: SectionDisplayStyle.valueFontWeight,
                      valueBoxHeightFactor:
                          SectionDisplayStyle.valueBoxHeightFactor,
                    ),
                  ),
          ),

          SizedBox(height: dividerGap),
          Container(
            key: const ValueKey('tablet-portrait-divider'),
            width: contentWidth,
            height: 1,
            color: dividerColor,
          ),
          SizedBox(height: dividerGap),

          // コメントはExpanded（tight）で包み、常に同じ高さを確保します。
          // 中の見え方（未入力時は空／入力済みはテキスト）が変わっても
          // この外枠の高さは変化しないため、入力の有無でボタン位置が
          // 動きません。
          //
          // 文字サイズは「表示コメントを編集」ダイアログの入力欄と常に
          // 同じ（commentFontSize）です。以前はFittedBox(BoxFit.scaleDown)
          // で縦横同じ比率に縮小していましたが、16行分の予約高さが実際に
          // 使える高さを超えるたびに文字が編集欄より小さく見えてしまう
          // 問題がありました。今は文字サイズを固定し、代わりに収まる行数
          // （commentMaxLines）だけをあらかじめ計算して渡すことで、
          // 自動縮小せずに長い行はTextの折り返し（softWrap）で表示します。
          Expanded(
            key: const ValueKey('tablet-portrait-comment-slot'),
            child: Align(
              alignment: Alignment.topCenter,
              child: SizedBox(
                key: const ValueKey('tablet-portrait-comment'),
                width: contentWidth,
                child: _buildShowTitle(
                  fontSize: commentFontSize,
                  availableWidth: contentWidth,
                  maxLines: commentMaxLines,
                  showEmptyIcon: false,
                ),
              ),
            ),
          ),

          SizedBox(height: buttonTopGap),

          Align(
            key: const ValueKey('tablet-portrait-button'),
            alignment: Alignment.center,
            child: SizedBox(
              width: buttonWidth,
              height: buttonHeight,
              child: AnimatedSwitcher(
                duration: Duration.zero,
                child: MainControls(
                  status: _timerController.status,
                  controlsVisible: controlsAreVisible,
                  width: buttonWidth,
                  height: buttonHeight,
                  fontSize: buttonFontSize,
                  onStart: _startShowTime,
                  onPause: _pauseShowTime,
                  onResume: _resumeShowTime,
                  breakFeatureEnabled: _breakFeatureEnabled,
                  onStartBreak: () {
                    unawaited(_startBreakFlow());
                  },
                  onResumeFromBreakNow: _resumeFromBreakNow,
                  startLabel: _t('スタート', 'START'),
                  pauseLabel: _t('一時停止', 'PAUSE'),
                  resumeLabel: _t('再開', 'RESUME'),
                  breakLabel: _t('休憩', 'Start Break'),
                  resumeFromBreakLabel: _t('今すぐ再開', 'Resume Now'),
                  resetButton: HoldResetButton(
                    width: (buttonWidth - 12) / 2,
                    height: buttonHeight,
                    fontSize: buttonFontSize,
                    onReset: _resetShowTime,
                    resetLabel: _t('リセット', 'RESET'),
                    holdLabel: _t('ホールド', 'HOLD'),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );

    if (_showTitle.trim().isNotEmpty) {
      return content;
    }

    return Stack(
      fit: StackFit.expand,
      children: [
        content,
        Positioned(
          top: naturalHeightAboveComment + 2,
          right: horizontalPadding - 6,
          child: _buildCornerCommentIcon(),
        ),
      ],
    );
  }

  // iPadと同じ情報順序・左揃え。休憩予定の領域を常に予約し、
  // 縦画面では下に、横画面では右にコメントを配置します。
  Widget _buildPhoneLayout({required double width, required double height}) {
    final landscape = width > height;
    final prefix = landscape ? 'phone-landscape' : 'phone-portrait';
    final horizontalPadding = _clamp(width * 0.045, 16, 32);
    final topPadding = landscape ? 12.0 : 28.0;
    final bottomPadding = landscape ? 12.0 : 28.0;
    final contentWidth = width - horizontalPadding * 2;
    final columnGap = landscape ? 24.0 : 0.0;
    final mainWidth = landscape
        ? (contentWidth - columnGap) * 0.64
        : contentWidth;
    // 右上の歯車アイコンの列に近い位置までメモ欄の右端を広げるため、
    // 横画面だけ右側の外側余白をhorizontalPaddingより小さくします。
    // ボタン幅・仕切り線の位置はmainWidth基準のままなので動きません。
    const landscapeRightPadding = 10.0;
    final sidebarWidth = landscape
        ? width -
              horizontalPadding -
              mainWidth -
              columnGap -
              landscapeRightPadding
        : contentWidth - mainWidth - columnGap;
    final buttonHeight = landscape ? 48.0 : 58.0;
    final buttonWidth = _clamp(
      mainWidth * 0.86,
      240,
      330,
    ).clamp(0.0, mainWidth);
    final buttonFontSize = landscape ? 18.0 : 20.0;
    final buttonGap = landscape ? 8.0 : 16.0;
    final labelFontSize = landscape ? 12.0 : 14.0;
    const labelGap = 3.0;
    final currentTimeFontSize = landscape
        ? 32.0
        : _clamp(mainWidth * 0.14, 40, 52);
    final showTimeFontSize = landscape
        ? _clamp(mainWidth * 0.21, 56, 84)
        : _clamp(mainWidth * 0.26, 72, 100);
    final blockGap = landscape ? 6.0 : 12.0;
    const showResumeGap = 3.0;

    // 元の数字・ラベル・間隔を一つのブロックとして拡大します。
    // フォントだけを大きくすると、公演時間のみ内部の幅制限で縮小され、
    // 他の時計との比率が崩れるため、まず元の描画幅を求めます。
    var clockDesignWidth = mainWidth;
    if (landscape) {
      final hours = _timerController.elapsed.inHours.toString().padLeft(2, '0');
      final painter = TextPainter(
        text: TextSpan(
          text: '$hours:00:00',
          style: TextStyle(
            fontSize: showTimeFontSize,
            fontWeight: FontWeight.bold,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
      )..layout();
      clockDesignWidth = (painter.width + 0.5).clamp(0.0, mainWidth);
      painter.dispose();
    }
    // 時計だけ左余白も使います。ボタン・仕切り線の基準幅は変えません。
    final clockLeftExtension = landscape ? horizontalPadding - 8.0 : 0.0;
    final resumeAreaHeight =
        labelFontSize * 1.6 +
        labelGap +
        currentTimeFontSize * SectionDisplayStyle.valueBoxHeightFactor;
    final commentFontSize = _clamp(
      MediaQuery.sizeOf(context).shortestSide * 0.05,
      16,
      20,
    );
    final controlsAreVisible =
        _controlsVisible &&
        !_isTitleDialogOpen &&
        !_isSettingsOpen &&
        !_isAboutOpen &&
        !_isBreakDialogOpen;

    final clocks = SizedBox(
      width: clockDesignWidth,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_showCurrentTime) ...[
            CurrentTimeDisplay(
              label: _t('現在時刻', 'CURRENT TIME'),
              showSeconds: _showCurrentSeconds,
              use24Hour: _use24Hour,
              labelFontSize: labelFontSize,
              timeFontSize: currentTimeFontSize,
              labelGap: labelGap,
              crossAxisAlignment: CrossAxisAlignment.start,
              valueAlignment: Alignment.centerLeft,
              labelColor: Colors.white54,
              labelFontWeight: SectionDisplayStyle.labelFontWeight,
              labelLetterSpacing: SectionDisplayStyle.labelLetterSpacing,
              valueBoxHeightFactor: SectionDisplayStyle.valueBoxHeightFactor,
            ),
            SizedBox(height: blockGap),
          ],
          Text(
            _t('公演時間', 'SHOW TIME'),
            style: SectionDisplayStyle.label(
              fontSize: labelFontSize,
              color: Colors.white54,
            ),
          ),
          SizedBox(height: labelGap),
          ShowElapsedDisplay(
            key: ValueKey('$prefix-show-time'),
            elapsed: _timerController.elapsed,
            color: _showTimeColor,
            fontSize: showTimeFontSize,
            alignment: Alignment.centerLeft,
            constrainHeight: false,
          ),
          SizedBox(height: showResumeGap),
          SizedBox(
            key: ValueKey('$prefix-resume-area'),
            width: clockDesignWidth,
            height: resumeAreaHeight,
            child: !_isOnBreakWithEndTime
                ? null
                : FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.topLeft,
                    child: BreakResumeDisplay(
                      resumeAt: _breakEndsAt!,
                      use24Hour: _use24Hour,
                      isEndingSoon: _isBreakEndingSoon,
                      label: _t('再開予定', 'RESUMES AT'),
                      labelFontSize: labelFontSize,
                      timeFontSize: currentTimeFontSize,
                      labelGap: labelGap,
                      maxWidth: clockDesignWidth,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      labelTextAlign: TextAlign.left,
                      valueAlignment: Alignment.centerLeft,
                      labelColor: Colors.white54,
                      valueFontWeight: SectionDisplayStyle.valueFontWeight,
                      valueBoxHeightFactor:
                          SectionDisplayStyle.valueBoxHeightFactor,
                    ),
                  ),
          ),
        ],
      ),
    );

    Widget comment(double availableWidth) => LayoutBuilder(
      builder: (context, constraints) {
        final lines = _resolveCommentMaxLines(
          candidates: const [16, 14, 12, 10, 8, 6, 4, 2, 1],
          fontSize: commentFontSize,
          availableHeight: constraints.maxHeight - 24,
        );
        return Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            key: ValueKey('$prefix-comment'),
            width: availableWidth,
            child: _buildShowTitle(
              fontSize: commentFontSize,
              availableWidth: availableWidth,
              maxLines: lines,
              textRightPadding: landscape ? 0 : 18,
            ),
          ),
        );
      },
    );

    final controls = Center(
      child: SizedBox(
        key: ValueKey('$prefix-button'),
        width: buttonWidth,
        height: buttonHeight,
        child: MainControls(
          status: _timerController.status,
          controlsVisible: controlsAreVisible,
          width: buttonWidth,
          height: buttonHeight,
          fontSize: buttonFontSize,
          onStart: _startShowTime,
          onPause: _pauseShowTime,
          onResume: _resumeShowTime,
          breakFeatureEnabled: _breakFeatureEnabled,
          onStartBreak: () {
            unawaited(_startBreakFlow());
          },
          onResumeFromBreakNow: _resumeFromBreakNow,
          startLabel: _t('スタート', 'START'),
          pauseLabel: _t('一時停止', 'PAUSE'),
          resumeLabel: _t('再開', 'RESUME'),
          breakLabel: _t('休憩', 'Start Break'),
          resumeFromBreakLabel: _t('今すぐ再開', 'Resume Now'),
          resetButton: HoldResetButton(
            width: (buttonWidth - 12) / 2,
            height: buttonHeight,
            fontSize: buttonFontSize,
            onReset: _resetShowTime,
            resetLabel: _t('リセット', 'RESET'),
            holdLabel: _t('ホールド', 'HOLD'),
          ),
        ),
      ),
    );

    return Padding(
      padding: EdgeInsets.fromLTRB(
        horizontalPadding,
        topPadding,
        landscape ? landscapeRightPadding : horizontalPadding,
        bottomPadding,
      ),
      child: landscape
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  width: mainWidth,
                  child: Column(
                    children: [
                      Expanded(
                        child: Stack(
                          clipBehavior: Clip.none,
                          children: [
                            Positioned(
                              left: -clockLeftExtension,
                              top: 0,
                              bottom: 0,
                              width: mainWidth + clockLeftExtension,
                              child: Align(
                                alignment: Alignment.topLeft,
                                child: SizedBox(
                                  width: (clockDesignWidth * 1.4).clamp(
                                    0.0,
                                    mainWidth + clockLeftExtension,
                                  ),
                                  child: FittedBox(
                                    fit: BoxFit.contain,
                                    alignment: Alignment.topLeft,
                                    child: clocks,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      SizedBox(height: buttonGap),
                      controls,
                    ],
                  ),
                ),
                SizedBox(
                  width: columnGap,
                  child: Center(
                    child: Container(
                      key: ValueKey('$prefix-divider'),
                      width: 1,
                      color: Colors.white12,
                    ),
                  ),
                ),
                Expanded(
                  child: Padding(
                    // 設定アイコンのタップ領域からコメントを離します。
                    padding: const EdgeInsets.only(top: 40),
                    child: comment(sidebarWidth),
                  ),
                ),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                clocks,
                const SizedBox(height: 10),
                Container(
                  key: ValueKey('$prefix-divider'),
                  height: 1,
                  color: Colors.white12,
                ),
                const SizedBox(height: 10),
                Expanded(child: comment(mainWidth)),
                SizedBox(height: buttonGap),
                controls,
              ],
            ),
    );
  }

  // コメント表示の最大行数を、実際に確保できる高さから決定します。
  // candidatesは大きい順（例: [8, 6, 4]）に試し、fontSize*1.18*行数が
  // availableHeightの94%（安全マージン）に収まる最初の値を返します。
  // どれも収まらない場合は最後の候補（最小値）を返します。
  int _resolveCommentMaxLines({
    required List<int> candidates,
    required double fontSize,
    required double availableHeight,
  }) {
    const lineHeightMultiplier = 1.18;
    final usableHeight = availableHeight * 0.94;
    for (final lines in candidates) {
      if (fontSize * lineHeightMultiplier * lines <= usableHeight) {
        return lines;
      }
    }
    return candidates.last;
  }

  // ---------------------------------------------------------------------------
  // macOS等デスクトップウィンドウ
  // コメント → 現在時刻（休憩中は右に再開予定を横並び） → 公演時間 → 操作ボタン
  // ボタン領域は先に高さを確保し、残りをExpandedで時計類に配分することで、
  // コメントの有無・長さに関わらず「今すぐ再開」が画面外へ押し出されないようにします。
  // ---------------------------------------------------------------------------

  Widget _buildDesktopLayout({required double width, required double height}) {
    final horizontalPadding = _clamp(width * 0.050, 20, 72);
    final topPadding = _clamp(height * 0.030, 16, 32);
    final bottomPadding = _clamp(height * 0.030, 20, 40);

    final contentWidth = width - (horizontalPadding * 2);

    // 十分な横幅がある場合のみ、現在時刻と再開予定を横並びにします。
    // 幅が足りないウィンドウでは縦積みへフォールバックします。
    final isWideEnoughForRow = width >= 640;
    final rowGap = _clamp(width * 0.05, 24, 80);

    final commentFontSize = _clamp(contentWidth * 0.026, 18, 30);
    const commentMaxLines = 4;

    final labelFontSize = _clamp(contentWidth * 0.018, 14, 22);
    final labelGap = _clamp(height * 0.010, 6, 14);
    final currentTimeFontSize = _clamp(contentWidth * 0.100, 48, 130);
    final showTimeFontSize = _clamp(contentWidth * 0.135, 68, 200);
    final blockGap = _clamp(height * 0.018, 10, 24);

    // 休憩中の「再開予定」表示専用のサイズ。現在時刻・公演時間の文字サイズ
    // には影響させず、再開予定のラベル・時刻のみを拡大して視認性を高めます。
    final resumeLabelFontSize = labelFontSize * 1.2;
    final resumeTimeFontSize = currentTimeFontSize * 0.68;

    final buttonHeight = _clamp(height * 0.090, 54, 82);
    final buttonWidth = _clamp(width * 0.26, 220, 340);
    final buttonFontSize = _clamp(width * 0.022, 18, 30);
    final buttonTopGap = _clamp(height * 0.024, 14, 28);

    final isOnBreak = _isOnBreakWithEndTime;

    final controlsAreVisible =
        _controlsVisible &&
        !_isTitleDialogOpen &&
        !_isSettingsOpen &&
        !_isAboutOpen &&
        !_isBreakDialogOpen;

    final currentTimeBlock = _showCurrentTime
        ? CurrentTimeDisplay(
            label: _t('現在時刻', 'CURRENT TIME'),
            showSeconds: _showCurrentSeconds,
            use24Hour: _use24Hour,
            labelFontSize: labelFontSize,
            timeFontSize: currentTimeFontSize,
            labelGap: labelGap,
          )
        : const SizedBox.shrink();

    Widget clockArea = currentTimeBlock;

    if (isOnBreak) {
      final resumeBlock = BreakResumeDisplay(
        resumeAt: _breakEndsAt!,
        use24Hour: _use24Hour,
        isEndingSoon: _isBreakEndingSoon,
        label: _t('再開予定', 'RESUMES AT'),
        labelFontSize: resumeLabelFontSize,
        timeFontSize: resumeTimeFontSize,
        labelGap: labelGap,
        maxWidth: isWideEnoughForRow
            ? (contentWidth - rowGap) / 2
            : contentWidth,
        normalColor: const Color(0xFFFFA726),
      );

      clockArea = isWideEnoughForRow
          ? Row(
              key: const ValueKey('desktop-clock-row'),
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: currentTimeBlock,
                  ),
                ),
                SizedBox(width: rowGap),
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: resumeBlock,
                  ),
                ),
              ],
            )
          : Column(
              key: const ValueKey('desktop-clock-column'),
              mainAxisSize: MainAxisSize.min,
              children: [
                currentTimeBlock,
                SizedBox(height: blockGap),
                resumeBlock,
              ],
            );
    }

    final children = <Widget>[
      Expanded(
        key: const ValueKey('desktop-comment'),
        flex: 3,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.topCenter,
          child: SizedBox(
            width: contentWidth,
            child: _buildShowTitle(
              fontSize: commentFontSize,
              availableWidth: contentWidth,
              maxLines: commentMaxLines,
            ),
          ),
        ),
      ),

      SizedBox(
        key: const ValueKey('desktop-gap-after-comment'),
        height: blockGap,
      ),

      Expanded(
        key: const ValueKey('desktop-clock-area'),
        flex: 4,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: SizedBox(width: contentWidth, child: clockArea),
        ),
      ),

      SizedBox(
        key: const ValueKey('desktop-gap-after-clock'),
        height: blockGap,
      ),

      Expanded(
        key: const ValueKey('desktop-show-time'),
        flex: 5,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: SizedBox(
            width: contentWidth,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  _t('公演時間', 'SHOW TIME'),
                  style: TextStyle(
                    color: Colors.white70,
                    fontSize: labelFontSize,
                  ),
                ),
                SizedBox(height: labelGap),
                ShowElapsedDisplay(
                  elapsed: _timerController.elapsed,
                  color: _showTimeColor,
                  fontSize: showTimeFontSize,
                ),
              ],
            ),
          ),
        ),
      ),

      SizedBox(
        key: const ValueKey('desktop-gap-before-button'),
        height: buttonTopGap,
      ),

      SizedBox(
        key: const ValueKey('desktop-button'),
        width: buttonWidth,
        height: buttonHeight,
        child: AnimatedSwitcher(
          duration: Duration.zero,
          child: MainControls(
            status: _timerController.status,
            controlsVisible: controlsAreVisible,
            width: buttonWidth,
            height: buttonHeight,
            fontSize: buttonFontSize,
            onStart: _startShowTime,
            onPause: _pauseShowTime,
            onResume: _resumeShowTime,
            breakFeatureEnabled: _breakFeatureEnabled,
            onStartBreak: () {
              unawaited(_startBreakFlow());
            },
            onResumeFromBreakNow: _resumeFromBreakNow,
            startLabel: _t('スタート', 'START'),
            pauseLabel: _t('一時停止', 'PAUSE'),
            resumeLabel: _t('再開', 'RESUME'),
            breakLabel: _t('休憩', 'Start Break'),
            resumeFromBreakLabel: _t('今すぐ再開', 'Resume Now'),
            resetButton: HoldResetButton(
              width: (buttonWidth - 12) / 2,
              height: buttonHeight,
              fontSize: buttonFontSize,
              onReset: _resetShowTime,
              resetLabel: _t('リセット', 'RESET'),
              holdLabel: _t('ホールド', 'HOLD'),
            ),
          ),
        ),
      ),
    ];

    return Padding(
      padding: EdgeInsets.fromLTRB(
        horizontalPadding,
        topPadding,
        horizontalPadding,
        bottomPadding,
      ),
      child: Column(children: children),
    );
  }

  // ---------------------------------------------------------------------------
  // メイン画面
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    // 右上の歯車アイコンをiPhone横画面だけ右へ寄せるための判定です。
    // _buildPhoneLayout内のisPhone/isPhoneLandscape判定と同じ基準
    // （shortestSide<600・width>height）をMediaQueryから直接求めます。
    final screenSize = MediaQuery.sizeOf(context);
    final isPhoneLandscapeForControls =
        !isDesktopPlatform &&
        screenSize.shortestSide < 600 &&
        screenSize.width > screenSize.height;

    // 歯車をアイコン1個分（約23pt）右へ寄せますが、画面端やノッチ側の
    // セーフエリアを侵食してタップ領域が欠けないよう、実際のセーフエリア
    // 余白から安全に動かせる量だけに制限します。
    final systemSafePadding = MediaQuery.paddingOf(context);
    const gearBasePadding = 10.0;
    const gearShiftLandscape = 23.0;
    const gearMinEdgeMargin = 6.0;
    final maxGearShift =
        (systemSafePadding.right + gearBasePadding - gearMinEdgeMargin).clamp(
          0.0,
          gearShiftLandscape,
        );
    final gearRightShift = isPhoneLandscapeForControls ? maxGearShift : 0.0;

    final scaffold = Scaffold(
      backgroundColor: Colors.black,
      // 編集ダイアログ自身がキーボードを避ける。背景の時計は縮めない。
      resizeToAvoidBottomInset: false,
      body: MouseRegion(
        cursor: SystemMouseCursors.basic,
        onHover: _handlePointerHover,
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTap: () {
            if (_isTitleDialogOpen ||
                _isSettingsOpen ||
                _isAboutOpen ||
                _isBreakDialogOpen) {
              return;
            }

            _showControlsTemporarily();
            _shortcutFocusNode.requestFocus();
          },
          child: Stack(
            children: [
              SafeArea(
                maintainBottomViewPadding: true,
                minimum: const EdgeInsets.all(8),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final width = constraints.maxWidth;
                    final height = constraints.maxHeight;

                    final keyboardHeight = MediaQuery.viewInsetsOf(
                      context,
                    ).bottom;
                    final isKeyboardVisible = keyboardHeight > 0;

                    final shortestSide = width < height ? width : height;

                    // iPhone縦画面と同程度の折り返し幅
                    final portraitEquivalentPadding = _clamp(
                      shortestSide * 0.035,
                      12,
                      80,
                    );

                    final portraitEquivalentTitleWidth =
                        shortestSide - (portraitEquivalentPadding * 2);

                    final isPhone = shortestSide < 600;

                    final isPhonePortrait =
                        isPhone && height > width && height >= 600;

                    final isPhoneLandscape = isPhone && width > height;

                    final isNarrow = width < 600;
                    final isCompactHeight = height < 600;
                    final isLargeDesktop = width >= 1100 && height >= 700;
                    final isVeryLargeDesktop = width >= 1400 && height >= 850;

                    // iPad等のタブレット端末（macOS/Windows/Linuxのデスクトップ
                    // ウィンドウは対象外）。shortestSide >= 600を目安に判定します。
                    final isTabletFormFactor =
                        !kIsWeb && !isDesktopPlatform && !isPhone;
                    final isTabletPortrait =
                        isTabletFormFactor && height >= width;
                    final isTabletLandscape =
                        isTabletFormFactor && width > height;

                    if (isTabletLandscape) {
                      return _buildTabletLandscapeLayout(
                        layoutContext: context,
                        width: width,
                        height: height,
                      );
                    }

                    if (isTabletPortrait) {
                      return _buildTabletPortraitLayout(
                        width: width,
                        height: height,
                      );
                    }

                    // macOS等のデスクトップウィンドウは専用レイアウトを使い、
                    // タイトル・コメントの長さに関わらず「今すぐ再開」ボタンが
                    // 画面外へ押し出されないようにします。
                    if (isDesktopPlatform) {
                      return _buildDesktopLayout(width: width, height: height);
                    }

                    if (isPhone) {
                      return _buildPhoneLayout(width: width, height: height);
                    }

                    final horizontalPadding = _clamp(
                      width *
                          (isPhoneLandscape
                              ? 0.025
                              : isPhonePortrait
                              ? 0.035
                              : isNarrow
                              ? 0.045
                              : 0.060),
                      12,
                      80,
                    );

                    final verticalPadding = isPhoneLandscape
                        ? 4.0
                        : isPhonePortrait
                        ? 6.0
                        : isCompactHeight
                        ? 6.0
                        : 12.0;

                    final titleWidth = width - (horizontalPadding * 2);

                    final landscapeCenterGap = _clamp(width * 0.025, 14, 28);

                    final landscapeLeftWidth =
                        (titleWidth - landscapeCenterGap) * (4 / 9);

                    final landscapeRightWidth =
                        (titleWidth - landscapeCenterGap) * (5 / 9);

                    final titleFontSize = isPhoneLandscape
                        ? _clamp(shortestSide * 0.050, 16, 20)
                        : isPhonePortrait
                        ? _clamp(width * 0.050, 17, 21)
                        : isCompactHeight
                        ? _clamp(shortestSide * 0.045, 15, 22)
                        : isNarrow
                        ? _clamp(width * 0.052, 17, 25)
                        : _clamp(width * 0.032, 32, 42);

                    final labelFontSize = isPhoneLandscape
                        ? _clamp(shortestSide * 0.034, 11, 15)
                        : isCompactHeight
                        ? _clamp(shortestSide * 0.034, 11, 16)
                        : isNarrow
                        ? _clamp(width * 0.036, 12, 18)
                        : _clamp(width * 0.020, 14, 28);

                    final currentTimeFontSize = isPhoneLandscape
                        ? _clamp(shortestSide * 0.155, 52, 66)
                        : isPhonePortrait
                        ? _clamp(width * 0.155, 52, 66)
                        : isCompactHeight
                        ? _clamp(shortestSide * 0.145, 38, 60)
                        : isNarrow
                        ? _clamp(width * 0.14, 46, 72)
                        : _clamp(width * 0.112, 64, 136);

                    double showTimeScale = 1;

                    if (isLargeDesktop) {
                      showTimeScale *= 1.10;
                    }

                    if (isVeryLargeDesktop) {
                      showTimeScale *= 1.08;
                    }

                    final baseShowTimeFontSize = isPhoneLandscape
                        ? _clamp(shortestSide * 0.205, 72, 92)
                        : isPhonePortrait
                        ? _clamp(width * 0.205, 72, 92)
                        : isCompactHeight
                        ? _clamp(shortestSide * 0.16, 38, 66)
                        : isNarrow
                        ? _clamp(width * 0.16, 48, 82)
                        : _clamp(width * 0.135, 68, 165);

                    final showTimeFontSize = _clamp(
                      baseShowTimeFontSize * showTimeScale * 1.20,
                      38,
                      isPhoneLandscape
                          ? 110
                          : isVeryLargeDesktop
                          ? 245
                          : 215,
                    );

                    final titleGap = _clamp(
                      height *
                          (isPhoneLandscape
                              ? 0.025
                              : isPhonePortrait
                              ? 0.018
                              : isCompactHeight
                              ? 0.014
                              : 0.028),
                      6,
                      26,
                    );

                    final sectionGap = _clamp(
                      height *
                          (isPhoneLandscape
                              ? 0.050
                              : isPhonePortrait
                              ? 0.024
                              : isCompactHeight
                              ? 0.020
                              : 0.032),
                      8,
                      30,
                    );

                    final labelGap = _clamp(
                      height *
                          (isPhoneLandscape
                              ? 0.018
                              : isPhonePortrait
                              ? 0.009
                              : 0.012),
                      5,
                      14,
                    );

                    final buttonTopGap = _clamp(
                      height *
                          (isPhoneLandscape
                              ? 0.055
                              : isPhonePortrait
                              ? 0.020
                              : isCompactHeight
                              ? 0.016
                              : 0.026),
                      8,
                      26,
                    );

                    // 休憩中の「再開予定」表示の上下余白。
                    // 公演時間表示を不必要に下へ押しすぎないよう控えめに設定します。
                    final breakResumeGap = _clamp(
                      height *
                          (isPhoneLandscape
                              ? 0.020
                              : isPhonePortrait
                              ? 0.014
                              : isCompactHeight
                              ? 0.012
                              : 0.020),
                      6,
                      18,
                    );

                    final buttonWidth = isPhoneLandscape
                        ? _clamp(landscapeLeftWidth * 0.78, 180, 280)
                        : isPhonePortrait
                        ? _clamp(width * 0.72, 250, 330)
                        : isCompactHeight
                        ? _clamp(width * 0.30, 140, 220)
                        : isNarrow
                        ? _clamp(width * 0.55, 170, 240)
                        : _clamp(width * 0.30, 210, 360);

                    final buttonHeight = isPhoneLandscape
                        ? _clamp(height * 0.15, 48, 62)
                        : isPhonePortrait
                        ? _clamp(height * 0.072, 58, 70)
                        : isCompactHeight
                        ? _clamp(height * 0.13, 44, 54)
                        : _clamp(height * 0.085, 50, 82);

                    final buttonFontSize = isPhoneLandscape
                        ? _clamp(shortestSide * 0.048, 17, 22)
                        : isPhonePortrait
                        ? _clamp(width * 0.055, 20, 24)
                        : isCompactHeight
                        ? _clamp(shortestSide * 0.048, 16, 21)
                        : isNarrow
                        ? _clamp(width * 0.048, 18, 25)
                        : _clamp(width * 0.026, 21, 34);

                    final phonePortraitTopOffset = isPhonePortrait
                        ? _clamp(height * 0.078, 36, 48)
                        : 0.0;

                    final phonePortraitButtonGap = isPhonePortrait
                        ? _clamp(height * 0.120, 58, 90)
                        : buttonTopGap;

                    final contentMinHeight = isKeyboardVisible
                        ? 0.0
                        : height - (verticalPadding * 2);

                    final controlsAreVisible =
                        _controlsVisible &&
                        !_isTitleDialogOpen &&
                        !_isSettingsOpen &&
                        !_isAboutOpen &&
                        !_isBreakDialogOpen;

                    // -----------------------------------------------------------
                    // iPhone横画面・左側
                    // コメント＋操作ボタン
                    // -----------------------------------------------------------
                    //
                    // このパネルは実際にはRowのCrossAxisAlignment.center
                    // （デフォルト）によって全体がまとめて縦方向中央寄せ
                    // されています（内側のColumnはSingleChildScrollView
                    // による無限高さの中で完全に中身の高さへ縮むため、
                    // Column自身のmainAxisAlignment.centerは実効しません）。
                    // 未入力時の鉛筆アイコンだけを右上の歯車アイコンに
                    // 近い高さへ寄せるため、コメントと操作ボタンをStackで
                    // 個別に配置し、操作ボタンの位置は中央寄せ時と同じ式
                    // （centeringTop + コメント予約高 + 間隔）で計算する
                    // ことで、これまでどおり動かさないようにしています。

                    final landscapeTitleAvailableWidth =
                        landscapeLeftWidth - 8 < portraitEquivalentTitleWidth
                        ? landscapeLeftWidth - 8
                        : portraitEquivalentTitleWidth;

                    final landscapeTitleReservedHeight =
                        ShowTitle.reservedHeightFor(
                          fontSize: titleFontSize,
                          maxLines: 8,
                        );

                    final landscapePanelHeight = contentMinHeight < 0
                        ? 0.0
                        : contentMinHeight;

                    final landscapeGroupHeight =
                        landscapeTitleReservedHeight +
                        buttonTopGap +
                        buttonHeight;

                    // Rowが中央寄せしていた場合と同じ余白（センタリングで
                    // 生じる上側の余白）。
                    final landscapeCenteringTop =
                        ((landscapePanelHeight - landscapeGroupHeight) / 2)
                            .clamp(0.0, double.infinity);

                    // 入力済みコメントは上端に近すぎないよう、基本余白に
                    // コメントの行高1行分を追加します。縦の余白が少ない端末では、
                    // コントロール群と重ならない位置まで自動的に寄せます。
                    final landscapeTitleTopInset = 16.0 + titleFontSize * 1.18;
                    final landscapeTitleTop =
                        landscapeCenteringTop < landscapeTitleTopInset
                        ? landscapeCenteringTop
                        : landscapeTitleTopInset;

                    final landscapeControlsPanel = SizedBox(
                      height: landscapePanelHeight,
                      child: Stack(
                        children: [
                          Positioned(
                            top: landscapeTitleTop,
                            left: 0,
                            right: 0,
                            child: Center(
                              child: _buildShowTitle(
                                fontSize: titleFontSize,
                                availableWidth: landscapeTitleAvailableWidth,
                                maxLines: 8,
                                showEmptyIcon: false,
                              ),
                            ),
                          ),

                          Positioned(
                            top:
                                landscapeCenteringTop +
                                landscapeTitleReservedHeight +
                                buttonTopGap,
                            left: 0,
                            right: 0,
                            child: Center(
                              child: SizedBox(
                                width: buttonWidth,
                                height: buttonHeight,
                                child: AnimatedSwitcher(
                                  duration: Duration.zero,
                                  child: MainControls(
                                    status: _timerController.status,
                                    controlsVisible: controlsAreVisible,
                                    width: buttonWidth,
                                    height: buttonHeight,
                                    fontSize: buttonFontSize,
                                    onStart: _startShowTime,
                                    onPause: _pauseShowTime,
                                    onResume: _resumeShowTime,
                                    breakFeatureEnabled: _breakFeatureEnabled,
                                    onStartBreak: () {
                                      unawaited(_startBreakFlow());
                                    },
                                    onResumeFromBreakNow: _resumeFromBreakNow,
                                    startLabel: _t('スタート', 'START'),
                                    pauseLabel: _t('一時停止', 'PAUSE'),
                                    resumeLabel: _t('再開', 'RESUME'),
                                    breakLabel: _t('休憩', 'Start Break'),
                                    resumeFromBreakLabel: _t(
                                      '今すぐ再開',
                                      'Resume Now',
                                    ),
                                    resetButton: HoldResetButton(
                                      width: (buttonWidth - 12) / 2,
                                      height: buttonHeight,
                                      fontSize: buttonFontSize,
                                      onReset: _resetShowTime,
                                      resetLabel: _t('リセット', 'RESET'),
                                      holdLabel: _t('ホールド', 'HOLD'),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    );

                    // -----------------------------------------------------------
                    // iPhone横画面・右側
                    // 現在時刻＋公演時間
                    // -----------------------------------------------------------

                    final landscapeTimePanel = Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        if (_showCurrentTime) ...[
                          CurrentTimeDisplay(
                            label: _t('現在時刻', 'CURRENT TIME'),
                            showSeconds: _showCurrentSeconds,
                            use24Hour: _use24Hour,
                            labelFontSize: labelFontSize,
                            timeFontSize: currentTimeFontSize,
                            labelGap: labelGap,
                          ),

                          SizedBox(height: sectionGap),
                        ],

                        Transform.translate(
                          key: const ValueKey(
                            'phone-landscape-resume-position',
                          ),
                          // 再開予定だけを少し上へ寄せます。レイアウト上の
                          // 占有高は変えないため、公演時間や操作ボタンの位置
                          // には影響しません。
                          offset: Offset(0, -_clamp(height * 0.025, 8, 12)),
                          child: _buildBreakResumeArea(
                            currentTimeFontSize: currentTimeFontSize,
                            labelFontSize: labelFontSize,
                            labelGap: labelGap,
                            outerGap: breakResumeGap,
                            maxWidth: landscapeRightWidth,
                          ),
                        ),

                        Text(
                          _t('公演時間', 'SHOW TIME'),
                          style: TextStyle(
                            color: Colors.white70,
                            fontSize: labelFontSize,
                          ),
                        ),

                        SizedBox(height: labelGap),

                        FittedBox(
                          fit: BoxFit.scaleDown,
                          child: SizedBox(
                            width: landscapeRightWidth,
                            child: Center(
                              child: ShowElapsedDisplay(
                                elapsed: _timerController.elapsed,
                                color: _showTimeColor,
                                fontSize: showTimeFontSize,
                              ),
                            ),
                          ),
                        ),
                      ],
                    );

                    final phoneLandscapeContent = AnimatedPadding(
                      duration: const Duration(milliseconds: 220),
                      curve: Curves.easeOutCubic,
                      padding: EdgeInsets.only(
                        left: horizontalPadding,
                        right: horizontalPadding,
                        top: verticalPadding,
                        bottom: verticalPadding,
                      ),
                      child: SingleChildScrollView(
                        keyboardDismissBehavior:
                            ScrollViewKeyboardDismissBehavior.onDrag,
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            minHeight: contentMinHeight < 0
                                ? 0
                                : contentMinHeight,
                          ),

                          // -----------------------------------------------------
                          // iPhone横画面だけRow
                          // それ以外は従来のColumn
                          // -----------------------------------------------------
                          child: isPhoneLandscape
                              ? Row(
                                  children: [
                                    Expanded(
                                      flex: 4,
                                      child: landscapeControlsPanel,
                                    ),

                                    SizedBox(width: landscapeCenterGap),

                                    Expanded(
                                      flex: 5,
                                      child: landscapeTimePanel,
                                    ),
                                  ],
                                )
                              : Column(
                                  mainAxisAlignment: isKeyboardVisible
                                      ? MainAxisAlignment.start
                                      : MainAxisAlignment.center,

                                  children: [
                                    if (isPhonePortrait && !isKeyboardVisible)
                                      SizedBox(height: phonePortraitTopOffset),

                                    Transform.translate(
                                      offset: Offset(
                                        0,

                                        isPhonePortrait && !isKeyboardVisible
                                            ? -phonePortraitTopOffset
                                            : 0,
                                      ),

                                      child: Column(
                                        children: [
                                          _buildShowTitle(
                                            fontSize: titleFontSize,

                                            availableWidth: titleWidth,

                                            maxLines:
                                                isPhonePortrait ||
                                                    isPhoneLandscape
                                                ? 8
                                                : 2,
                                          ),

                                          SizedBox(height: titleGap),

                                          AnimatedSize(
                                            duration: const Duration(
                                              milliseconds: 220,
                                            ),

                                            curve: Curves.easeOutCubic,

                                            child: _showCurrentTime
                                                ? Column(
                                                    children: [
                                                      CurrentTimeDisplay(
                                                        label: _t(
                                                          '現在時刻',
                                                          'CURRENT TIME',
                                                        ),

                                                        showSeconds:
                                                            _showCurrentSeconds,

                                                        use24Hour: _use24Hour,

                                                        labelFontSize:
                                                            labelFontSize,

                                                        timeFontSize:
                                                            currentTimeFontSize,

                                                        labelGap: labelGap,
                                                      ),

                                                      SizedBox(
                                                        height: sectionGap,
                                                      ),
                                                    ],
                                                  )
                                                : const SizedBox.shrink(),
                                          ),

                                          _buildBreakResumeArea(
                                            currentTimeFontSize:
                                                currentTimeFontSize,
                                            labelFontSize: labelFontSize,
                                            labelGap: labelGap,
                                            outerGap: breakResumeGap,
                                          ),

                                          Text(
                                            _t('公演時間', 'SHOW TIME'),

                                            style: TextStyle(
                                              color: Colors.white70,

                                              fontSize: labelFontSize,
                                            ),
                                          ),

                                          SizedBox(height: labelGap),

                                          ShowElapsedDisplay(
                                            elapsed: _timerController.elapsed,

                                            color: _showTimeColor,

                                            fontSize: showTimeFontSize,
                                          ),
                                        ],
                                      ),
                                    ),

                                    SizedBox(
                                      height: isPhonePortrait
                                          ? phonePortraitButtonGap
                                          : buttonTopGap,
                                    ),

                                    SizedBox(
                                      width: buttonWidth,

                                      height: buttonHeight,

                                      child: AnimatedSwitcher(
                                        duration: Duration.zero,

                                        child: MainControls(
                                          status: _timerController.status,

                                          controlsVisible: controlsAreVisible,

                                          width: buttonWidth,

                                          height: buttonHeight,

                                          fontSize: buttonFontSize,

                                          onStart: _startShowTime,

                                          onPause: _pauseShowTime,

                                          onResume: _resumeShowTime,

                                          breakFeatureEnabled:
                                              _breakFeatureEnabled,

                                          onStartBreak: () {
                                            unawaited(_startBreakFlow());
                                          },

                                          onResumeFromBreakNow:
                                              _resumeFromBreakNow,

                                          startLabel: _t('スタート', 'START'),

                                          pauseLabel: _t('一時停止', 'PAUSE'),

                                          resumeLabel: _t('再開', 'RESUME'),

                                          breakLabel: _t('休憩', 'Start Break'),

                                          resumeFromBreakLabel: _t(
                                            '今すぐ再開',
                                            'Resume Now',
                                          ),

                                          resetButton: HoldResetButton(
                                            width: (buttonWidth - 12) / 2,

                                            height: buttonHeight,

                                            fontSize: buttonFontSize,

                                            onReset: _resetShowTime,

                                            resetLabel: _t('リセット', 'RESET'),

                                            holdLabel: _t('ホールド', 'HOLD'),
                                          ),
                                        ),
                                      ),
                                    ),

                                    const SizedBox(height: 8),
                                  ],
                                ),
                        ),
                      ),
                    );

                    if (!isPhoneLandscape || _showTitle.trim().isNotEmpty) {
                      return phoneLandscapeContent;
                    }

                    // iPad横画面と同じく、未入力時の鉛筆はコメント領域
                    // から独立させ、右上の歯車と左右対称の位置に置きます。
                    return Stack(
                      fit: StackFit.expand,
                      children: [
                        phoneLandscapeContent,
                        Positioned(
                          // 外側のSafeAreaのminimum(8)を含めて、歯車の
                          // 余白(10)と揃えます。
                          left:
                              10 -
                              (8 - MediaQuery.paddingOf(context).left).clamp(
                                0,
                                8,
                              ),
                          top:
                              10 -
                              (8 - MediaQuery.paddingOf(context).top).clamp(
                                0,
                                8,
                              ),
                          child: _buildCornerCommentIcon(),
                        ),
                      ],
                    );
                  },
                ),
              ),

              Positioned(
                top: systemSafePadding.top + gearBasePadding,
                right:
                    systemSafePadding.right + gearBasePadding - gearRightShift,
                child: _buildTopRightControls(),
              ),
            ],
          ),
        ),
      ),
    );

    final shortcutLayer = CallbackShortcuts(
      bindings: _isTitleDialogOpen || _isBreakDialogOpen
          ? const <ShortcutActivator, VoidCallback>{}
          : <ShortcutActivator, VoidCallback>{
              const SingleActivator(LogicalKeyboardKey.space):
                  _handlePrimaryShortcut,
              const SingleActivator(LogicalKeyboardKey.comma, meta: true):
                  _openSettings,
            },
      child: Focus(
        focusNode: _shortcutFocusNode,
        autofocus: true,
        child: scaffold,
      ),
    );

    return shortcutLayer;
  }
}

class _ShowCommentEditDialog extends StatefulWidget {
  const _ShowCommentEditDialog({
    required this.initialText,
    required this.language,
  });

  final String initialText;
  final AppLanguage language;

  @override
  State<_ShowCommentEditDialog> createState() => _ShowCommentEditDialogState();
}

class _ShowCommentEditDialogState extends State<_ShowCommentEditDialog> {
  late final TextEditingController _controller;
  late final FocusNode _focusNode;

  String _t(String japanese, String english) {
    return widget.language == AppLanguage.japanese ? japanese : english;
  }

  @override
  void initState() {
    super.initState();

    _controller = TextEditingController(text: widget.initialText);
    _controller.addListener(_updateKeyboardTypeForNumbers);
    _focusNode = FocusNode();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }

      _focusNode.requestFocus();

      _controller.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _controller.text.length,
      );
    });
  }

  @override
  void dispose() {
    _controller.removeListener(_updateKeyboardTypeForNumbers);
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------------------
  // iPhone/iPad：数字を入力して改行したときに数字キーボードを保つ
  // ---------------------------------------------------------------------------
  //
  // iOSのキーボードは、改行やスペースを押すと数字の画面から文字の画面へ
  // 自動で戻る仕様です。アプリから「今どの画面か」は分からないため、
  // カーソル直前の確定済み文字が数字なら「数字優先」のキーボード
  // （numbersAndPunctuation）に切り替え、数字以外を確定したら通常に戻します。
  // 変換中（未確定）の間は切り替えません（入力中の文字が消えないように）。

  static const TextInputType _numberKeyboardType =
      TextInputType.numberWithOptions(signed: true);

  TextInputType _keyboardType = TextInputType.multiline;

  bool get _supportsNumberKeyboardKeep =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  static bool _isDigit(String char) {
    final code = char.codeUnitAt(0);
    return (code >= 0x30 && code <= 0x39) || // 0-9
        (code >= 0xFF10 && code <= 0xFF19); // ０-９（全角）
  }

  void _updateKeyboardTypeForNumbers() {
    if (!_supportsNumberKeyboardKeep) {
      return;
    }

    final value = _controller.value;
    if (value.composing.isValid && !value.composing.isCollapsed) {
      return;
    }
    if (!value.selection.isValid || !value.selection.isCollapsed) {
      return;
    }

    final text = value.text;
    var index = value.selection.baseOffset - 1;
    // 改行直後は、改行の前の文字で判断します。
    if (index >= 0 && index < text.length && text[index] == '\n') {
      index -= 1;
    }
    if (index < 0 || index >= text.length || text[index] == '\n') {
      return;
    }

    final next = _isDigit(text[index])
        ? _numberKeyboardType
        : TextInputType.multiline;
    if (next != _keyboardType) {
      setState(() => _keyboardType = next);
      // iOSでは入力中にキーボードの種類を変えても反映されないため、
      // 次のフレームで入力接続を張り直してキーボードを作り直します。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _restartKeyboard();
      });
    }
  }

  void _restartKeyboard() {
    if (!mounted || !_focusNode.hasFocus) {
      return;
    }
    final editableText = _focusNode.context
        ?.findAncestorStateOfType<EditableTextState>();
    // TextInputAction.done を送ると、Flutterは入力接続を張り直して
    // キーボードを作り直します（onEditingComplete を空にしているので
    // フォーカスは外れず、文字や確定処理にも影響しません）。
    editableText?.performAction(TextInputAction.done);
  }

  void _save() {
    Navigator.of(context).pop(_controller.text.trimRight());
  }

  void _cancel() {
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final mediaQuery = MediaQuery.of(context);
    final screenSize = mediaQuery.size;
    final keyboardHeight = mediaQuery.viewInsets.bottom;

    final isTablet = screenSize.shortestSide >= 600;
    final isPhone = !isTablet;

    final isPhonePortrait = isPhone && screenSize.height > screenSize.width;

    final isPhoneLandscape = isPhone && screenSize.width > screenSize.height;

    // 改行は全デバイスで16行まで。文字数上限は従来どおりです。
    final supportsExtendedComment = isPhone || (!kIsWeb && !isDesktopPlatform);
    const maxCommentLines = 16;

    // 横画面では初期表示を2行に抑えます。
    final minCommentLines = isPhoneLandscape
        ? 2
        : isPhonePortrait
        ? 4
        : 2;

    final maxCommentLength = supportsExtendedComment ? 140 : 80;

    // ---------------------------------------------------------------------------
    // 編集欄を実際の表示コメントに近づける
    // ---------------------------------------------------------------------------

    // 本画面のコメント表示に近い文字サイズ
    final previewFontSize = isPhoneLandscape
        ? (screenSize.shortestSide * 0.050).clamp(16.0, 20.0)
        : isPhonePortrait
        ? (screenSize.width * 0.050).clamp(17.0, 21.0)
        : isTablet
        ? (screenSize.width * 0.032).clamp(22.0, 32.0)
        : 20.0;

    // 画面からキーボード領域を引いた使用可能高さ。
    final availableHeight =
        screenSize.height - keyboardHeight - (isPhoneLandscape ? 8 : 32);

    // 明示的な改行が最大行数を超えないようにします。
    final lineLimitFormatter = TextInputFormatter.withFunction((
      oldValue,
      newValue,
    ) {
      final lineCount = '\n'.allMatches(newValue.text).length + 1;

      if (lineCount > maxCommentLines) {
        return oldValue;
      }

      return newValue;
    });

    return Dialog(
      backgroundColor: const Color(0xFF171717),

      // 横画面では余白を小さくします。
      insetPadding: EdgeInsets.symmetric(
        horizontal: isTablet
            ? 80
            : isPhoneLandscape
            ? 12
            : 24,
        vertical: isPhoneLandscape ? 4 : 24,
      ),

      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(isPhoneLandscape ? 18 : 22),
        side: const BorderSide(color: Colors.white12),
      ),

      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: isPhoneLandscape ? 900 : 680,
          maxHeight: availableHeight > 0 ? availableHeight : screenSize.height,
        ),

        child: Padding(
          padding: EdgeInsets.fromLTRB(
            isTablet
                ? 32
                : isPhoneLandscape
                ? 20
                : 22,
            isTablet
                ? 30
                : isPhoneLandscape
                ? 12
                : 22,
            isTablet
                ? 32
                : isPhoneLandscape
                ? 20
                : 22,
            isTablet
                ? 24
                : isPhoneLandscape
                ? 12
                : 18,
          ),

          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // タイトル
              Text(
                _t('表示コメントを編集', 'Edit Display Comment'),
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: isTablet
                      ? 24
                      : isPhoneLandscape
                      ? 18
                      : 20,
                  fontWeight: FontWeight.w700,
                ),
              ),

              SizedBox(
                height: isPhoneLandscape
                    ? 8
                    : isTablet
                    ? 12
                    : 10,
              ),

              // 横画面では説明文を非表示
              if (!isPhoneLandscape) ...[
                Text(
                  _t(
                    '公演名、会場名、演目、連絡事項など、'
                        '表示したい内容を自由に入力できます。',
                    'Enter any message you want to display, '
                        'such as a show name, venue, program, or note.',
                  ),
                  textAlign: TextAlign.left,
                  style: TextStyle(
                    color: Colors.white54,
                    fontSize: isTablet ? 15 : 13,
                    height: 1.5,
                  ),
                ),
                SizedBox(height: isTablet ? 18 : 14),
              ],

              // 入力欄部分だけスクロール可能
              // 入力欄部分だけスクロール可能
              Flexible(
                child: SingleChildScrollView(
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  child: TextField(
                    controller: _controller,
                    focusNode: _focusNode,
                    autofocus: true,

                    minLines: minCommentLines,
                    maxLines: maxCommentLines,
                    maxLength: maxCommentLength,

                    inputFormatters: [
                      lineLimitFormatter,
                      LengthLimitingTextInputFormatter(maxCommentLength),
                    ],

                    keyboardType: _keyboardType,
                    textInputAction: TextInputAction.newline,

                    // _restartKeyboard() で送る done 操作でフォーカスが
                    // 外れないよう、どちらも何もしない処理にしています。
                    onEditingComplete: () {},
                    onSubmitted: (_) {},

                    // 編集画面では常に左寄せ
                    textAlign: TextAlign.left,

                    // 実際の表示コメントに近い文字サイズ
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: previewFontSize,
                      fontWeight: FontWeight.w600,
                      height: 1.3,
                    ),

                    decoration: InputDecoration(
                      hintText: _t(
                        '例：公演名・会場名\n連絡事項やメモ',
                        'Example: Show or Venue\nMessage or Note',
                      ),

                      hintStyle: TextStyle(
                        color: Colors.white30,
                        fontSize: previewFontSize,
                        fontWeight: FontWeight.w400,
                        height: 1.3,
                      ),

                      counterStyle: const TextStyle(color: Colors.white38),

                      filled: true,
                      fillColor: const Color(0xFF222222),

                      contentPadding: EdgeInsets.symmetric(
                        horizontal: isPhone ? 12 : 16,
                        vertical: isPhone ? 14 : 18,
                      ),

                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: const BorderSide(color: Colors.white24),
                      ),

                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: const BorderSide(
                          color: Color(0xFF69F0AE),
                          width: 1.5,
                        ),
                      ),
                    ),
                  ),
                ),
              ),

              SizedBox(
                height: isPhoneLandscape
                    ? 8
                    : isTablet
                    ? 24
                    : 18,
              ),

              // このRowはスクロール領域の外なので、
              // キャンセル・保存ボタンが常に表示されます。
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _cancel,
                      style: OutlinedButton.styleFrom(
                        minimumSize: Size(
                          0,
                          isTablet
                              ? 58
                              : isPhoneLandscape
                              ? 42
                              : 50,
                        ),
                        foregroundColor: Colors.white70,
                        side: const BorderSide(color: Colors.white24),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      child: Text(_t('キャンセル', 'Cancel')),
                    ),
                  ),

                  SizedBox(width: isPhoneLandscape ? 10 : 14),

                  Expanded(
                    child: FilledButton(
                      onPressed: _save,
                      style: FilledButton.styleFrom(
                        minimumSize: Size(
                          0,
                          isTablet
                              ? 58
                              : isPhoneLandscape
                              ? 42
                              : 50,
                        ),
                        backgroundColor: const Color(0xFF69F0AE),
                        foregroundColor: Colors.black,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      child: Text(
                        _t('保存', 'Save'),
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BreakConfirmDialog extends StatelessWidget {
  const _BreakConfirmDialog({
    required this.language,
    required this.breakDuration,
    required this.resumeAt,
    required this.formatTime,
  });

  final AppLanguage language;
  final Duration breakDuration;
  final DateTime resumeAt;
  final String Function(DateTime time) formatTime;

  String _t(String japanese, String english) {
    return language == AppLanguage.japanese ? japanese : english;
  }

  String get _durationLabel {
    final hours = breakDuration.inHours;
    final minutes = breakDuration.inMinutes.remainder(60);

    if (language == AppLanguage.japanese) {
      final buffer = StringBuffer();
      if (hours > 0) {
        buffer.write('$hours時間');
      }
      if (minutes > 0 || hours == 0) {
        buffer.write('$minutes分');
      }
      return buffer.toString();
    }

    final parts = <String>[
      if (hours > 0) '${hours}h',
      if (minutes > 0 || hours == 0) '${minutes}m',
    ];
    return parts.join(' ');
  }

  @override
  Widget build(BuildContext context) {
    final resumeLabel = formatTime(resumeAt);

    return Dialog(
      backgroundColor: const Color(0xFF171717),
      insetPadding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: const BorderSide(color: Colors.white12),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 22, 22, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                _t('休憩', 'Start Break'),
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                ),
              ),

              const SizedBox(height: 14),

              Text(
                _t(
                  '$_durationLabel休憩します。再開は$resumeLabelです。',
                  'Break for $_durationLabel. Resumes at $resumeLabel.',
                ),
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white70,
                  fontSize: 15,
                  height: 1.4,
                ),
              ),

              const SizedBox(height: 22),

              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.of(context).pop(false),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 50),
                        foregroundColor: Colors.white70,
                        side: const BorderSide(color: Colors.white24),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      child: Text(_t('キャンセル', 'Cancel')),
                    ),
                  ),

                  const SizedBox(width: 14),

                  Expanded(
                    child: FilledButton(
                      onPressed: () => Navigator.of(context).pop(true),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 50),
                        backgroundColor: const Color(0xFFFF9100),
                        foregroundColor: Colors.black,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      child: Text(
                        _t('休憩', 'Start Break'),
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
