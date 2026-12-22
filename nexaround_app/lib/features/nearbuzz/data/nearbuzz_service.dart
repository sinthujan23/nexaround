import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:nexaround_app/core/constants/api_constants.dart';
import 'package:nexaround_app/core/network/api_client.dart';
import 'package:nexaround_app/core/services/cache_service.dart';
import 'package:nexaround_app/core/services/permission_service.dart';
import 'package:geolocator/geolocator.dart' as geo;
import 'package:shared_preferences/shared_preferences.dart';

/// One event or food offer near the explorer (server: GET /nearbuzz).
class NearbuzzItem {
  const NearbuzzItem({
    required this.id,
    required this.kind,
    required this.title,
    this.description,
    this.category,
    this.venue,
    this.address,
    this.town,
    this.townOnly = false,
    this.chainOffer = false,
    this.distanceKm,
    this.lat,
    this.lng,
    this.startDate,
    this.endDate,
    this.days = const [],
    this.nextDate,
    this.times,
    this.validDays,
    this.priceText,
    this.originalPrice,
    this.discountedPrice,
    this.discountPercent,
    this.couponCode,
    this.conditions,
    this.bookingUrl,
    required this.sourceUrl,
    this.sourceSite,
    this.imageUrl,
    this.verifiedBy = 'page',
    this.checkedAt,
  });

  final int id;
  final String kind; // event | offer
  final String title;
  final String? description;
  final String? category;
  final String? venue;
  final String? address;
  final String? town;

  /// Only the town was found on the map, not the venue itself: the distance
  /// is to the town centre and the card says "in <town>".
  final bool townOnly;

  /// An "all outlets" offer, shown with the nearest outlet.
  final bool chainOffer;
  final double? distanceKm;
  final double? lat;
  final double? lng;
  final DateTime? startDate;
  final DateTime? endDate;

  /// The days of a multi-day event that fall in the next five days.
  final List<DateTime> days;
  final DateTime? nextDate;
  final String? times;
  final String? validDays;
  final String? priceText;
  final String? originalPrice;
  final String? discountedPrice;
  final int? discountPercent;
  final String? couponCode;
  final String? conditions;
  final String? bookingUrl;
  final String sourceUrl;
  final String? sourceSite;
  final String? imageUrl;
  final String verifiedBy;

  /// When a web page last still said this.
  final DateTime? checkedAt;

  bool get isEvent => kind == 'event';

  static DateTime? _day(Object? v) {
    if (v is! String || v.isEmpty) return null;
    return DateTime.tryParse(v);
  }

  static String? _str(Object? v) {
    final s = v?.toString().trim();
    return (s == null || s.isEmpty) ? null : s;
  }

  factory NearbuzzItem.fromJson(Map<String, dynamic> j) => NearbuzzItem(
        id: (j['id'] as num).toInt(),
        kind: j['kind']?.toString() ?? 'event',
        title: j['title']?.toString() ?? '',
        description: _str(j['description']),
        category: _str(j['category']),
        venue: _str(j['venue']),
        address: _str(j['address']),
        town: _str(j['town']),
        townOnly: j['place_precision'] == 'town',
        chainOffer: j['chain_offer'] == true,
        distanceKm: (j['distance_km'] as num?)?.toDouble(),
        lat: (j['lat'] as num?)?.toDouble(),
        lng: (j['lng'] as num?)?.toDouble(),
        startDate: _day(j['start_date']),
        endDate: _day(j['end_date']),
        days: (j['days'] as List?)?.map(_day).whereType<DateTime>().toList() ?? const [],
        nextDate: _day(j['next_date']),
        times: _str(j['times']),
        validDays: _str(j['valid_days']),
        priceText: _str(j['price_text']),
        originalPrice: _str(j['original_price']),
        discountedPrice: _str(j['discounted_price']),
        discountPercent: (j['discount_percent'] as num?)?.toInt(),
        couponCode: _str(j['coupon_code']),
        conditions: _str(j['conditions']),
        bookingUrl: _str(j['booking_url']),
        sourceUrl: j['source_url']?.toString() ?? '',
        sourceSite: _str(j['source_site']),
        imageUrl: _str(j['image_url']),
        verifiedBy: j['verified_by']?.toString() ?? 'page',
        checkedAt: DateTime.tryParse(j['checked_at']?.toString() ?? '')?.toLocal(),
      );
}

class NearbuzzResult {
  const NearbuzzResult({
    required this.status,
    this.place,
    this.events = const [],
    this.offers = const [],
    this.tester = false,
  });

  /// A NearBuzz tester (Admin › NearBuzz › Testing): the Home pop-up comes
  /// every time they open or come back to the app, so it can be checked.
  final bool tester;

