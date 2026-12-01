import 'package:nexaround_app/features/nearbuzz/data/nearbuzz_service.dart';

/// Short words for NearBuzz cards: "Today", "Sat 5 Dec", "Until Sun 31 Dec".
class NearbuzzFormat {
  NearbuzzFormat._();

  static const _wd = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  static const _mo = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

  static DateTime _d(DateTime d) => DateTime(d.year, d.month, d.day);

  static String day(DateTime d) {
    final today = _d(DateTime.now());
    final diff = _d(d).difference(today).inDays;
    if (diff == 0) return 'Today';
    if (diff == 1) return 'Tomorrow';
    return '${_wd[d.weekday - 1]} ${d.day} ${_mo[d.month - 1]}';
  }

  /// When an event is on, or until when an offer runs.
  static String when(NearbuzzItem i) {
    if (i.isEvent) {
      if (i.days.length > 1) return i.days.map(day).join(', ');
      final d = i.nextDate ?? i.startDate;
      final base = d == null ? '' : day(d);
      final end = i.endDate;
      if (d != null && end != null && _d(end).isAfter(_d(d))) {
        return '$base – ${day(end)}';
      }
      return base;
    }
    final end = i.endDate;
    if (end == null) return i.nextDate != null ? day(i.nextDate!) : '';
    return _d(end) == _d(DateTime.now()) ? 'Ends today' : 'Until ${day(end)}';
  }

  /// "Musaeus College · 1.7 km", "in Negombo · ~13 km".
  static String where(NearbuzzItem i) {
    final km = i.distanceKm;
    final dist = km == null ? '' : (km < 1 ? '${(km * 1000).round()} m' : '${km.toStringAsFixed(1)} km');
    if (i.townOnly && (i.town ?? '').isNotEmpty) {
      return 'in ${i.town}${dist.isEmpty ? '' : ' · ~$dist'}';
    }
    final place = i.venue ?? i.town ?? '';
    if (place.isEmpty) return dist;
    return dist.isEmpty ? place : '$place · $dist';
  }

  /// "Checked 2 h ago".
  static String checked(DateTime? at) {
    if (at == null) return '';
    final m = DateTime.now().difference(at).inMinutes;
    if (m < 2) return 'Checked just now';
    if (m < 60) return 'Checked $m min ago';
    if (m < 60 * 24) return 'Checked ${m ~/ 60} h ago';
    return 'Checked ${m ~/ (60 * 24)} d ago';
  }

  /// The price line: "15% off · LKR 1,200 → LKR 1,020" or the page's price.
  static String? price(NearbuzzItem i) {
    final parts = <String>[];
    if (i.originalPrice != null && i.discountedPrice != null) {
      parts.add('${i.originalPrice} → ${i.discountedPrice}');
    } else if (i.priceText != null) {
      parts.add(i.priceText!);
    }
    return parts.isEmpty ? null : parts.join(' · ');
  }
}
