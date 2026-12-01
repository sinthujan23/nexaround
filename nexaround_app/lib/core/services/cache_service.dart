import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:nexaround_app/core/network/api_client.dart';
import 'package:nexaround_app/core/constants/api_constants.dart';
import 'package:nexaround_app/features/auth/domain/entities/user.dart';
import 'package:nexaround_app/features/auth/data/models/user_model.dart';

class CacheService {
  static SharedPreferences? _prefsOrNull;
  static SharedPreferences get _prefs => _prefsOrNull!;

  /// Clear all user-specific cached data upon user logout or switching accounts
  static Future<void> clearUserData() async {
    if (_prefsOrNull == null) return;
    await _prefs.remove('access_token');
    await _prefs.remove('refresh_token');
    await _prefs.remove('is_logged_in');
    await _prefs.remove('cached_user_profile_json');
    await _prefs.remove('saved_places_data');
    await _prefs.remove('favorite_places_data');
    await _prefs.remove('user_preferences_json');
    await _prefs.remove('explorer_xp');
    await _prefs.remove('places_visited');
    await _prefs.remove(_explorerPointsKey);
    await _prefs.remove('mini_tour_history');
    await _prefs.remove('notifications');
    await _prefs.remove('odysseys_cache');
    await _prefs.remove('discovery_history_cache');
    await _prefs.remove(_experienceTermsKey);
    await _prefs.remove(_myExperienceRequestsKey);
    await _prefs.remove(_vendorAccessKey);
    await _prefs.remove(_vendorPortalKey);
    await _prefs.remove(_tripWalletTripsKey);
    await _prefs.remove(_tripWalletTripKey);
    // The chat with the NexARound team (FeedbackService.mineCacheKey) and
    // when its replies were last seen.
    await _prefs.remove('feedback_mine_cache_v1');
    await _prefs.remove('feedback_replies_seen_v1');
    // The open survey for this explorer (FeedbackService.surveyCacheKey).
    await _prefs.remove('survey_current_cache_v1');
    // NearBuzz's saved answer and which listings the Home card showed
    // (NearbuzzService.userKeys).
    await _prefs.remove('nearbuzz_cache_v1');
    await _prefs.remove('nearbuzz_shown_ids_v1');
    await _prefs.remove('nearbuzz_popups_v1');

    savedPlacesNotifier.value++;
    favoritePlacesNotifier.value++;
    statsNotifier.value++;
    historyNotifier.value++;
    notificationsNotifier.value++;
  }

  // ── User Profile Cache ─────────────────────────────────────────────
  static Future<void> saveCachedUser(UserEntity user) async {
    if (_prefsOrNull == null) return;
    final Map<String, dynamic> userMap = {
      'id': user.id,
      'email': user.email,
      'display_name': user.displayName,
      'avatar_url': user.avatarUrl,
      'preferences': user.preferences,
      'language': user.language,
      'is_active': user.isActive,
      'is_verified': user.isVerified,
      'created_at': user.createdAt.toIso8601String(),
    };
    await _prefs.setString('cached_user_profile_json', json.encode(userMap));
  }

  static UserEntity? getCachedUser() {
    if (_prefsOrNull == null) return null;
    final str = _prefs.getString('cached_user_profile_json');
    if (str == null || str.isEmpty) return null;
    try {
      final decoded = json.decode(str) as Map<String, dynamic>;
      return UserModel.fromJson(decoded);
    } catch (_) {
      return null;
    }
  }

  /// Hydrate local CacheService state from authenticated User Entity
  static Future<void> loadUserPreferences(UserEntity user) async {
    final prefsMap = Map<String, dynamic>.from(user.preferences);
    await saveUserPreferences(prefsMap);

    // Unify both 'favorite_places' and 'saved_places' from server preferences
    final List<dynamic> serverFavorites = [];
    if (prefsMap['favorite_places'] is List) {
      serverFavorites.addAll(prefsMap['favorite_places'] as List);
    }
    if (prefsMap['saved_places'] is List) {
      for (final item in prefsMap['saved_places'] as List) {
        if (!serverFavorites.any((e) => (e['id'] ?? e['name']) == (item['id'] ?? item['name']))) {
          serverFavorites.add(item);
        }
      }
    }

    final bool wasLoggedIn = isLoggedIn();
    final List<String> serverStrings = serverFavorites.map((item) => json.encode(item)).toList();

    if (!wasLoggedIn) {
      // First time logging in on this device: merge any offline guest favorites with server favorites
      final existingLocal = [
        ...(_prefs.getStringList('favorite_places_data') ?? []),
        ...(_prefs.getStringList('saved_places_data') ?? []),
      ];
      final Map<String, String> merged = {};
      for (final s in [...serverStrings, ...existingLocal]) {
        try {
          final d = json.decode(s);
          final id = (d['id'] ?? d['name'])?.toString() ?? '';
          if (id.isNotEmpty) merged[id] = s;
        } catch (_) {}
      }
      final mergedList = merged.values.toList();
      await _prefs.setStringList('favorite_places_data', mergedList);
      await _prefs.setStringList('saved_places_data', mergedList);
      favoritePlacesNotifier.value++;
      savedPlacesNotifier.value++;

      // If local had offline items not on server, sync merged result back to server
      if (mergedList.length > serverStrings.length) {
        syncFavoritesToBackend();
      }
    } else {
      // Existing session refresh: server is the source of truth
      if (prefsMap.containsKey('favorite_places') || prefsMap.containsKey('saved_places')) {
        await _prefs.setStringList('favorite_places_data', serverStrings);
        await _prefs.setStringList('saved_places_data', serverStrings);
        favoritePlacesNotifier.value++;
        savedPlacesNotifier.value++;
      } else {
        // Server has no favorites key at all, but local has some
        final local = getFavoritePlaceMaps();
        if (local.isNotEmpty) {
          syncFavoritesToBackend();
        }
      }
    }

    // Explorer Points come from the server (ExplorerPointsService.sync).
    statsNotifier.value++;
  }