  /// ready | preparing (first look at this area, a few minutes) | off
  final String status;
  final String? place;
  final List<NearbuzzItem> events;
  final List<NearbuzzItem> offers;

  bool get isEmpty => events.isEmpty && offers.isEmpty;
  bool get preparing => status == 'preparing';
  bool get off => status == 'off';

  factory NearbuzzResult.fromJson(Map<String, dynamic> j) {
    List<NearbuzzItem> list(Object? v) => (v as List? ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(NearbuzzItem.fromJson)
        .where((i) => i.title.isNotEmpty)
        .toList();
    return NearbuzzResult(
      status: j['status']?.toString() ?? 'ready',
      place: NearbuzzItem._str(j['place']),
      events: list(j['events']),
      offers: list(j['offers']),
      tester: j['tester'] == true,
    );
  }
}

/// NearBuzz: events within 30 km and food offers within 20 km, for the next five days.
///
/// The answer is saved on the phone and asked again at most every
/// [refreshEvery], or when the explorer has moved more than [movedM]. The
/// Home card remembers which listings it already showed, so it only pops up
/// for new ones, at most [popUpsPerDay] times a day.
class NearbuzzService {
  NearbuzzService._();

  /// The push the server sends in the morning (NotificationRouter).
  static const pushType = 'nearbuzz';

  static const refreshEvery = Duration(hours: 6);
  static const retryPreparing = Duration(minutes: 10);
  static const movedM = 3000.0;
  static const popUpsPerDay = 2;

  static const cacheKey = 'nearbuzz_cache_v1';
  static const shownKey = 'nearbuzz_shown_ids_v1';
  static const popUpsKey = 'nearbuzz_popups_v1';

  /// Every key here, for CacheService.clearUserData.
  static const userKeys = [cacheKey, shownKey, popUpsKey];

  /// The newest answer this run, saved or fresh — Home's NearBuzz sticker
  /// shows its count and follows it when the page or the pop-up reloads.
  static final latest = ValueNotifier<NearbuzzResult?>(null);

  static NearbuzzResult? _publish(NearbuzzResult? r) {
    if (r != null) latest.value = r;
    return r;
  }

