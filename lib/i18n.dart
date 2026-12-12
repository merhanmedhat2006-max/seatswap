import 'package:flutter/foundation.dart';

/// App language. Arabic first, English available with a toggle.
class Settings extends ChangeNotifier {
  bool isArabic = true;

  void setArabic(bool value) {
    if (isArabic == value) return;
    isArabic = value;
    notifyListeners();
  }

  void toggle() => setArabic(!isArabic);
}

final Settings settings = Settings();

/// Inline bilingual string: [ar] when Arabic is on, [en] otherwise.
String T(String ar, String en) => settings.isArabic ? ar : en;

const List<String> arabicMonths = <String>[
  'يناير',
  'فبراير',
  'مارس',
  'أبريل',
  'مايو',
  'يونيو',
  'يوليو',
  'أغسطس',
  'سبتمبر',
  'أكتوبر',
  'نوفمبر',
  'ديسمبر',
];

const List<String> englishMonths = <String>[
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

String two(int n) => n < 10 ? '0$n' : '$n';

String clockTime(DateTime dt) => '${two(dt.hour)}:${two(dt.minute)}';

String dayLabel(DateTime dt) {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(dt.year, dt.month, dt.day);
  final diff = day.difference(today).inDays;
  if (diff == 0) return T('النهاردة', 'Today');
  if (diff == 1) return T('بكرة', 'Tomorrow');
  if (diff == -1) return T('امبارح', 'Yesterday');
  final months = settings.isArabic ? arabicMonths : englishMonths;
  return '${dt.day} ${months[dt.month - 1]}';
}

String dateTimeLabel(DateTime dt) => '${dayLabel(dt)} · ${clockTime(dt)}';

String money(num value) {
  final v = value == value.roundToDouble() ? value.toStringAsFixed(0) : value.toStringAsFixed(2);
  return T('$v ج.م', 'EGP $v');
}

String relativeMinutes(DateTime dt) {
  final mins = dt.difference(DateTime.now()).inMinutes;
  if (mins < 0) return T('فاتت', 'past');
  if (mins < 1) return T('دلوقتي', 'now');
  if (mins < 60) return T('بعد $mins دقيقة', 'in $mins min');
  final h = mins ~/ 60;
  final m = mins % 60;
  if (m == 0) return T('بعد $h ساعة', 'in $h h');
  return T('بعد $h س $m د', 'in ${h}h ${m}m');
}

String vehicleLabel(String type) {
  switch (type) {
    case 'microbus':
      return T('ميكروباص', 'Microbus');
    case 'bus':
      return T('أتوبيس', 'Bus');
    case 'minibus':
      return T('ميني باص', 'Minibus');
    case 'van':
      return T('فان', 'Van');
    default:
      return type;
  }
}

String km(double value) {
  final v = value.toStringAsFixed(1);
  return T('$v كم', '$v km');
}