  /// Idempotent — safe to call again from the FCM background isolate, which has
  /// its own memory and must initialise SharedPreferences separately.
  static Future<void> init() async {
    _prefsOrNull ??= await SharedPreferences.getInstance();
  }

  /// Re-read from disk so the main isolate picks up values written by the FCM
  /// background isolate (e.g. notifications saved while the app was backgrounded).
  static Future<void> reload() async {
    await _prefsOrNull?.reload();
    notificationsNotifier.value++;
  }

  // Global State for Background Discovery Engine
  static final ValueNotifier<String?> discoveryResultNotifier = ValueNotifier(null);
  static final ValueNotifier<bool> isDiscoveringNotifier = ValueNotifier(false);

  // Global State for Location Override (Search)
  static double? overriddenLatitude;
  static double? overriddenLongitude;

  // ── User Avatar Customization ──────────────────────────────────────
  static const String _keySelectedAvatarId = 'selected_avatar_id';
  static const String _keyUseSocialAvatar = 'use_social_avatar';

  static final ValueNotifier<String?> selectedAvatarNotifier = ValueNotifier(null);
  static final ValueNotifier<bool> useSocialAvatarNotifier = ValueNotifier(true);

  static String? getSelectedAvatarId() {
    return _prefsOrNull?.getString(_keySelectedAvatarId);
  }

  static bool getUseSocialAvatar() {
    return _prefsOrNull?.getBool(_keyUseSocialAvatar) ?? true;
  }

  static Future<void> setSelectedAvatarId(String? avatarId) async {
    if (_prefsOrNull == null) return;
    if (avatarId == null) {
      await _prefs.remove(_keySelectedAvatarId);
    } else {
      await _prefs.setString(_keySelectedAvatarId, avatarId);
    }
    selectedAvatarNotifier.value = avatarId;
  }

  static Future<void> setUseSocialAvatar(bool useSocial) async {
    if (_prefsOrNull == null) return;
    await _prefs.setBool(_keyUseSocialAvatar, useSocial);
    useSocialAvatarNotifier.value = useSocial;
  }

  // ── Experiences: the currency the traveller picked for prices ─────────
  static const String _keyExperienceCurrency = 'experience_display_currency';

  /// Changes when the traveller picks another currency, so lists reload.
  static final ValueNotifier<String?> experienceCurrencyNotifier =
      ValueNotifier(null);

  /// Null: the providers' own prices, the default. Display only: a request
  /// is always for the provider's price.
  static String? getExperienceCurrency() =>
      _prefsOrNull?.getString(_keyExperienceCurrency);

  static Future<void> setExperienceCurrency(String? code) async {
    if (_prefsOrNull == null) return;
    if (code == null) {
      await _prefs.remove(_keyExperienceCurrency);
    } else {
      await _prefs.setString(_keyExperienceCurrency, code);
    }
    experienceCurrencyNotifier.value = code;
  }

  // Onboarding
  static bool isFirstTime() {
    return _prefs.getBool('first_time') ?? true;
  }

  static Future<void> setOnboardingComplete() async {
    await _prefs.setBool('first_time', false);
  }

  // Travel Stories changed on the server (a silent push said so while the app
  // was in the background); the home row reloads when the app comes back.
  static bool storiesStale() {
    return _prefsOrNull?.getBool('stories_stale') ?? false;
  }

  static Future<void> setStoriesStale(bool value) async {
    if (_prefsOrNull == null) return;
    await _prefs.setBool('stories_stale', value);
  }

  // Auth Session
  static bool isLoggedIn() {
    return _prefs.getBool('is_logged_in') ?? false;
  }

  static Future<void> setLoggedIn(bool value) async {
    await _prefs.setBool('is_logged_in', value);
  }

  // Permission Request Flags
  static bool hasRequestedCamera() {
    return _prefs.getBool('has_requested_camera') ?? false;
  }

  static Future<void> setRequestedCamera() async {
    await _prefs.setBool('has_requested_camera', true);
  }

  static bool hasRequestedLocation() {
    return _prefs.getBool('has_requested_location') ?? false;
  }

  static Future<void> setRequestedLocation() async {
    await _prefs.setBool('has_requested_location', true);
  }

  // Essential Details (Example: User Data)
  static Future<void> saveUserData(String key, String value) async {
    await _prefs.setString(key, value);
  }

  static String? getUserData(String key) {
    return _prefs.getString(key);
  }

  // Vision / AR Cache
  static Future<void> cacheVisionResult(String key, String jsonValue) async {
    await _prefs.setString('vision_cache_$key', jsonValue);
    await _prefs.setInt('vision_cache_time_$key', DateTime.now().millisecondsSinceEpoch);
  }

  static String? getCachedVisionResult(String key) {
    // Optional: Add expiration check (e.g., 1 hour)
    final timestamp = _prefs.getInt('vision_cache_time_$key') ?? 0;
    final now = DateTime.now().millisecondsSinceEpoch;
    
    // If cache is older than 30 minutes, ignore it for fresh discovery
    if (now - timestamp > 1800000) return null;
    
    return _prefs.getString('vision_cache_$key');
  }

  // Favorite / Saved Places (Unified under Favorite Places)
  static final ValueNotifier<int> savedPlacesNotifier = ValueNotifier(0);
  static final ValueNotifier<int> favoritePlacesNotifier = ValueNotifier(0);

