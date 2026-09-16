import 'package:flutter/material.dart';

class ShowElapsedDisplay extends StatelessWidget {
  const ShowElapsedDisplay({
    super.key,
    required this.elapsed,
    required this.color,
    required this.fontSize,
    this.alignment = Alignment.center,
    this.boxHeightFactor = 1.24,
    this.constrainHeight = true,
  });

  final Duration elapsed;
  final Color color;
  final double fontSize;

  // 既定は中央揃え（iPhone/デスクトップの従来表示）。iPadの新しい左寄せ
  // レイアウトではAlignment.centerLeftを渡します。
  final Alignment alignment;

  // iPadレイアウトでは、現在時刻・再開予定と揃えるため
  // SectionDisplayStyle（lib/widgets/section_display_style.dart）の値を渡します。
  // 既定値は従来のiPhone/デスクトップ表示のままです。タイマー本体の
  // フォントサイズ自体は変えず、値を包むボックスの余白のみ調整します。
  final double boxHeightFactor;

  // falseの場合、上記boxHeightFactorによる固定高さを使わず、数字の
  // 自然な高さ（＝見えない余白ゼロ）にします。ラベルから数字までの
  // 間隔を完全に詰めたいiPad縦画面の公演時間表示専用のオプションです。
  // 幅方向は従来どおりFittedBoxで保護されるため、極端に幅が足りない
  // 場合の縮小・折り返し防止は維持されます。
  final bool constrainHeight;

  String _format(Duration duration) {
    final hours = duration.inHours.toString().padLeft(2, '0');
    final minutes = duration.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = duration.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$hours:$minutes:$seconds';
  }

  @override
  Widget build(BuildContext context) {
    final content = FittedBox(
      fit: BoxFit.scaleDown,
      alignment: alignment,
      child: AnimatedDefaultTextStyle(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
        style: TextStyle(
          color: color,
          fontSize: fontSize,
          fontWeight: FontWeight.bold,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
        child: Text(_format(elapsed), maxLines: 1),
      ),
    );

    if (!constrainHeight) {
      return SizedBox(width: double.infinity, child: content);
    }

    return SizedBox(
      width: double.infinity,
      height: fontSize * boxHeightFactor,
      child: content,
    );
  }
}
