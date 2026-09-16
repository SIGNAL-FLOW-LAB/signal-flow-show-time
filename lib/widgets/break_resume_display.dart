import 'package:flutter/material.dart';

class BreakResumeDisplay extends StatelessWidget {
  const BreakResumeDisplay({
    super.key,
    required this.resumeAt,
    required this.use24Hour,
    required this.isEndingSoon,
    required this.label,
    required this.labelFontSize,
    required this.timeFontSize,
    required this.labelGap,
    this.maxWidth,
    this.normalColor = Colors.white,
    this.compact = false,
    this.crossAxisAlignment = CrossAxisAlignment.center,
    this.labelTextAlign = TextAlign.center,
    this.valueAlignment = Alignment.center,
    this.labelColor = Colors.white70,
    this.valueFontWeight = FontWeight.w800,
    this.valueBoxHeightFactor = 1.2,
  });

  final DateTime resumeAt;
  final bool use24Hour;
  final bool isEndingSoon;
  final String label;
  final double labelFontSize;
  final double timeFontSize;
  final double labelGap;
  final double? maxWidth;

  // 縦2段（compact: false）表示専用の配置設定。既定は中央揃え（iPhone/
  // デスクトップの従来表示）。iPadの新しい左寄せレイアウトでは
  // CrossAxisAlignment.start / TextAlign.left / Alignment.centerLeft を
  // 渡します。
  final CrossAxisAlignment crossAxisAlignment;
  final TextAlign labelTextAlign;
  final Alignment valueAlignment;
  final Color labelColor;

  // trueの場合、ラベルと時刻を1行に横並びで表示します（例:
  // "再開予定  19:12"）。iPadの縦・横画面レイアウト専用で、既定は
  // 従来通りの縦2段（false）です。文字サイズ・配色・書式は変えません。
  final bool compact;

  // 休憩終了1分前の警告色ではないときの、時刻の色。既定は白（iPhone/iPad向け
  // の従来表示）。macOSでは視認性向上のためオレンジ系の色を渡します。
  final Color normalColor;

  // iPadレイアウトでは、現在時刻・公演時間と揃えるため
  // SectionDisplayStyle（lib/widgets/section_display_style.dart）の値を渡します。
  // 既定値は従来のiPhone/デスクトップ表示のままです。
  final FontWeight valueFontWeight;
  final double valueBoxHeightFactor;

  String _formatResumeTime(DateTime time) {
    if (use24Hour) {
      final hours = time.hour.toString();
      final minutes = time.minute.toString().padLeft(2, '0');
      return '$hours:$minutes';
    }

    final period = time.hour >= 12 ? 'PM' : 'AM';
    var displayHour = time.hour % 12;
    if (displayHour == 0) {
      displayHour = 12;
    }
    final minutes = time.minute.toString().padLeft(2, '0');
    return '$displayHour:$minutes $period';
  }

  @override
  Widget build(BuildContext context) {
    final timeColor = isEndingSoon ? const Color(0xFFFFAB40) : normalColor;

    if (compact) {
      return SizedBox(
        width: maxWidth ?? double.infinity,
        child: Center(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                label,
                key: const ValueKey('break-resume-label'),
                maxLines: 1,
                style: TextStyle(
                  color: Colors.white70,
                  fontSize: labelFontSize,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.5,
                ),
              ),
              SizedBox(width: labelGap),
              Text(
                _formatResumeTime(resumeAt),
                key: const ValueKey('break-resume-time'),
                maxLines: 1,
                softWrap: false,
                style: TextStyle(
                  color: timeColor,
                  fontSize: timeFontSize,
                  fontWeight: valueFontWeight,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
      );
    }

    return SizedBox(
      width: maxWidth ?? double.infinity,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: crossAxisAlignment,
        children: [
          Text(
            label,
            key: const ValueKey('break-resume-label'),
            textAlign: labelTextAlign,
            maxLines: 1,
            style: TextStyle(
              color: labelColor,
              fontSize: labelFontSize,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.5,
            ),
          ),

          SizedBox(height: labelGap),

          SizedBox(
            width: double.infinity,
            height: timeFontSize * valueBoxHeightFactor,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: valueAlignment,
              child: Text(
                _formatResumeTime(resumeAt),
                key: const ValueKey('break-resume-time'),
                maxLines: 1,
                softWrap: false,
                style: TextStyle(
                  color: timeColor,
                  fontSize: timeFontSize,
                  fontWeight: valueFontWeight,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