  /// The saved answer, if any, whatever its age.
  static Future<NearbuzzResult?> saved() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(cacheKey);
      if (raw == null) return null;
      final entry = jsonDecode(raw) as Map<String, dynamic>;
      return _publish(NearbuzzResult.fromJson(entry['data'] as Map<String, dynamic>));
    } catch (_) {
      return null;
    }
  }

  static Future<NearbuzzResult?>? _inFlight;

  /// Fresh enough from the phone, else from the server. Null when there is
  /// no location or no network and nothing saved. Callers asking at the same
  /// moment (Home's sticker and pop-up) share one request.
  static Future<NearbuzzResult?> load({bool force = false}) {
    if (!force && _inFlight != null) return _inFlight!;
    final f = _load(force: force);
    if (!force) {
      _inFlight = f;
      f.whenComplete(() => _inFlight = null);
    }
    return f;
  }

  static Future<NearbuzzResult?> _load({bool force = false}) async {
    final prefs = await SharedPreferences.getInstance();
    final picked = _picked();
    final here = picked ?? await _where();
    Map<String, dynamic>? entry;
    try {
      final raw = prefs.getString(cacheKey);
      if (raw != null) entry = jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {}

    if (!force && entry != null && _stillGood(entry, here)) {
      return _publish(NearbuzzResult.fromJson(_named(entry['data'] as Map<String, dynamic>, here, picked != null)));
    }
    if (here == null) {
      return entry == null ? null : _publish(NearbuzzResult.fromJson(entry['data'] as Map<String, dynamic>));
    }
    try {
      final res = await ApiClient.instance.get(ApiConstants.nearbuzz, queryParameters: {
        'lat': here.$1,
        'lng': here.$2,
        'tz_offset': DateTime.now().timeZoneOffset.inMinutes,
        // A place picked in EXPLORING, not where the phone is: the server
        // keeps the phone's own spot for the morning push.
        if (picked != null) 'picked': true,
      });
      final data = res.data;
      if (data is! Map<String, dynamic>) return null;
      // The place changed while this was asked: the newer answer follows.
      if (_picked() != picked) return NearbuzzResult.fromJson(data);
      _named(data, here, picked != null);
      await prefs.setString(cacheKey, jsonEncode({
        'saved_at': DateTime.now().millisecondsSinceEpoch,
        'lat': here.$1,
        'lng': here.$2,
        'data': data,
      }));
      return _publish(NearbuzzResult.fromJson(data));
    } catch (e) {
      debugPrint('NearBuzz: $e');
      return entry == null ? null : _publish(NearbuzzResult.fromJson(entry['data'] as Map<String, dynamic>));
    }
  }

  /// Shows the name Home's EXPLORING badge shows ("Kottuvally"), not the
  /// server area's own name ("Puthiyedam"), when it is the same spot: a picked
  /// place, or the phone within [movedM] of where Home last looked (TL,
  /// 2026-12-22).
  static Map<String, dynamic> _named(Map<String, dynamic> data, (double, double)? here, bool picked) {
    final name = CacheService.getLastFetchLocationName()?.trim();
    if (name == null || name.isEmpty || name == 'Locating...' || name == 'Unknown' || name == 'Location unavailable') {
      return data;
    }
    if (!picked) {
      final lat = CacheService.getLastFetchLat();
      final lng = CacheService.getLastFetchLng();
      if (here == null || lat == null || lng == null) return data;
      if (geo.Geolocator.distanceBetween(lat, lng, here.$1, here.$2) > movedM) return data;
    }
    data['place'] = name;
    return data;
  }

  static bool _stillGood(Map<String, dynamic> entry, (double, double)? here) {
    final savedAt = DateTime.fromMillisecondsSinceEpoch((entry['saved_at'] as num?)?.toInt() ?? 0);
    final data = entry['data'];
    final preparing = data is Map && data['status'] == 'preparing';
    final maxAge = preparing ? retryPreparing : refreshEvery;
    if (DateTime.now().difference(savedAt) > maxAge) return false;
    final lat = (entry['lat'] as num?)?.toDouble();
    final lng = (entry['lng'] as num?)?.toDouble();
    if (here == null || lat == null || lng == null) return true;
    return geo.Geolocator.distanceBetween(lat, lng, here.$1, here.$2) <= movedM;
  }

  /// The place picked in Home's EXPLORING badge, if one is picked; NearBuzz
  /// then shows that place's events and offers (user, 2026-12-03).
  static (double, double)? _picked() {
    final lat = CacheService.overriddenLatitude;
    final lng = CacheService.overriddenLongitude;
    return (lat != null && lng != null) ? (lat, lng) : null;
  }

  /// Where the phone is.
  static Future<(double, double)?> _where() async {
    final p = await PermissionService.getSafePosition();
    if (p != null) return (p.latitude, p.longitude);
    final lat = CacheService.getLastFetchLat();
    final lng = CacheService.getLastFetchLng();
    return (lat != null && lng != null) ? (lat, lng) : null;
  }

  /// Listings the Home card has not shown yet, in the server's order
  /// (nearest first), events and offers mixed so both kinds show.
  /// [all]: every listing, shown before or not (testers).
  static Future<List<NearbuzzItem>> unseen(NearbuzzResult r, {bool all = false}) async {
    final prefs = await SharedPreferences.getInstance();
    final shown = all ? <String>{} : (prefs.getStringList(shownKey) ?? const []).toSet();
    final events = r.events.where((i) => !shown.contains('${i.id}')).toList();
    final offers = r.offers.where((i) => !shown.contains('${i.id}')).toList();
    final out = <NearbuzzItem>[];
    while (events.isNotEmpty || offers.isNotEmpty) {
      if (events.isNotEmpty) out.add(events.removeAt(0));
      if (events.isNotEmpty) out.add(events.removeAt(0));
      if (offers.isNotEmpty) out.add(offers.removeAt(0));
    }
    return out;
  }

  /// Everything in [r] counts as seen: the card pops up again only for new ones.
  static Future<void> markShown(NearbuzzResult r) async {
    final prefs = await SharedPreferences.getInstance();
    final ids = {
      ...(prefs.getStringList(shownKey) ?? const []),
      ...[...r.events, ...r.offers].map((i) => '${i.id}'),
    }.toList();
    // Ids only grow; the newest 400 are plenty to know what was shown.
    await prefs.setStringList(shownKey, ids.length > 400 ? ids.sublist(ids.length - 400) : ids);
  }

  static String _today() {
    final n = DateTime.now();
    return '${n.year}-${n.month}-${n.day}';
  }

  static Future<bool> mayPopUp() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(popUpsKey) ?? '';
    final parts = raw.split('|');
    final count = parts.length == 2 && parts[0] == _today() ? int.tryParse(parts[1]) ?? 0 : 0;
    return count < popUpsPerDay;
  }

  static Future<void> notePopUp() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(popUpsKey) ?? '';
    final parts = raw.split('|');
    final count = parts.length == 2 && parts[0] == _today() ? int.tryParse(parts[1]) ?? 0 : 0;
    await prefs.setString(popUpsKey, '${_today()}|${count + 1}');
  }
}
