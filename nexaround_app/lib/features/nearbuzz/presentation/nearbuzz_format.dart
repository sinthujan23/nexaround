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

  static String weekdayShort(DateTime d) => _wd[d.weekday - 1];

  /// "1.7 km", "350 m", or "~13 km" when only the town was placed. Null
  /// under 200 m: that close it says nothing ("0 m" on a tester's phone, or a
  /// town-centre guess), so cards show no pill and details say "Very close".
  static String? km(NearbuzzItem i) {
    final k = i.distanceKm;
    if (k == null || k < 0.2) return null;
    final s = k < 1 ? '${(k * 1000).round()} m' : '${k.toStringAsFixed(1)} km';
    return i.townOnly ? '~$s' : s;
  }

  /// For the details screen: the distance, or "Very close".
  static String distanceLine(NearbuzzItem i) =>
      km(i) ?? (i.distanceKm == null ? '—' : (i.townOnly && i.town != null ? 'In ${i.town}' : 'Very close'));

  /// The name an offer is shown by: the place ("Chophouse"), else its title.
  static String offerName(NearbuzzItem i) {
    final v = i.venue?.trim();
    if (v == null || v.isEmpty || v.toLowerCase().startsWith('various')) return i.title;
    return v;
  }

  /// Whether the listing is on, or valid, on [day] (for the day chips).
  static bool isOn(NearbuzzItem i, DateTime day) {
    final d = _d(day);
    if (i.days.isNotEmpty) return i.days.any((x) => _d(x) == d);
    final start = i.startDate == null ? null : _d(i.startDate!);
    final end = i.endDate == null ? start : _d(i.endDate!);
    if (start != null && d.isBefore(start)) return false;
    if (end != null && d.isAfter(end)) return false;
    return start != null || end != null;
  }

  /// The coupon's big words: ("25%", "OFF"), ("1+1", "DEAL"), ("FREE", "TREAT").
  static (String, String) couponWords(NearbuzzItem i) {
    if (i.discountPercent != null) return ('${i.discountPercent}%', 'OFF');
    final words = '${i.title} ${i.description ?? ''}'.toLowerCase();
    if (RegExp(r'buy (1|one) get (1|one)|\bbogo\b|1\s*\+\s*1').hasMatch(words)) return ('1+1', 'DEAL');
    final pct = RegExp(r'(\d{1,2})\s*%').firstMatch(words);
    if (pct != null) return ('${pct.group(1)}%', 'OFF');
    if (words.contains('free')) return ('FREE', 'TREAT');
    if (words.contains('happy hour')) return ('HAPPY', 'HOUR');
    if (words.contains('buffet')) return ('BUFFET', 'DEAL');
    return ('DEAL', '');
  }

  /// When as two lines for the details grid: ("Fri 4 Dec", "7:30 PM").
  static (String, String?) whenLines(NearbuzzItem i) {
    final w = when(i);
    return (w.isEmpty ? '—' : w, i.isEvent ? i.times : i.validDays);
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
