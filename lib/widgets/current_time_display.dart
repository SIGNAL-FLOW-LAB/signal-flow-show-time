import 'dart:async';
import 'package:flutter/material.dart';

class CurrentTimeDisplay extends StatefulWidget {
  const CurrentTimeDisplay({
    super.key,
    required this.label,
    required this.showSeconds,
    required this.use24Hour,
    required this.labelFontSize,
    required this.timeFontSize,
    required this.labelGap,
    this.crossAxisAlignment = CrossAxisAlignment.center,
    this.valueAlignment = Alignment.center,
    this.labelColor = Colors.white70,
    this.labelFontWeight = FontWeight.normal,
    this.labelLetterSpacing = 0.0,
    this.valueBoxHeightFactor = 1.25,
  });

  final String label;
  final bool showSeconds;
  final bool use24Hour;
  final double labelFontSize;
  final double timeFontSize;
  final double labelGap;

  // 既定は中央揃え（iPhone/デスクトップの従来表示）。iPadの新しい左寄せ
  // レイアウトでは CrossAxisAlignment.start / Alignment.centerLeft を渡します。
  final CrossAxisAlignment crossAxisAlignment;
  final Alignment valueAlignment;
  final Color labelColor;

  // iPadレイアウトでは、公演時間・再開予定と揃えるため
  // SectionDisplayStyle（lib/widgets/section_display_style.dart）の値を渡します。
  // 既定値は従来のiPhone/デスクトップ表示のままです。
  final FontWeight labelFontWeight;
  final double labelLetterSpacing;
  final double valueBoxHeightFactor;

  @override
  State<CurrentTimeDisplay> createState() => _CurrentTimeDisplayState();
}

class _CurrentTimeDisplayState extends State<CurrentTimeDisplay> {
  late DateTime _now;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _now = DateTime.now();
    _startTimer();
  }

  @override
  void didUpdateWidget(CurrentTimeDisplay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.showSeconds != widget.showSeconds) {
      _now = DateTime.now();
      _startTimer();
    }
  }

  // 実時計の秒（分）の切り替わり直後に発火するよう、毎回次の境界までの
  // 残り時間を計算して単発タイマーを張り直します。
  // 一定間隔の Timer.periodic だと、起動時刻と秒の境界がずれている分だけ
  // 表示の更新が遅れて見えるため（最大で間隔ぶん遅れる）です。
  static const Duration _boundaryMargin = Duration(milliseconds: 5);

  void _startTimer() {
    _timer?.cancel();
    if (!mounted) {
      return;
    }
    final now = DateTime.now();
    final Duration untilNext;
    if (widget.showSeconds) {
      untilNext = Duration(
        microseconds: 1000000 - now.microsecond - now.millisecond * 1000,
      );
    } else {
      untilNext = Duration(
        microseconds:
            60000000 -
            now.second * 1000000 -
            now.millisecond * 1000 -
            now.microsecond,
      );
    }
    _timer = Timer(untilNext + _boundaryMargin, () {
      if (!mounted) {
        return;
      }
      setState(() => _now = DateTime.now());
      _startTimer();
    });
  }

  String _format(DateTime time) {
    if (widget.use24Hour) {
      final hours = time.hour.toString();
      final minutes = time.minute.toString().padLeft(2, '0');
      if (!widget.showSeconds) {
        return '$hours:$minutes';
      }
      final seconds = time.second.toString().padLeft(2, '0');
      return '$hours:$minutes:$seconds';
    }

    final period = time.hour >= 12 ? 'PM' : 'AM';
    var displayHour = time.hour % 12;
    if (displayHour == 0) {
      displayHour = 12;
    }
    final hours = displayHour.toString();
    final minutes = time.minute.toString().padLeft(2, '0');
    if (!widget.showSeconds) {
      return '$hours:$minutes $period';
    }
    final seconds = time.second.toString().padLeft(2, '0');
    return '$hours:$minutes:$seconds $period';
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: widget.crossAxisAlignment,
      children: [
        Text(
          widget.label,
          style: TextStyle(
            color: widget.labelColor,
            fontSize: widget.labelFontSize,
            fontWeight: widget.labelFontWeight,
            letterSpacing: widget.labelLetterSpacing,
          ),
        ),
        SizedBox(height: widget.labelGap),
        SizedBox(
          width: double.infinity,
          height: widget.timeFontSize * widget.valueBoxHeightFactor,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: widget.valueAlignment,
            child: Text(
              _format(_now),
              maxLines: 1,
              style: TextStyle(
                color: Colors.white,
                fontSize: widget.timeFontSize,
                fontWeight: FontWeight.bold,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ),
      ],
    );
  }
}