  static List<String> getFavoritePlaceJsons() {
    final favs = _prefs.getStringList('favorite_places_data') ?? [];
    final saved = _prefs.getStringList('saved_places_data') ?? [];
    final unique = <String, String>{};
    for (final s in [...favs, ...saved]) {
      try {
        final d = json.decode(s);
        final id = (d['id'] ?? d['name'])?.toString() ?? '';
        if (id.isNotEmpty && !unique.containsKey(id)) {
          unique[id] = s;
        }
      } catch (_) {}
    }
    return unique.values.toList();
  }

  static List<String> getSavedPlaceJsons() => getFavoritePlaceJsons();

  static List<Map<String, dynamic>> getFavoritePlaceMaps() {
    return getFavoritePlaceJsons().map((s) {
      try {
        return json.decode(s) as Map<String, dynamic>;
      } catch (_) {
        return <String, dynamic>{};
      }
    }).where((m) => m.isNotEmpty).toList();
  }

  static List<Map<String, dynamic>> getSavedPlaceMaps() => getFavoritePlaceMaps();

  static bool isPlaceFavorite(String placeId) {
    final List<String> current = getFavoritePlaceJsons();
    return current.any((jsonStr) {
      try {
        final data = json.decode(jsonStr);
        return data['id'] == placeId || data['name'] == placeId;
      } catch (_) {
        return false;
      }
    });
  }

  static bool isPlaceSaved(String placeId) => isPlaceFavorite(placeId);

  static Future<void> toggleFavoritePlace(Map<String, dynamic> placeData) async {
    final List<String> current = getFavoritePlaceJsons();
    final String placeId = placeData['id']?.toString() ?? placeData['name']?.toString() ?? '';
    
    int index = -1;
    for (int i = 0; i < current.length; i++) {
      try {
        final decoded = json.decode(current[i]);
        if (decoded['id'] == placeId || decoded['name'] == placeId) {
          index = i;
          break;
        }
      } catch (_) {}
    }

    if (index != -1) {
      current.removeAt(index);
    } else {
      current.add(json.encode(placeData));
    }
    await _prefs.setStringList('favorite_places_data', current);
    await _prefs.setStringList('saved_places_data', current);
    favoritePlacesNotifier.value++;
    savedPlacesNotifier.value++;

    final currentPrefs = getUserPreferences();
    currentPrefs['favorite_places'] = getFavoritePlaceMaps();
    currentPrefs['saved_places'] = getFavoritePlaceMaps();
    await saveUserPreferences(currentPrefs);

    syncFavoritesToBackend();
  }

  static Timer? _favSyncDebounce;

  /// Syncs favorite and saved places to the backend user preferences so they persist across devices.
  static void syncFavoritesToBackend() {
    _favSyncDebounce?.cancel();
    _favSyncDebounce = Timer(const Duration(milliseconds: 600), () async {
      try {
        if (!isLoggedIn()) return;
        final favorites = getFavoritePlaceMaps();
        await ApiClient.instance.put(
          ApiConstants.updatePreferences,
          data: {
            'favorite_places': favorites,
            'saved_places': favorites,
          },
        );
      } catch (e) {
        debugPrint('Syncing favorites to backend failed: $e');
      }
    });
  }

  static Future<void> toggleSavedPlace(Map<String, dynamic> placeData) async {
    await toggleFavoritePlace(placeData);
  }

  // Attractions Caching
  static Future<void> clearHybridPlacesCache() async {
    final keys = _prefs.getKeys();
    for (final key in keys) {
      if (key.startsWith('hybrid_places_v2_') || key == 'cached_attractions_list') {
        await _prefs.remove(key);
      }
    }
  }

  /// How long the cached place list may stand in for a network fetch.
  ///
  /// Without a bound this cache never expired, and MapBloc skips the network
  /// entirely whenever it holds anything and the user has not moved 1km. A thin
  /// set captured once — a failed category, a sparse first load — therefore
  /// froze permanently: Discovery kept showing those few places and could never
  /// recover on its own, because "we have something" was read as "we are done".
  static const int attractionsCacheTtlMs = 30 * 60 * 1000;

  /// [arMeta]: how the AR screen fetched [placesJson] (where, for which
  /// filter and range, whether every category came back), so it can tell
  /// whether they will do or need refreshing. Any other write, such as a
  /// clear, drops it.
  static Future<void> cacheAttractions(
    List<Map<String, dynamic>> placesJson, {
    Map<String, dynamic>? arMeta,
  }) async {
    final List<String> list = placesJson.map((p) => json.encode(p)).toList();
    await _prefs.setStringList('cached_attractions_list', list);
    await _prefs.setInt(
      'cached_attractions_time', DateTime.now().millisecondsSinceEpoch);
    if (arMeta == null) {
      await _prefs.remove(_arPlacesMetaKey);
    } else {
      await _prefs.setString(_arPlacesMetaKey, json.encode(arMeta));
    }
  }

  static const String _arPlacesMetaKey = 'cached_attractions_ar_meta';

