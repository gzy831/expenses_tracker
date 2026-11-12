import 'package:flutter/material.dart';

/// Central mapping of category -> color & icon so every screen stays
/// visually consistent.
const Map<String, Color> kCategoryColors = {
  '餐饮': Color(0xFFFF7043),
  '交通': Color(0xFF42A5F5),
  '购物': Color(0xFFAB47BC),
  '娱乐': Color(0xFFFFA726),
  '日常': Color(0xFF26A69A),
  '医疗': Color(0xFFEF5350),
  '教育': Color(0xFF7E57C2),
  '转账': Color(0xFF78909C),
  '其他': Color(0xFF9E9E9E),
};

IconData categoryIcon(String category) {
  switch (category) {
    case '餐饮':
      return Icons.restaurant;
    case '交通':
      return Icons.directions_car;
    case '购物':
      return Icons.shopping_bag;
    case '娱乐':
      return Icons.movie;
    case '日常':
      return Icons.home;
    case '医疗':
      return Icons.local_hospital;
    case '教育':
      return Icons.school;
    case '转账':
      return Icons.swap_horiz;
    default:
      return Icons.category;
  }
}

Color categoryColor(String category) =>
    kCategoryColors[category] ?? kCategoryColors['其他']!;

/// Stable colour per person, used by the split breakdown so the same person
/// keeps the same colour across screens.
const List<Color> _kPersonColors = [
  Color(0xFF26A69A),
  Color(0xFF42A5F5),
  Color(0xFFFF7043),
  Color(0xFFAB47BC),
  Color(0xFFFFA726),
  Color(0xFF7E57C2),
  Color(0xFF66BB6A),
  Color(0xFFEF5350),
];

Color personColor(String name) {
  if (name.isEmpty) return _kPersonColors.first;
  var h = 0;
  for (var i = 0; i < name.length; i++) {
    h = (h * 31 + name.codeUnitAt(i)) & 0x7fffffff;
  }
  return _kPersonColors[h % _kPersonColors.length];
}
