import 'package:flutter/material.dart';

/// 「現在時刻」「公演時間」「再開予定」など、ラベル→数値の2段レイアウトで
/// 共有するデザインルール（iPad縦・横画面向け）。3項目の見た目が同じ
/// 設計思想に見えるよう、ラベルの書式と値ボックスの余白係数をここに集約します。
class SectionDisplayStyle {
  const SectionDisplayStyle._();

  static const FontWeight labelFontWeight = FontWeight.w600;
  static const double labelLetterSpacing = 0.5;
  static const FontWeight valueFontWeight = FontWeight.bold;

  // 値を包むボックスの高さ = fontSize * valueBoxHeightFactor。
  // 数字のフォントサイズが項目ごとに異なっても「ラベル→数字」の余白が
  // 揃って見えるよう、現在時刻・公演時間・再開予定で同じ係数を使います。
  static const double valueBoxHeightFactor = 1.2;

  static TextStyle label({required double fontSize, required Color color}) {
    return TextStyle(
      color: color,
      fontSize: fontSize,
      fontWeight: labelFontWeight,
      letterSpacing: labelLetterSpacing,
    );
  }
}