  /// The [cacheAttractions] `arMeta` of the cached places, if AR saved them.
  static Map<String, dynamic>? getCachedAttractionsArMeta() {
    final raw = _prefs.getString(_arPlacesMetaKey);
    if (raw == null) return null;
    try {
      return json.decode(raw) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  /// Whether the cached place list is recent enough to serve instead of fetching.
  ///
  /// A cache with no recorded time is treated as stale — it predates this, so
  /// its age is unknown and one refetch is the safe reading.
  static bool isAttractionsCacheFresh() {
    final t = _prefs.getInt('cached_attractions_time') ?? 0;
    if (t == 0) return false;
    return DateTime.now().millisecondsSinceEpoch - t < attractionsCacheTtlMs;
  }

  static Future<void> mergeAndCacheAttractions(List<Map<String, dynamic>> placesJson) async {
    final existing = getCachedAttractions();
    final List<Map<String, dynamic>> merged = List.from(existing);
    for (final newItem in placesJson) {
      final newNameNorm = (newItem['name'] as String? ?? '').trim().toLowerCase();
      final newId = (newItem['id'] as String? ?? '').trim();
      final exists = merged.any((item) {
        final itemNameNorm = (item['name'] as String? ?? '').trim().toLowerCase();
        final itemId = (item['id'] as String? ?? '').trim();
        return (newNameNorm.isNotEmpty && newNameNorm == itemNameNorm) ||
               (newId.isNotEmpty && newId == itemId);
      });
      if (!exists) {
        merged.add(newItem);
      }
    }
    // Limit to 500 entries to prevent infinite growth
    if (merged.length > 500) {
      merged.removeRange(0, merged.length - 500);
    }
    await cacheAttractions(merged);
  }

  static List<Map<String, dynamic>> getCachedAttractions() {
    final List<String> list = _prefs.getStringList('cached_attractions_list') ?? [];
    return list.map((str) => json.decode(str) as Map<String, dynamic>).toList();
  }

  // Currency Caching (24 hours expiry)
  static Future<void> cacheCurrencyRates(String baseCurrency, Map<String, double> rates) async {
    await _prefs.setString('currency_cache_$baseCurrency', json.encode(rates));
    await _prefs.setInt('currency_cache_time_$baseCurrency', DateTime.now().millisecondsSinceEpoch);
  }

  static Map<String, double>? getCachedCurrencyRates(String baseCurrency) {
    final timestamp = _prefs.getInt('currency_cache_time_$baseCurrency') ?? 0;
    final now = DateTime.now().millisecondsSinceEpoch;
    
    // 24 hours in milliseconds = 24 * 60 * 60 * 1000 = 86,400,000
    if (now - timestamp > 86400000) return null;
    
    final jsonStr = _prefs.getString('currency_cache_$baseCurrency');
    if (jsonStr == null) return null;
    
    try {
      final decoded = json.decode(jsonStr) as Map<String, dynamic>;
      return decoded.map((key, value) => MapEntry(key, (value as num).toDouble()));
    } catch (_) {
      return null;
    }
  }

  // ── Explorer Points (2026-11-20) ───────────────────────────────────
  // Points and levels live on the server (ExplorerPointsService); the phone
  // keeps the last answer so the profile shows a level straight away and
  // offline. The old phone-only XP ('explorer_xp') is sent to the server once
  // as a carry-over, then removed.
  static const _explorerPointsKey = 'explorer_points_json';
  static const _explorerPointsInfoKey = 'explorer_points_info_json';
  static final ValueNotifier<int> statsNotifier = ValueNotifier(0);

  static String? getExplorerPointsJson() => _prefsOrNull?.getString(_explorerPointsKey);

  static Future<void> saveExplorerPointsJson(String jsonStr) async {
    if (_prefsOrNull == null) return;
    await _prefs.setString(_explorerPointsKey, jsonStr);
    statsNotifier.value++;
  }

  /// The public explainer (levels, how to earn): the same for every account,
  /// so it survives a sign-out.
  static String? getExplorerPointsInfoJson() => _prefsOrNull?.getString(_explorerPointsInfoKey);

  static Future<void> saveExplorerPointsInfoJson(String jsonStr) async {
    if (_prefsOrNull == null) return;
    await _prefs.setString(_explorerPointsInfoKey, jsonStr);
  }

  /// The XP this phone kept before points moved to the server, or null once
  /// it has been carried over (or there never was any).
  static int? getLegacyExplorerXp() => _prefsOrNull?.getInt('explorer_xp');

  static Future<void> clearLegacyExplorerXp() async {
    if (_prefsOrNull == null) return;
    await _prefs.remove('explorer_xp');
    await _prefs.remove('places_visited');
  }

  // ── Active In-Progress Mini Tour ───────────────────────────────────────
  static Future<void> saveActiveMiniTour(Map<String, dynamic> tourData) async {
    await _prefs.setString('active_mini_tour', json.encode(tourData));
    historyNotifier.value++;
  }

  static Map<String, dynamic>? getActiveMiniTour() {
    final str = _prefs.getString('active_mini_tour');
    if (str == null || str.isEmpty) return null;
    try {
      return json.decode(str) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  static Future<void> clearActiveMiniTour() async {
    await _prefs.remove('active_mini_tour');
    historyNotifier.value++;
  }

  // ── Mini Tour history ──────────────────────────────────────────────────
  // Completed & In-progress mini tours are kept locally and synced with backend.
  // Newest first. Each record: {id, area, places:[..], visited_count, total_places, xp, status, date(ISO)}.
  static final ValueNotifier<int> historyNotifier = ValueNotifier(0);

  static Future<void> addMiniTourHistory({
    required String area,
    required List<String> placeNames,
    required int xp,
    int? visitedCount,
    int? totalPlaces,
    String status = 'completed',
    String? date,
    String? id,
  }) async {
    final list = _prefs.getStringList('mini_tour_history') ?? [];
    final newEntry = {
      'id': id ?? 'local_${DateTime.now().millisecondsSinceEpoch}',
      'area': area,
      'places': placeNames,
      'visited_count': visitedCount ?? placeNames.length,
      'total_places': totalPlaces ?? placeNames.length,
      'xp': xp,
      'status': status,
      'date': date ?? DateTime.now().toIso8601String(),
    };
    
    int existingIndex = -1;
    if (id != null) {
      existingIndex = list.indexWhere((s) {
        try {
          final m = json.decode(s);
          return m['id'] == id;
        } catch (_) {
          return false;
        }
      });
    }
    if (existingIndex != -1) {
      list[existingIndex] = json.encode(newEntry);
    } else {
      list.insert(0, json.encode(newEntry));
    }
    await _prefs.setStringList('mini_tour_history', list);
    historyNotifier.value++;
  }

  static List<Map<String, dynamic>> getMiniTourHistory() {
    final list = _prefs.getStringList('mini_tour_history') ?? [];
    return list
        .map((s) {
          try {
            return json.decode(s) as Map<String, dynamic>;
          } catch (_) {
            return <String, dynamic>{};
          }
        })
        .where((m) => m.isNotEmpty)
        .toList();
  }

  static Future<void> cacheMiniTourHistory(List<Map<String, dynamic>> tours) async {
    await _prefs.setStringList(
      'mini_tour_history',
      tours.map((e) => json.encode(e)).toList(),
    );
  }

  // ── Odyssey list cache ─────────────────────────────────────────────────
  // Caches the raw itinerary JSON for Odysseys so Blueprints renders instantly
  // on open and survives a slow/failed network (no spinner / retry screen).
  static Future<void> cacheOdysseys(List<Map<String, dynamic>> raw) async {
    await _prefs.setStringList(
      'odysseys_cache',
      raw.map((e) => json.encode(e)).toList(),
    );
  }

  static List<Map<String, dynamic>> getCachedOdysseysRaw() {
    final list = _prefs.getStringList('odysseys_cache') ?? [];
    return list
        .map((s) {
          try {
            return json.decode(s) as Map<String, dynamic>;
          } catch (_) {
            return <String, dynamic>{};
          }
        })
        .where((m) => m.isNotEmpty)
        .toList();
  }

  // ── Discovery Engine History cache ("Where should I go today?") ─────────
  static Future<void> cacheDiscoveryHistory(List<Map<String, dynamic>> raw) async {
    if (_prefsOrNull == null) return;
    await _prefs.setStringList(
      'discovery_history_cache',
      raw.map((e) => json.encode(e)).toList(),
    );
  }

  static List<Map<String, dynamic>> getCachedDiscoveryHistory() {
    if (_prefsOrNull == null) return [];
    final list = _prefs.getStringList('discovery_history_cache') ?? [];
    return list
        .map((s) {
          try {
            return json.decode(s) as Map<String, dynamic>;
          } catch (_) {
            return <String, dynamic>{};
          }
        })
        .where((m) => m.isNotEmpty)
        .toList();
  }

  // ── Museum list cache ──────────────────────────────────────────────────
  static Future<void> cacheMuseums(List<Map<String, dynamic>> raw) async {
    await _prefs.setStringList(
      'museums_cache',
      raw.map((e) => json.encode(e)).toList(),
    );
  }

  static List<Map<String, dynamic>> getCachedMuseumsRaw() {
    final list = _prefs.getStringList('museums_cache') ?? [];
    return list
        .map((s) {
          try {
            return json.decode(s) as Map<String, dynamic>;
          } catch (_) {
            return <String, dynamic>{};
          }
        })
        .where((m) => m.isNotEmpty)
        .toList();
  }

  // ── Museum itinerary cache ─────────────────────────────────────────────
  static Future<void> cacheItinerary(
      String slug, String duration, Map<String, dynamic> raw) async {
    await _prefs.setString('itinerary_cache_${slug}_$duration', json.encode(raw));
  }

  static Map<String, dynamic>? getCachedItineraryRaw(String slug, String duration) {
    final str = _prefs.getString('itinerary_cache_${slug}_$duration');
    if (str == null) return null;
    try {
      return json.decode(str) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  // ── Notifications (bell inbox) ─────────────────────────────────────────
  // Locally-stored inbox shown by the homepage bell. Fed by FCM messages
  // (foreground + on-tap). Each record: {title, body, type, data, date, read}.
  static final ValueNotifier<int> notificationsNotifier = ValueNotifier(0);

  static Future<void> addNotification({
    required String title,
    required String body,
    String type = '',
    String? id,
    Map<String, dynamic>? data,
  }) async {
    // Re-read first: the same notification may have been written by the
    // background isolate already.
    await _prefsOrNull?.reload();
    final list = _prefs.getStringList('notifications') ?? [];
    // Dedup by message id so background + foreground + tap don't triple-add.
    if (id != null && id.isNotEmpty) {
      for (final s in list) {
        try {
          if ((json.decode(s) as Map)['id'] == id) return;
        } catch (_) {}
      }
    }
    list.insert(
      0,
      json.encode({
        'id': id ?? '',
        'title': title,
        'body': body,
        'type': type,
        'data': data ?? {},
        'date': DateTime.now().toIso8601String(),
        'read': false,
      }),
    );
    if (list.length > 50) list.removeRange(50, list.length);
    await _prefs.setStringList('notifications', list);
    notificationsNotifier.value++;
  }

  static List<Map<String, dynamic>> getNotifications() {
    final list = _prefs.getStringList('notifications') ?? [];
    return list
        .map((s) {
          try {
            return json.decode(s) as Map<String, dynamic>;
          } catch (_) {
            return <String, dynamic>{};
          }
        })
        .where((m) => m.isNotEmpty)
        .toList();
  }

  static int unreadNotifications() =>
      getNotifications().where((n) => n['read'] != true).length;

  static Future<void> markNotificationsRead() async {
    final list = getNotifications();
    for (final n in list) {
      n['read'] = true;
    }
    await _prefs.setStringList(
      'notifications',
      list.map((n) => json.encode(n)).toList(),
    );
    notificationsNotifier.value++;
  }

  static Future<void> clearNotifications() async {
    await _prefs.remove('notifications');
    notificationsNotifier.value++;
  }

  static bool areNotificationsEnabled() {
    return _prefs.getBool('notifications_enabled') ?? true;
  }

  static Future<void> setNotificationsEnabled(bool value) async {
    await _prefs.setBool('notifications_enabled', value);
  }

  // User Preferences Local Storage
  static Future<void> saveUserPreferences(Map<String, dynamic> preferences) async {
    await _prefs.setString('user_preferences_json', json.encode(preferences));
  }

  static Map<String, dynamic> getUserPreferences() {
    final str = _prefs.getString('user_preferences_json');
    if (str == null) return {};
    try {
      return json.decode(str) as Map<String, dynamic>;
    } catch (_) {
      return {};
    }
  }

  // Coordinates caching for nearby places to avoid redundant api queries
  static Future<void> saveLastFetchCoords(double lat, double lng) async {
    await _prefs.setDouble('last_fetch_lat', lat);
    await _prefs.setDouble('last_fetch_lng', lng);
  }

  static double? getLastFetchLat() {
    return _prefs.getDouble('last_fetch_lat');
  }

  static double? getLastFetchLng() {
    return _prefs.getDouble('last_fetch_lng');
  }

  static Future<void> setLastFetchLocationName(String name) async {
    await _prefs.setString('last_fetch_location_name', name);
  }

  static String? getLastFetchLocationName() {
    return _prefs.getString('last_fetch_location_name');
  }

  static Future<void> clearLastFetchCoords() async {
    await _prefs.remove('last_fetch_lat');
    await _prefs.remove('last_fetch_lng');
    await _prefs.remove('last_fetch_location_name');
  }

  // Hybrid Places Caching (Expires after 24 hours)
  static Future<void> cacheHybridPlaces(String locationName, String categoryName, List<Map<String, dynamic>> placesJson) async {
    final key = 'hybrid_places_v2_${locationName.replaceAll(' ', '_')}_$categoryName';
    await _prefs.setString(key, json.encode(placesJson));
    await _prefs.setInt('${key}_time', DateTime.now().millisecondsSinceEpoch);
  }

  static List<Map<String, dynamic>>? getCachedHybridPlaces(String locationName, String categoryName) {
    final key = 'hybrid_places_v2_${locationName.replaceAll(' ', '_')}_$categoryName';
    final timestamp = _prefs.getInt('${key}_time') ?? 0;
    final now = DateTime.now().millisecondsSinceEpoch;
    
    // 24 hours expiry (86,400,000 milliseconds)
    if (now - timestamp > 86400000) return null;
    
    final jsonStr = _prefs.getString(key);
    if (jsonStr == null) return null;
    try {
      final decoded = json.decode(jsonStr) as List<dynamic>;
      return decoded.map((e) => e as Map<String, dynamic>).toList();
    } catch (_) {
      return null;
    }
  }

  // Get all cached hybrid places for a category across all locations within 24 hours
  static List<Map<String, dynamic>> getAllCachedHybridPlacesForCategory(String categoryName) {
    final List<Map<String, dynamic>> allPlaces = [];
    final keys = _prefs.getKeys();
    for (final key in keys) {
      if (key.startsWith('hybrid_places_v2_') && key.endsWith('_$categoryName') && !key.endsWith('_time')) {
        final timestamp = _prefs.getInt('${key}_time') ?? 0;
        final now = DateTime.now().millisecondsSinceEpoch;
        
        // 24 hours expiry (86,400,000 milliseconds)
        if (now - timestamp <= 86400000) {
          final jsonStr = _prefs.getString(key);
          if (jsonStr != null) {
            try {
              final decoded = json.decode(jsonStr) as List<dynamic>;
              allPlaces.addAll(decoded.map((e) => e as Map<String, dynamic>));
            } catch (_) {}
          }
        }
      }
    }
    
    // Deduplicate by place ID to avoid duplicate results from overlapping searches
    final Map<String, Map<String, dynamic>> unique = {};
    for (final p in allPlaces) {
      final id = p['id'] as String?;
      if (id != null) {
        unique[id] = p;
      }
    }
    return unique.values.toList();
  }

  // ── District Trending Experiences Cache (48 hours expiry) ──────────
  static Future<void> cacheTrending(
    String district,
    String markdown,
    List<dynamic> placesJson,
  ) async {
    final clean = district.trim().toLowerCase().replaceAll(' ', '_');
    final key = 'trending_v1_$clean';
    final payload = {
      'markdown': markdown,
      'places': placesJson,
    };
    await _prefs.setString(key, json.encode(payload));
    await _prefs.setInt('${key}_time', DateTime.now().millisecondsSinceEpoch);
  }

  static Map<String, dynamic>? getCachedTrending(String district) {
    final clean = district.trim().toLowerCase().replaceAll(' ', '_');
    final key = 'trending_v1_$clean';
    final timestamp = _prefs.getInt('${key}_time') ?? 0;
    final now = DateTime.now().millisecondsSinceEpoch;

    // 48 hours expiry (172,800,000 milliseconds)
    if (now - timestamp > 172800000) return null;

    final jsonStr = _prefs.getString(key);
    if (jsonStr == null) return null;
    try {
      return json.decode(jsonStr) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  // ── Forum Caching (Stale-While-Revalidate disk storage) ───────────────
  static const String _forumHomeCacheKey = 'forum_home_cache_v1';
  static const String _forumCategoryPrefix = 'forum_category_v1_';
  static const String _forumTopicPrefix = 'forum_topic_v1_';

  static Future<void> cacheForumHome(Map<String, dynamic> raw) async {
    if (_prefsOrNull == null) return;
    try {
      await _prefs.setString(_forumHomeCacheKey, json.encode(raw));
    } catch (_) {}
  }

  static Map<String, dynamic>? getCachedForumHome() {
    if (_prefsOrNull == null) return null;
    final str = _prefs.getString(_forumHomeCacheKey);
    if (str == null || str.isEmpty) return null;
    try {
      return json.decode(str) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  static Future<void> cacheForumCategoryTopics(String categorySlug, List<Map<String, dynamic>> raw) async {
    if (_prefsOrNull == null) return;
    try {
      final key = '$_forumCategoryPrefix$categorySlug';
      await _prefs.setStringList(key, raw.map((e) => json.encode(e)).toList());
    } catch (_) {}
  }

  static List<Map<String, dynamic>>? getCachedForumCategoryTopics(String categorySlug) {
    if (_prefsOrNull == null) return null;
    final key = '$_forumCategoryPrefix$categorySlug';
    final list = _prefs.getStringList(key);
    if (list == null) return null;
    return list.map((s) {
      try {
        return json.decode(s) as Map<String, dynamic>;
      } catch (_) {
        return <String, dynamic>{};
      }
    }).where((m) => m.isNotEmpty).toList();
  }

  static Future<void> cacheForumTopicDetail(String topicId, Map<String, dynamic> raw) async {
    if (_prefsOrNull == null) return;
    try {
      final key = '$_forumTopicPrefix$topicId';
      await _prefs.setString(key, json.encode(raw));
    } catch (_) {}
  }

  static Map<String, dynamic>? getCachedForumTopicDetail(String topicId) {
    if (_prefsOrNull == null) return null;
    final key = '$_forumTopicPrefix$topicId';
    final str = _prefs.getString(key);
    if (str == null || str.isEmpty) return null;
    try {
      return json.decode(str) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  // ── Experiences Caching (Stale-While-Revalidate disk storage) ──────────
  // Raw API JSON, so ExperiencePackageModel stays the only parser. Lists and
  // packages each live in one bounded map: a key per package, as the forum
  // uses per topic, would grow for as long as the app is installed.
  static const String _experiencesNearbyKey = 'experiences_nearby_v1';
  static const String _experienceDetailsKey = 'experience_details_v1';
  static const String _experienceCountriesKey = 'experience_countries_v1';
  // Per account: it carries whether this traveller accepted the version, so
  // clearUserData drops it.
  static const String _experienceTermsKey = 'experience_terms_v1';
  // Per account, so dropped on sign-out.
  static const String _myExperienceRequestsKey = 'my_experience_requests_v1';
  static const int _maxCachedExperienceLists = 8;
  static const int _maxCachedExperienceDetails = 30;

  static Future<void> cacheExperiencesNearby(
      String filterKey, Map<String, dynamic> entry) async {
    await _putBounded(
        _experiencesNearbyKey, filterKey, entry, _maxCachedExperienceLists);
  }

  static Map<String, dynamic>? getCachedExperiencesNearby(String filterKey) =>
      _readJsonMap(_experiencesNearbyKey)[filterKey] as Map<String, dynamic>?;

  static Future<void> cacheExperienceDetail(
      String packageId, Map<String, dynamic> entry) async {
    await _putBounded(
        _experienceDetailsKey, packageId, entry, _maxCachedExperienceDetails);
  }

  static Map<String, dynamic>? getCachedExperienceDetail(String packageId) =>
      _readJsonMap(_experienceDetailsKey)[packageId] as Map<String, dynamic>?;

  static Future<void> removeCachedExperienceDetail(String packageId) async {
    if (_prefsOrNull == null) return;
    final map = _readJsonMap(_experienceDetailsKey);
    if (map.remove(packageId) == null) return;
    await _prefs.setString(_experienceDetailsKey, json.encode(map));
  }

  /// The whole `/experiences/countries` response: the list and the browse mode.
  /// The traveller's My requests list, so it opens at once and offline.
  static Future<void> cacheMyExperienceRequests(List<Map<String, dynamic>> raw) async {
    if (_prefsOrNull == null) return;
    try {
      await _prefs.setString(_myExperienceRequestsKey, json.encode(raw));
    } catch (_) {}
  }

  static List<Map<String, dynamic>>? getCachedMyExperienceRequests() {
    if (_prefsOrNull == null) return null;
    final str = _prefs.getString(_myExperienceRequestsKey);
    if (str == null || str.isEmpty) return null;
    try {
      return (json.decode(str) as List).whereType<Map<String, dynamic>>().toList();
    } catch (_) {
      return null;
    }
  }

  /// The `/legal/experience_customer` response, including `accepted`.
  static Future<void> cacheExperienceTerms(Map<String, dynamic> raw) async {
    if (_prefsOrNull == null) return;
    try {
      await _prefs.setString(_experienceTermsKey, json.encode(raw));
    } catch (_) {}
  }

  static Map<String, dynamic>? getCachedExperienceTerms() {
    final map = _readJsonMap(_experienceTermsKey);
    return map.isEmpty ? null : map;
  }

  /// After a request goes through: the saved terms, if they are the version
  /// just sent, now count as accepted, so the next sheet shows the one-line
  /// reminder even before the terms are refetched.
  static Future<void> markExperienceTermsAccepted(int version) async {
    final saved = getCachedExperienceTerms();
    if (saved == null || saved['version'] != version) return;
    await cacheExperienceTerms({...saved, 'accepted': true});
  }

  static Future<void> cacheExperienceCountries(Map<String, dynamic> raw) async {
    if (_prefsOrNull == null) return;
    try {
      await _prefs.setString(_experienceCountriesKey, json.encode(raw));
    } catch (_) {}
  }

  static Map<String, dynamic>? getCachedExperienceCountries() {
    if (_prefsOrNull == null) return null;
    final str = _prefs.getString(_experienceCountriesKey);
    if (str == null || str.isEmpty) return null;
    try {
      return json.decode(str) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  // ── Vendor portal (the businesses a traveller manages) ─────────────────
  // Raw partner-API answers, so the vendor screens open at once and offline,
  // like My requests. One entry per business, a part per answer ('stats',
  // 'packages', 'profile', ...), at most a few businesses. Per account, so
  // dropped on sign-out.
  static const String _vendorAccessKey = 'vendor_access_v1';
  static const String _vendorPortalKey = 'vendor_portal_v1';
  static const int _maxCachedVendors = 4;

  /// The `/partner/app/access` list, for the Vendor portal button.
  static Future<void> cacheVendorAccess(List<Map<String, dynamic>> raw) async {
    if (_prefsOrNull == null) return;
    try {
      await _prefs.setString(_vendorAccessKey, json.encode(raw));
    } catch (_) {}
  }

  static List<Map<String, dynamic>>? getCachedVendorAccess() {
    if (_prefsOrNull == null) return null;
    final str = _prefs.getString(_vendorAccessKey);
    if (str == null || str.isEmpty) return null;
    try {
      return (json.decode(str) as List).whereType<Map<String, dynamic>>().toList();
    } catch (_) {
      return null;
    }
  }

  static Future<void> cacheVendorData(
      String vendorId, String part, Map<String, dynamic> raw) async {
    final entry = Map<String, dynamic>.from(
        _readJsonMap(_vendorPortalKey)[vendorId] as Map? ?? const {});
    entry[part] = raw;
    await _putBounded(_vendorPortalKey, vendorId, entry, _maxCachedVendors);
  }

  static Map<String, dynamic>? getCachedVendorData(String vendorId, String part) {
    final entry = _readJsonMap(_vendorPortalKey)[vendorId];
    if (entry is! Map<String, dynamic>) return null;
    final value = entry[part];
    return value is Map<String, dynamic> ? value : null;
  }

  /// Drops everything kept for a business (access to it was taken away).
  static Future<void> removeCachedVendor(String vendorId) async {
    if (_prefsOrNull == null) return;
    final map = _readJsonMap(_vendorPortalKey);
    if (map.remove(vendorId) == null) return;
    await _prefs.setString(_vendorPortalKey, json.encode(map));
  }

  // ── Trip Split (Trip Wallet) ───────────────────────────────────────────
  // Raw `/trip-wallet` answers, so the trip list and each trip open at once
  // and offline, like the vendor portal. Every change answers with the whole
  // trip, which is kept as that trip's copy. A trip holds all its expenses,
  // so only the few last opened are kept. Per account, so dropped on sign-out.
  static const String _tripWalletTripsKey = 'trip_wallet_trips_v1';
  static const String _tripWalletTripKey = 'trip_wallet_trip_v1';
  static const int _maxCachedWalletTrips = 10;

  /// The `/trip-wallet/trips` answer: `{"trips": [...]}`.
  static Future<void> cacheTripWalletTrips(Map<String, dynamic> raw) async {
    if (_prefsOrNull == null) return;
    try {
      await _prefs.setString(_tripWalletTripsKey, json.encode(raw));
    } catch (_) {}
  }

  static Map<String, dynamic>? getCachedTripWalletTrips() {
    final map = _readJsonMap(_tripWalletTripsKey);
    return map.isEmpty ? null : map;
  }

  static Future<void> cacheTripWalletTrip(String tripId, Map<String, dynamic> raw) =>
      _putBounded(_tripWalletTripKey, tripId, raw, _maxCachedWalletTrips);

  static Map<String, dynamic>? getCachedTripWalletTrip(String tripId) {
    final value = _readJsonMap(_tripWalletTripKey)[tripId];
    return value is Map<String, dynamic> ? value : null;
  }

  /// Drops a trip's copy: it was deleted, or the traveller left or was removed.
  static Future<void> removeCachedTripWalletTrip(String tripId) async {
    if (_prefsOrNull == null) return;
    final map = _readJsonMap(_tripWalletTripKey);
    if (map.remove(tripId) == null) return;
    await _prefs.setString(_tripWalletTripKey, json.encode(map));
  }

  static Map<String, dynamic> _readJsonMap(String key) {
    if (_prefsOrNull == null) return {};
    final str = _prefs.getString(key);
    if (str == null || str.isEmpty) return {};
    try {
      return json.decode(str) as Map<String, dynamic>;
    } catch (_) {
      return {};
    }
  }

  /// Writes [value] under [entryKey] as the newest entry, dropping the oldest
  /// once the map holds more than [max]. Decoded JSON keeps insertion order,
  /// so the first key is always the least recently written.
  static Future<void> _putBounded(String key, String entryKey,
      Map<String, dynamic> value, int max) async {
    if (_prefsOrNull == null) return;
    try {
      final map = _readJsonMap(key)..remove(entryKey);
      map[entryKey] = value;
      while (map.length > max) {
        map.remove(map.keys.first);
      }
      await _prefs.setString(key, json.encode(map));
    } catch (_) {}
  }

  static Future<void> clearAll() async {
    await _prefs.clear();
  }
}

