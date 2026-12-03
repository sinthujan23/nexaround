import 'dart:math';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:shimmer/shimmer.dart';
import 'package:nexaround_app/app/theme/app_colors.dart';
import 'package:nexaround_app/core/constants/api_constants.dart';
import 'package:nexaround_app/core/constants/place_bands.dart';
import 'package:nexaround_app/core/utils/place_sections.dart';
import 'package:nexaround_app/features/feedback/presentation/widgets/tell_us_button.dart';
import 'package:nexaround_app/features/nearbuzz/data/nearbuzz_service.dart';
import 'package:nexaround_app/features/nearbuzz/presentation/nearbuzz_home_card.dart';
import 'package:nexaround_app/features/nearbuzz/presentation/nearbuzz_header_button.dart';
import 'package:nexaround_app/core/network/api_client.dart';
import 'package:nexaround_app/core/widgets/glass_card.dart';
import 'package:nexaround_app/features/attractions/presentation/pages/attraction_detail_page.dart';
import 'package:nexaround_app/features/attractions/data/models/attraction_model.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:nexaround_app/features/manual_mode/presentation/bloc/map_bloc.dart';
import 'package:nexaround_app/features/manual_mode/presentation/bloc/map_state.dart';
import 'package:nexaround_app/features/manual_mode/presentation/bloc/map_event.dart';
import 'package:nexaround_app/features/attractions/domain/entities/attraction.dart';
import 'package:nexaround_app/features/attractions/presentation/widgets/place_rating.dart';
import 'package:nexaround_app/features/attractions/domain/place_score.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:nexaround_app/core/utils/place_image_helper.dart';
import 'package:geolocator/geolocator.dart' as geo;
import 'package:nexaround_app/features/planning/presentation/pages/odyssey_planner_page.dart';
import 'package:nexaround_app/features/planning/presentation/widgets/hub_tile.dart';
import 'package:nexaround_app/features/trip_wallet/presentation/pages/trip_wallet_page.dart';
import 'package:nexaround_app/features/trip_wallet/presentation/widgets/trip_wallet_widgets.dart' show TripSplitTagline;
import 'package:nexaround_app/features/mini_tour/presentation/widgets/mini_tour_launcher.dart';
import 'package:nexaround_app/core/services/google_places_service.dart';
import 'package:nexaround_app/core/services/currency_service.dart';
import 'package:nexaround_app/core/services/cache_service.dart';
import 'package:nexaround_app/core/services/discovery_history_service.dart';
import 'package:nexaround_app/core/constants/countries.dart';
import 'package:nexaround_app/features/notifications/presentation/pages/notifications_page.dart';
import 'package:nexaround_app/features/auth/presentation/bloc/auth_bloc.dart';
import 'package:nexaround_app/features/auth/presentation/bloc/auth_state.dart';
import 'package:nexaround_app/features/living_map/presentation/pages/smart_tourism_map_page.dart';
import 'package:nexaround_app/features/living_map/presentation/pages/explore_pin_page.dart';
import 'package:nexaround_app/features/ar_mode/presentation/pages/ar_camera_page.dart';
import 'package:nexaround_app/features/food_radar/presentation/pages/discover_page.dart';
import 'package:nexaround_app/core/services/permission_service.dart';
import 'dart:async';
import 'dart:convert';
import 'package:nexaround_app/core/services/gemini_service.dart';
import 'package:nexaround_app/features/auth/presentation/pages/home_page.dart';
import 'package:intl/intl.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:nexaround_app/features/travel_stories/data/models/travel_story.dart';
import 'package:nexaround_app/features/travel_stories/data/datasources/travel_stories_service.dart';
import 'package:nexaround_app/features/travel_stories/presentation/widgets/travel_story_card.dart';
import 'package:nexaround_app/features/travel_stories/presentation/widgets/post_story_sheet.dart';
import 'package:nexaround_app/features/travel_stories/presentation/widgets/stories_comments_dialog.dart';
import 'package:nexaround_app/features/travel_stories/presentation/pages/travel_stories_page.dart';
import 'package:nexaround_app/features/travel_stories/presentation/pages/explore_stories_page.dart';
import 'package:nexaround_app/features/travel_stories/presentation/widgets/explore_stories_card.dart';
import 'package:nexaround_app/features/travel_stories/presentation/pages/travel_journal_page.dart';
import 'package:nexaround_app/features/living_map/presentation/widgets/location_search_modal.dart';
import 'package:nexaround_app/features/living_map/presentation/widgets/animated_neva_banner.dart';
import 'package:nexaround_app/features/living_map/presentation/widgets/discovery_engine_sheet.dart';
import 'package:nexaround_app/features/planning/presentation/pages/museums_list_page.dart';
import 'package:nexaround_app/features/planning/presentation/pages/my_odysseys_page.dart';
import 'package:nexaround_app/features/forum/presentation/pages/forum_home_page.dart';
import 'package:nexaround_app/core/services/avatar_service.dart';
import 'package:nexaround_app/core/services/plan_service.dart';
import 'package:nexaround_app/features/plans/presentation/widgets/plan_widgets.dart';
import 'package:nexaround_app/core/services/feature_tracker.dart';

class _LocalEvent {
  final String title;
  final String time;
  final bool isOngoing;
  _LocalEvent({required this.title, required this.time, this.isOngoing = true});
}

class LivingMapPage extends StatefulWidget {
  final bool isActive;
  const LivingMapPage({super.key, this.isActive = true});

  /// Bumped by the bottom bar when Home is tapped while already on Home:
  /// back to the top, the first story, and the latest stories.
  static final ValueNotifier<int> homeTabReselected = ValueNotifier(0);

  @override
  State<LivingMapPage> createState() => _LivingMapPageState();
}

class _LivingMapPageState extends State<LivingMapPage>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  late AnimationController _pulseController;
  late AnimationController _globeController;
  late List<_SpotlightPoint3D> _globePoints;
  late List<_SpotlightPoint3D> _globePlacePoints;
  bool _showProximityAlert = false;
  String _selectedCategory = 'All';
  double? _userLatitude;
  double? _userLongitude;
  double? _lastFetchedLatitude;
  double? _lastFetchedLongitude;
  StreamSubscription<geo.Position>? _positionSubscription;
  bool _isLocationOverridden = false;

  // We'll use the state data instead of these dummy lists

  String _currentLocationName = 'Locating...';
  List<AttractionEntity>? _miniTourPlaces;
  bool _loadingMiniTour = false;
  bool _isPreFetching = false;

  String? _currentDistrict;
  String? _lastFetchedDistrict;
  List<AttractionEntity> _geminiTrendingPlaces = [];
  bool _loadingGeminiTrending = false;
  List<TravelStory> _travelStories = [];
  // The TravelByte the shuffle button put on the front card (see
  // _shownTravelByte), and the ones it has still to show this round.
  String? _shownTravelByteId;
  List<String> _travelBytesToShuffle = [];
  final _shuffleRandom = Random();
  // The TravelByte in the Explore card's collage, picked at random.
  String? _collageTravelByteId;
  bool _isFetchingRouteDistances = false;
  Set<String> _routeDistanceFetchedIds = {};

  String? _geminiTrendingMarkdown;
  final Map<String, Map<String, String>> _parsedAiDetails = {};
  List<AiExperience> _aiExperiences = [];
  final Map<String, String> _unresolvedPhotos = {};
  String? _geminiError;
  final Map<String, double> _routeDistanceCache = {};

  @override
  void initState() {
    super.initState();
    _loadTravelStories();
    TravelStoriesService.feedChanged.addListener(_onStoriesFeedChanged);
    LivingMapPage.homeTabReselected.addListener(_onHomeReselected);
    // Cache is deliberately left alone here: a repeat visit to the same area
    // should paint instantly from what's already saved while MapBloc's own
    // distance/staleness check (see _onFetchNearbyAttractions) decides
    // whether a fresh fetch is actually needed, instead of every screen open
    // being forced into a cold fetch regardless of the last one.
    WidgetsBinding.instance.addObserver(this);
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1500),
    )..repeat(reverse: true);

    _globeController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 16),
    )..repeat();
    _globePoints = _generateWorldMapPoints();
    // Notable cities/places highlighted as yellow pins on the globe
    _globePlacePoints = [
      _SpotlightPoint3D(40.7, -74.0), // New York
      _SpotlightPoint3D(51.5, -0.1), // London
      _SpotlightPoint3D(35.7, 139.7), // Tokyo
      _SpotlightPoint3D(48.9, 2.3), // Paris
      _SpotlightPoint3D(-33.9, 151.2), // Sydney
      _SpotlightPoint3D(25.2, 55.3), // Dubai
      _SpotlightPoint3D(-22.9, -43.2), // Rio de Janeiro
      _SpotlightPoint3D(-33.9, 18.4), // Cape Town
      _SpotlightPoint3D(19.1, 72.9), // Mumbai
      _SpotlightPoint3D(1.3, 103.8), // Singapore
      _SpotlightPoint3D(41.9, 12.5), // Rome
      _SpotlightPoint3D(30.0, 31.2), // Cairo
    ];

    _checkLocationAndInit();
  }

  List<_SpotlightPoint3D> _generateWorldMapPoints() {
    final List<_SpotlightPoint3D> points = [];
    final random = Random(42); // Seeded for consistency

    void addLandmass(
      double minLat,
      double maxLat,
      double minLng,
      double maxLng,
      int count,
    ) {
      for (int i = 0; i < count; i++) {
        final lat = minLat + random.nextDouble() * (maxLat - minLat);
        final lng = minLng + random.nextDouble() * (maxLng - minLng);
        points.add(_SpotlightPoint3D(lat, lng));
      }
    }

    // North America
    addLandmass(20, 70, -160, -60, 90);
    // South America
    addLandmass(-55, 10, -80, -40, 70);
    // Africa
    addLandmass(-30, 30, -15, 45, 90);
    // Europe & Asia
    addLandmass(10, 75, 0, 140, 180);
    // Australia
    addLandmass(-38, -12, 113, 150, 40);
    // Antarctica
    addLandmass(-85, -75, -180, 180, 50);
    // Greenland
    addLandmass(60, 80, -70, -20, 20);

    return points;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    TravelStoriesService.feedChanged.removeListener(_onStoriesFeedChanged);
    LivingMapPage.homeTabReselected.removeListener(_onHomeReselected);
    _homeScroll.dispose();
    _storiesScroll.dispose();
    _storiesChanged.dispose();
    _pulseController.dispose();
    _globeController.dispose();
    _positionSubscription?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Really in the background: another app, or the phone locked. Not
    // "inactive", which is the notification shade or a system dialog.
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      _backgroundedAt ??= DateTime.now();
    }
    // Re-check location when app resumes (user may have enabled it in settings)
    if (state == AppLifecycleState.resumed) {
      _checkLocationAndInit();
      _reloadStoriesOnReturn();
    }
  }

  // When the app last went to the background, for _reloadStoriesOnReturn.
  DateTime? _backgroundedAt;

  // The home page, and the Travel Stories row across it.
  final ScrollController _homeScroll = ScrollController();

  final ScrollController _storiesScroll = ScrollController();

  /// Fires when [_travelStories] changes, for an open Explore page.
  final ValueNotifier<int> _storiesChanged = ValueNotifier(0);

  /// Home tapped again: the top of the page and the first story at once,
  /// then the latest stories (as a pull-to-refresh).
  void _onHomeReselected() {
    if (_homeScroll.hasClients) {
      _homeScroll.animateTo(0,
          duration: const Duration(milliseconds: 450), curve: Curves.easeOutCubic);
    }
    _showFirstStory();
    _pullToRefresh();
  }

  /// Slides the Travel Stories row back to its first story, once the row
  /// has been rebuilt with whatever just loaded.
  void _showFirstStory() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_storiesScroll.hasClients && _storiesScroll.offset > 0) {
        _storiesScroll.animateTo(0,
            duration: const Duration(milliseconds: 400), curve: Curves.easeOutCubic);
      }
    });
  }

  /// Back in the app: reload the stories if a silent push said they changed
  /// while it was away, or if it was away long enough that one may have been
  /// held back (TravelStoriesService.awayBeforeReload).
  Future<void> _reloadStoriesOnReturn() async {
    final backgroundedAt = _backgroundedAt;
    _backgroundedAt = null;
    // The flag was written by the background isolate: read it from disk.
    await CacheService.reload();
    final stale = CacheService.storiesStale();
    if (stale) await CacheService.setStoriesStale(false);
    if (TravelStoriesService.shouldReloadOnReturn(
      backgroundedAt: backgroundedAt,
      now: DateTime.now(),
      stale: stale,
    )) {
      _loadTravelStories(toFirst: true);
    }
  }

  /// A silent push arrived with the app open.
  void _onStoriesFeedChanged() => _loadTravelStories(toFirst: true);

  Future<void> _checkLocationAndInit() async {
    // Check location permission first (critical for iOS)
    final permissionGranted = await PermissionService.isLocationGranted();
    if (!permissionGranted) {
      // Request permission if not granted
      await PermissionService.requestLocationPermission();
    }

    // Then check if location service (GPS) is on
    final serviceEnabled = await geo.Geolocator.isLocationServiceEnabled();

    if (serviceEnabled && _positionSubscription == null) {
      _fetchInitialData();
      _startLocationTracking();
    }
  }

  void _startLocationTracking() {
    _positionSubscription =
        geo.Geolocator.getPositionStream(
          locationSettings: const geo.LocationSettings(
            accuracy: geo.LocationAccuracy.high,
            distanceFilter: 100,
          ),
        ).listen((position) async {
          if (_isLocationOverridden) return;

          // ── 500m Distance-Threshold Throttling (Smart Geofencing) ──
          // If the user moves less than 500m, update the live blue dot only.
          // Do NOT send any network, reverse-geocode, or place requests!
          if (_lastFetchedLatitude != null && _lastFetchedLongitude != null) {
            final distM = geo.Geolocator.distanceBetween(
              _lastFetchedLatitude!,
              _lastFetchedLongitude!,
              position.latitude,
              position.longitude,
            );
            if (distM < 500) {
              if (mounted) {
                setState(() {
                  _userLatitude = position.latitude;
                  _userLongitude = position.longitude;
                });
              }
              return;
            }
          }

          _lastFetchedLatitude = position.latitude;
          _lastFetchedLongitude = position.longitude;

          if (!mounted) return;

          // Fetch new places for the new neighborhood immediately (Redis >
          // DB > Google) — don't wait on reverse-geocoding, which only
          // produces a display label and isn't needed by these fetches.
          setState(() {
            _userLatitude = position.latitude;
            _userLongitude = position.longitude;
          });

          context.read<MapBloc>().add(
            FetchNearbyAttractions(
              latitude: position.latitude,
              longitude: position.longitude,
              categoryName: _selectedCategory == 'All' ? null : _selectedCategory,
            ),
          );

          _fetchMiniTourPlaces(position.latitude, position.longitude);
          _preFetchArPlaces(position.latitude, position.longitude);
          _fetchBandedSections(position.latitude, position.longitude);
          _refreshNearbyStoriesIfMoved();

          GooglePlacesService.reverseGeocodeDetailed(
            position.latitude,
            position.longitude,
          ).then((details) {
            if (!mounted) return;
            final locationName = details['location_name'] ?? 'Nearby';
            final district = details['district'] ?? 'Nearby';
            setState(() {
              _currentLocationName = locationName;
              _currentDistrict = district;
            });
            CacheService.setLastFetchLocationName(locationName);
          }).catchError((e) {
            debugPrint('Reverse geocode failed: $e');
          });
        });
  }

  bool _isTrendingSpot(AttractionEntity place) {
    final name = place.name.toLowerCase();
    final tags = place.tags.map((t) => t.toLowerCase()).toList();

    // Exclude utility keywords in the name
    final utilityKeywords = [
      'pharmacy',
      'hospital',
      'clinic',
      'medical',
      'doctor',
      'dentist',
      'bank',
      'atm',
      'office',
      'school',
      'college',
      'university',
      'class',
      'gas station',
      'petrol',
      'fuel',
      'garage',
      'repair',
      'grocery',
      'supermarket',
      'mart',
      'store',
      'shop',
      'hardware',
      'laundry',
      'residential',
      'apartment',
      'flat',
      'villa',
      'complex',
      'house',
    ];

    for (final kw in utilityKeywords) {
      if (name.contains(kw)) return false;
    }

    // Exclude official Google Places types/tags
    final utilityTags = [
      'pharmacy',
      'hospital',
      'doctor',
      'dentist',
      'bank',
      'atm',
      'school',
      'university',
      'gas_station',
      'grocery_or_supermarket',
      'supermarket',
      'store',
      'local_government_office',
      'general_contractor',
      'physiotherapist',
      'real_estate_agency',
    ];

    if (tags.any((t) => utilityTags.contains(t))) return false;

    return true;
  }

  Future<void> _fetchGeminiTrending(
    String district,
    double lat,
    double lng,
  ) async {
    // Gemini trending is now disabled on the map screen in favor of
    // the Database/Redis Discover method.
    return;
  }

  void _resolveUnresolvedCardPhotos() {
    // Unresolved photo search loop disabled to eliminate legacy findplacefromtext calls
  }

  Future<void> _searchPhotoForUnresolved(String name) async {
    // Disabled to prevent legacy Google Places API charges
  }

  bool _shareSignificantWords(String name1, String name2) {
    final stopWords = {
      'and',
      'the',
      'of',
      'in',
      'at',
      'with',
      'for',
      'a',
      'an',
      '&',
      'to',
      'or',
      'on',
      'by',
      'harbor',
      'harbour',
    };
    final words1 = name1
        .split(RegExp(r'\s+'))
        .map((w) => w.replaceAll(RegExp(r'[^\w]'), ''))
        .where((w) => w.length > 2 && !stopWords.contains(w))
        .toSet();
    final words2 = name2
        .split(RegExp(r'\s+'))
        .map((w) => w.replaceAll(RegExp(r'[^\w]'), ''))
        .where((w) => w.length > 2 && !stopWords.contains(w))
        .toSet();

    final intersection = words1.intersection(words2);
    if (intersection.isNotEmpty) {
      if (intersection.length >= 2) return true;
      if (words1.length == 1 || words2.length == 1) return true;
    }
    return false;
  }

  void _parseMarkdownDetails(String markdown) {
    _parsedAiDetails.clear();
    _aiExperiences.clear();

    // Robust split: handle ### , ## , and ** headings from Gemini
    final headerPattern = RegExp(r'#{2,3}\s+');
    final segments = markdown.split(headerPattern);
    if (segments.length <= 1) {
      // Fallback: try splitting on bold markers (**Name**)
      final boldPattern = RegExp(r'\*\*([^*]+)\*\*');
      final boldMatches = boldPattern.allMatches(markdown).toList();
      if (boldMatches.length >= 3) {
        // Reconstruct segments from bold headers
        final reconstructed = <String>[];
        for (int i = 0; i < boldMatches.length; i++) {
          final end = i + 1 < boldMatches.length
              ? boldMatches[i + 1].start
              : markdown.length;
          final name = boldMatches[i].group(1) ?? '';
          final body = markdown.substring(boldMatches[i].end, end);
          reconstructed.add('$name\n$body');
        }
        _parseSegments(reconstructed, markdown);
        return;
      }
      return;
    }
    _parseSegments(segments.sublist(1), markdown);
  }

  void _parseSegments(List<String> segments, String markdown) {

    final hiddenGemsIndex = markdown.toLowerCase().indexOf('hidden gem');

    for (int i = 0; i < segments.length; i++) {
      final segment = segments[i].trim();
      if (segment.isEmpty) continue;

      // Try to find the original position in the full markdown
      final segmentIndex = markdown.indexOf(segment.substring(0, segment.length.clamp(0, 30)));
      final isGem = hiddenGemsIndex != -1 && segmentIndex > hiddenGemsIndex;

      final lines = segment.split('\n');
      var rawName = lines[0].trim();
      if (rawName.startsWith('[') && rawName.endsWith(']')) {
        rawName = rawName.substring(1, rawName.length - 1).trim();
      } else if (rawName.startsWith('[') && rawName.contains(']')) {
        final closingBracket = rawName.indexOf(']');
        rawName = rawName.substring(1, closingBracket).trim();
      }

      final lowerName = rawName.toLowerCase().trim();
      if (lowerName.contains("why it's worth leaving home for") ||
          lowerName.contains("why locals love it") ||
          lowerName.contains("why you'll love it") ||
          lowerName.contains("event or experience name") ||
          lowerName.contains("hidden gem name")) {
        continue;
      }

      final Map<String, String> details = {};
      String currentKey = '';
      StringBuffer currentValue = StringBuffer();

      for (int j = 1; j < lines.length; j++) {
        final line = lines[j].trim();
        if (line.isEmpty) continue;
        if (line.startsWith('---')) continue;

        final lowerLine = line.toLowerCase();
        if (lowerLine.startsWith("why you'll love it:") ||
            lowerLine.startsWith("why locals love it:")) {
          if (currentKey.isNotEmpty)
            details[currentKey] = currentValue.toString().trim();
          currentKey = 'why';
          currentValue = StringBuffer()
            ..write(line.substring(line.indexOf(':') + 1).trim());
        } else if (lowerLine.startsWith("distance:")) {
          if (currentKey.isNotEmpty)
            details[currentKey] = currentValue.toString().trim();
          currentKey = 'distance';
          currentValue = StringBuffer()
            ..write(line.substring(line.indexOf(':') + 1).trim());
        } else if (lowerLine.startsWith("travel time:")) {
          if (currentKey.isNotEmpty)
            details[currentKey] = currentValue.toString().trim();
          currentKey = 'travelTime';
          currentValue = StringBuffer()
            ..write(line.substring(line.indexOf(':') + 1).trim());
        } else if (lowerLine.startsWith("when:")) {
          if (currentKey.isNotEmpty)
            details[currentKey] = currentValue.toString().trim();
          currentKey = 'when';
          currentValue = StringBuffer()
            ..write(line.substring(line.indexOf(':') + 1).trim());
        } else if (lowerLine.startsWith("cost:")) {
          if (currentKey.isNotEmpty)
            details[currentKey] = currentValue.toString().trim();
          currentKey = 'cost';
          currentValue = StringBuffer()
            ..write(line.substring(line.indexOf(':') + 1).trim());
        } else if (lowerLine.startsWith("best for:")) {
          if (currentKey.isNotEmpty)
            details[currentKey] = currentValue.toString().trim();
          currentKey = 'bestFor';
          currentValue = StringBuffer()
            ..write(line.substring(line.indexOf(':') + 1).trim());
        } else if (lowerLine.startsWith("confidence score:")) {
          if (currentKey.isNotEmpty)
            details[currentKey] = currentValue.toString().trim();
          currentKey = 'confidence';
          final rawVal = line.substring(line.indexOf(':') + 1).trim();
          final cleanVal = rawVal
              .split(RegExp(r'\s*\-\s*'))
              .first
              .replaceAll(RegExp(r'[\s\-]+$'), '')
              .trim();
          currentValue = StringBuffer()..write(cleanVal);
        } else {
          if (currentKey.isNotEmpty) {
            currentValue.write(' ' + line);
          }
        }
      }
      if (currentKey.isNotEmpty) {
        details[currentKey] = currentValue.toString().trim();
      }

      _parsedAiDetails[lowerName] = details;
      _aiExperiences.add(
        AiExperience(
          name: rawName,
          type: isGem ? 'gem' : 'event',
          why: details['why'] ?? '',
          distance: details['distance'] ?? '',
          travelTime: details['travelTime'] ?? '',
          when: details['when'] ?? '',
          cost: details['cost'] ?? '',
          bestFor: details['bestFor'] ?? '',
          confidence: details['confidence'] ?? '',
        ),
      );
    }
    _resolveUnresolvedCardPhotos();
  }

  Future<void> _fetchInitialData() async {
    try {
      // Permissions already granted by HomePage
      final position = await PermissionService.getSafePosition();
      if (position == null) {
        _useFallbackLocation();
        return;
      }

      _lastFetchedLatitude = position.latitude;
      _lastFetchedLongitude = position.longitude;

      if (!mounted) return;

      // Dispatch place fetches immediately on the raw GPS fix — do not wait
      // on reverse-geocoding first. The address label it produces is
      // display-only and isn't needed by any of these fetches, so blocking
      // them behind it was a pure, avoidable network hop on every load.
      setState(() {
        _userLatitude = position.latitude;
        _userLongitude = position.longitude;
      });

      // Load places cleanly from Database & Cache (0 Gemini cost)
      context.read<MapBloc>().add(
        FetchNearbyAttractions(
          latitude: position.latitude,
          longitude: position.longitude,
        ),
      );
      context.read<MapBloc>().add(const FetchCategories());
      _fetchMiniTourPlaces(position.latitude, position.longitude);
      _preFetchArPlaces(position.latitude, position.longitude);
      _fetchBandedSections(position.latitude, position.longitude);
      _refreshNearbyStoriesIfMoved();

      // Reverse geocode in parallel, purely for the human-readable address
      // label — updates the UI whenever it resolves, without gating places.
      GooglePlacesService.reverseGeocodeDetailed(
        position.latitude,
        position.longitude,
      ).then((details) {
        if (!mounted) return;
        final locationName = details['location_name'] ?? 'Nearby';
        final district = details['district'] ?? 'Nearby';
        setState(() {
          _currentLocationName = locationName;
          _currentDistrict = district;
        });
        CacheService.setLastFetchLocationName(locationName);
      }).catchError((e) {
        debugPrint('Reverse geocode failed: $e');
      });
    } catch (e) {
      debugPrint('Error fetching location: $e');
      _useFallbackLocation();
    }
  }

  /// No live fix available. Fall back to the last place we actually saw the
  /// user — never to a hardcoded city.
  ///
  /// This used to pin the user to Colombo (6.9271, 79.8612) and, worse, tell
  /// them so: it set the location label to "Colombo, Sri Lanka" and fetched
  /// Colombo attractions. For anyone outside Sri Lanka that turned "we don't
  /// know where you are" into a confident wrong answer that looked like a
  /// working screen. When we have no last-known position either, the honest
  /// outcome is to say "Location unavailable" and let the user pick a place
  /// from the location pill; Android's own dialog offers to switch location on.
  void _useFallbackLocation() {
    if (!mounted) return;

    final double? lastLat = CacheService.getLastFetchLat();
    final double? lastLng = CacheService.getLastFetchLng();

    if (lastLat == null || lastLng == null) {
      setState(() {
        _currentLocationName = 'Location unavailable';
        _currentDistrict = '';
      });
      return;
    }

    _lastFetchedLatitude = lastLat;
    _lastFetchedLongitude = lastLng;

    setState(() {
      _currentLocationName =
          CacheService.getLastFetchLocationName() ?? 'Nearby';
      _currentDistrict = '';
      _userLatitude = lastLat;
      _userLongitude = lastLng;
    });

    // Fetch data for the last known area from Database & Cache (0 Gemini cost)
    context.read<MapBloc>().add(
      FetchNearbyAttractions(
        latitude: lastLat,
        longitude: lastLng,
      ),
    );
    context.read<MapBloc>().add(const FetchCategories());
    _fetchMiniTourPlaces(lastLat, lastLng);
    _preFetchArPlaces(lastLat, lastLng);
    _fetchBandedSections(lastLat, lastLng);
    _refreshNearbyStoriesIfMoved();
  }

  Future<void> _forceRefreshAroundYou() async {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Refreshing places around you...')),
    );
    await CacheService.clearHybridPlacesCache();
    GooglePlacesService.clearErrors();
    await _fetchInitialData();
  }

  Widget _buildAroundYouRefreshButton() {
    return GestureDetector(
      onTap: () {
        final homeState = context.findAncestorStateOfType<HomePageState>();
        if (homeState != null) {
          // switchToDiscover()'s default is index 0, which is the Experiences
          // marketplace now. This entry point is the Around You refresh, which
          // is about places — so name the tab rather than inherit the default.
          homeState.switchToDiscover(initialTab: DiscoverPage.tabIndexFor('POI'));
        } else {
          _showDiscoveryEngineSheet(context);
        }
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: AppColors.glassWhite,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppColors.glassBorder),
        ),
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'More',
              style: TextStyle(
                color: AppColors.brandGreen,
                fontWeight: FontWeight.w600,
                fontSize: 13,
              ),
            ),
            SizedBox(width: 4),
            Icon(Icons.chevron_right_rounded, color: AppColors.brandGreen, size: 16),
          ],
        ),
      ),
    );
  }

  /// Load the six Around You / Discovery sections, banded by distance.
  ///
  /// Runs alongside [FetchNearbyAttractions] rather than replacing it: that
  /// query feeds the map and its markers and wants everything nearby, while the
  /// sections want a handful of places spread deliberately across distance.
  /// Distance that counts as "somewhere else" for the banded sections.
  static const double _bandedRelocationM = 1000.0;

  double? _lastBandedLat;
  double? _lastBandedLng;

  /// Sections rendered above the fold, fetched the moment the screen opens.
  ///
  /// The other four are requested as their cards scroll into view. Opening the
  /// screen used to ask for all six, and on a cold tile each costs up to three
  /// Google calls — eighteen before the user had scrolled anywhere. These two
  /// are what the first screenful actually shows.
  static const List<String> _aboveTheFoldSections = ['Food & Drink', 'POI'];

  void _fetchBandedSections(
    double lat,
    double lng, {
    bool forceRefresh = false,
    List<String>? categories,
  }) {
    if (!mounted) return;

    // Relocation is detected here rather than trusted from the caller. Only the
    // two "user picked a place" paths ever passed forceRefresh; the GPS-driven
    // ones did not, so a real move left the previous location's sections in
    // state and Around You and Discovery both went on rendering them under the
    // new place's heading until each category's refetch landed one by one.
    if (!forceRefresh && _lastBandedLat != null && _lastBandedLng != null) {
      final movedM = geo.Geolocator.distanceBetween(
        _lastBandedLat!, _lastBandedLng!, lat, lng,
      );
      if (movedM > _bandedRelocationM) forceRefresh = true;
    }
    _lastBandedLat = lat;
    _lastBandedLng = lng;

    context.read<MapBloc>().add(
      FetchBandedPlaces(
        latitude: lat,
        longitude: lng,
        forceRefresh: forceRefresh,
        categories: categories ?? _aboveTheFoldSections,
      ),
    );
  }

  /// Ask for one section, the first time its card is built.
  ///
  /// `ListView.builder` only builds what is near the viewport, so this fires as
  /// a card scrolls into reach and not before. The bloc keeps its own record of
  /// what has been asked for at this location and ignores repeats, so a card
  /// rebuilding — or scrolling past twice — costs nothing.
  void _ensureSectionRequested(String category) {
    if (!mounted) return;
    final bloc = context.read<MapBloc>();
    if (!bloc.needsBandFetch(category)) return;
    final lat = _lastBandedLat;
    final lng = _lastBandedLng;
    if (lat == null || lng == null) return;
    // Dispatched after the frame: this runs from inside build().
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      bloc.add(FetchBandedPlaces(
        latitude: lat,
        longitude: lng,
        categories: [category],
      ));
    });
  }

  Future<void> _fetchMiniTourPlaces(double lat, double lng) async {
    if (_loadingMiniTour) return;

    // Check MapBloc state first — if attractions are already loaded, use them (0 network calls)
    try {
      final stateAttractions = context.read<MapBloc>().state.attractions;
      if (stateAttractions.isNotEmpty) {
        final List<AttractionEntity> uniqueExisting = [];
        final Set<String> seen = {};
        for (final p in stateAttractions) {
          final normName = p.name.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
          if (normName.isEmpty) continue;
          final cat = (p.categoryName ?? '').toLowerCase();
          final isInteresting = cat.contains('attraction') ||
              cat.contains('museum') ||
              cat.contains('park') ||
              cat.contains('poi') ||
              cat.contains('nature') ||
              cat.contains('experience') ||
              normName.contains('park') ||
              normName.contains('temple') ||
              normName.contains('bridge') ||
              normName.contains('beach') ||
              normName.contains('monument');
          if (isInteresting && !seen.contains(normName) && (p.id.isEmpty || !seen.contains(p.id))) {
            seen.add(normName);
            if (p.id.isNotEmpty) seen.add(p.id);
            uniqueExisting.add(p);
          }
        }
        if (uniqueExisting.length >= 3) {
          setState(() {
            _miniTourPlaces = uniqueExisting.take(5).toList();
            _loadingMiniTour = false;
          });
          return;
        }
      }
    } catch (_) {}

    setState(() => _loadingMiniTour = true);
    try {
      final places = await GooglePlacesService.fetchNearbyPlaces(
        latitude: lat,
        longitude: lng,
        radius: 3000,
        categoryName: 'Attractions',
      );

      final List<AttractionEntity> uniquePlaces = [];
      final Set<String> seen = {};
      for (final p in places) {
        final normName = p.name.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
        if (normName.isEmpty) continue;
        if (!seen.contains(normName) && (p.id.isEmpty || !seen.contains(p.id))) {
          seen.add(normName);
          if (p.id.isNotEmpty) seen.add(p.id);
          if (p.distanceM != null && p.distanceM! <= 3500) {
            uniquePlaces.add(p);
          }
        }
      }

      // Google rating, our travellers' ratings mixed in, or our popularity
      // score when there is no rating at all (same rule as the server).
      double rank(AttractionEntity p) => PlaceScore.combined(p);
      uniquePlaces.sort((a, b) {
        if (rank(b) != rank(a)) return rank(b).compareTo(rank(a));
        final da = a.distanceM ?? 0;
        final db = b.distanceM ?? 0;
        return da.compareTo(db);
      });

      if (mounted) {
        setState(() {
          _miniTourPlaces = uniquePlaces;
          _loadingMiniTour = false;
        });
      }
    } catch (e) {
      debugPrint('Error fetching mini tour places for preview: $e');
      if (mounted) {
        setState(() => _loadingMiniTour = false);
      }
    }
  }

  Future<void> _preFetchArPlaces(double lat, double lng) async {
    // Disabled background prefetching to save unnecessary Google/backend calls.
    // AR mode fetches its required places on-demand when the user opens AR view.
    return;
  }

  int _getDiscoverTabIndex(String category) =>
      DiscoverPage.tabIndexFor(category);

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<MapBloc, MapState>(
      builder: (context, state) {
        final masterAttractions = state.allAttractions.isNotEmpty ? state.allAttractions : state.attractions;
        return Scaffold(
          backgroundColor: AppColors.background,
          body: Stack(
            children: [
              // Layer 2: Content
              // Pull down to fetch the latest Travel Stories (a new TravelByte
              // shows here without reopening the app).
              RefreshIndicator(
                onRefresh: _pullToRefresh,
                color: AppColors.brandGreen,
                // Below the pinned header, not behind it.
                edgeOffset: MediaQuery.of(context).padding.top + 64,
                child: CustomScrollView(
                  controller: _homeScroll,
                  // Always scrollable, so a short page can still be pulled down.
                  physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
                  slivers: [
                    SliverAppBar(
                      floating: false,
                      pinned: true,
                      automaticallyImplyLeading: false,
                      backgroundColor: Colors.transparent,
                      elevation: 0,
                      toolbarHeight: 64,
                      // 8 is also the least gap between the title and the
                      // round buttons; the title's own padding keeps it 24
                      // from the left edge.
                      titleSpacing: 8,
                      centerTitle: false,
                      flexibleSpace: Container(
                        color: AppColors.background.withOpacity(0.95),
                      ),
                      // EXPLORING (tap: change location), then the NearBuzz
                      // button. On narrow phones the town name is cut first.
                      title: Padding(
                        padding: const EdgeInsets.only(left: 16),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Flexible(child: _buildExploringCard()),
                            const NearbuzzHeaderButton(),
                          ],
                        ),
                      ),
                      actions: [
                        Padding(
                          padding: const EdgeInsets.only(right: 24),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              // Emergency Icon
                              _buildGlassCircle(
                                Icons.emergency_rounded,
                                bgColor: AppColors.error.withOpacity(0.15),
                                iconColor: AppColors.error,
                                onTap: () {
                                  final homeState = context.findAncestorStateOfType<HomePageState>();
                                  if (homeState != null) {
                                    homeState.switchToDiscover(
                                      initialTab: DiscoverPage.emergencyTabIndex,
                                    );
                                  }
                                },
                              ),
                              const SizedBox(width: 8),
                              // Profile Avatar
                              BlocBuilder<AuthBloc, AuthState>(
                                builder: (context, authState) {
                                  final user = authState is AuthAuthenticated ? authState.user : null;
                                  return GestureDetector(
                                    onTap: () {
                                      final homeState = context.findAncestorStateOfType<HomePageState>();
                                      if (homeState != null) {
                                        homeState.switchToProfile();
                                      }
                                    },
                                    child: UserAvatarView(
                                      user: user,
                                      size: 38,
                                    ),
                                  );
                                },
                              ),
                              const SizedBox(width: 8),
                              // Bell Icon
                              ValueListenableBuilder<int>(
                                valueListenable: CacheService.notificationsNotifier,
                                builder: (_, __, ___) => _buildGlassCircle(
                                  Icons.notifications_none_rounded,
                                  badge: CacheService.unreadNotifications(),
                                  onTap: () => Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                      builder: (_) => const NotificationsPage(),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),

                    // Greeting + AI prompt
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _buildGreeting(),
                            // 14 (was 24) and the shorter AR card keep the
                            // tiles above the floating menu bar on first view.
                            const SizedBox(height: 14),
                            _buildArSpotlight(),
                            const SizedBox(height: 12),
                            _buildHomeTiles(),
                          ],
                        ),
                      ),
                    ),

                    ...() {
                      if (state.status == MapStatus.loading ||
                          state.status == MapStatus.initial ||
                          masterAttractions.isEmpty) {
                        return [
                          // Travel Stories (Where Was I?)
                          SliverToBoxAdapter(
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(24, 28, 24, 0),
                              child: _buildSectionHeader(
                                'Travel Stories',
                                null,
                                customAction: _buildTravelStoriesHeaderAction(),
                              ),
                            ),
                          ),
                          SliverToBoxAdapter(child: _buildTravelStoriesFeed()),

                          SliverToBoxAdapter(
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
                              child: _buildSectionHeader(
                                !_isLocationOverridden
                                    ? 'Around You'
                                    : (_currentLocationName == 'Locating...' || _currentLocationName.isEmpty || _currentLocationName == 'Unknown' 
                                        ? 'Around You' 
                                        : 'Around $_currentLocationName'),
                                null,
                                imageIconPath: 'assets/images/near.png',
                                customAction: _buildAroundYouRefreshButton(),
                              ),
                            ),
                          ),
                          SliverToBoxAdapter(
                            child: _buildHiddenGemCards(masterAttractions, state.status),
                          ),
                          SliverToBoxAdapter(
                            child: Padding(
                              padding: const EdgeInsets.only(top: 4, bottom: 8),
                              child: _buildForumBanner(),
                            ),
                          ),
                          /*
                          // Curated For You Shimmer
                          SliverToBoxAdapter(
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(24, 28, 24, 0),
                              child: _buildSectionHeader(
                                'Curated For You',
                                null,
                                imageIconPath: 'assets/images/popular.png',
                                customAction: _buildNevaReportButton(),
                              ),
                            ),
                          ),
                          SliverToBoxAdapter(child: _buildShimmerTrendingCards()),
                          */
                        ];
                      }

                      // Filter out private residences and personal markers to keep only public/walkable spots
                      bool isPublicSpot(AttractionEntity place) {
                        final name = place.name.toLowerCase();
                        final desc = (place.description ?? '').toLowerCase();
                        final tags = place.tags
                            .map((t) => t.toLowerCase())
                            .toList();

                        final privateKeywords = [
                          'home',
                          'house',
                          'residence',
                          "'s place",
                          'my place',
                          'my home',
                          'private',
                          'personal',
                          'apartment',
                          'flat',
                          'villa',
                          'homestay',
                          'guest house',
                          'guesthouse',
                          '3bhk',
                          '2bhk',
                          '4bhk',
                          '1bhk',
                          'cottage',
                          'bungalow',
                          'stay',
                        ];

                        // Check name/description for private indicators
                        for (final keyword in privateKeywords) {
                          if (name.contains(keyword)) {
                            // Allow public historic/museum houses
                            if (name.contains('museum') ||
                                name.contains('historic') ||
                                name.contains('heritage') ||
                                name.contains('public')) {
                              continue;
                            }
                            return false;
                          }
                        }

                        // Filter out residential tags
                        if (tags.any(
                          (t) =>
                              t.contains('home') ||
                              t.contains('private') ||
                              t.contains('residential') ||
                              t.contains('personal'),
                        )) {
                          return false;
                        }

                        return true;
                      }

                      final publicAttractions = masterAttractions
                          .where(isPublicSpot)
                          .toList();
                      final trendingPlaces = _geminiTrendingPlaces.isNotEmpty
                          ? _geminiTrendingPlaces
                          : (List<AttractionEntity>.from(publicAttractions)..sort(
                              (a, b) =>
                                  _trendingScore(b).compareTo(_trendingScore(a)),
                            ));

                      final showTrendingLoading =
                          _loadingGeminiTrending && _geminiTrendingPlaces.isEmpty;

                      return [
                        // Travel Stories (Where Was I?)
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(24, 28, 24, 0),
                            child: _buildSectionHeader(
                              'Travel Stories',
                              null,
                              customAction: _buildTravelStoriesHeaderAction(),
                            ),
                          ),
                        ),
                        SliverToBoxAdapter(child: _buildTravelStoriesFeed()),

                        if (publicAttractions.isNotEmpty) ...[
                          SliverToBoxAdapter(
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
                              child: _buildSectionHeader(
                                !_isLocationOverridden
                                    ? 'Around You'
                                    : (_currentLocationName == 'Locating...' || _currentLocationName.isEmpty || _currentLocationName == 'Unknown' 
                                        ? 'Around You' 
                                        : 'Around $_currentLocationName'),
                                null,
                                imageIconPath: 'assets/images/near.png',
                                customAction: _buildAroundYouRefreshButton(),
                              ),
                            ),
                          ),
                          SliverToBoxAdapter(
                            child: _buildHiddenGemCards(publicAttractions, state.status),
                          ),
                        ],

                        SliverToBoxAdapter(
                          child: Padding(
                            padding: const EdgeInsets.only(top: 4, bottom: 14),
                            child: _buildForumBanner(),
                          ),
                        ),
                        /*
                        // Curated For You
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(24, 28, 24, 0),
                            child: _buildSectionHeader(
                              'Curated For You',
                              null,
                              imageIconPath: 'assets/images/popular.png',
                              customAction: _buildNevaReportButton(),
                            ),
                          ),
                        ),
                        if (_loadingGeminiTrending && _aiExperiences.isEmpty)
                          SliverToBoxAdapter(child: _buildShimmerTrendingCards())
                        else if (_aiExperiences.isNotEmpty)
                          SliverToBoxAdapter(
                            child: _buildTrendingPlacesList(state),
                          )
                        else if (_geminiError != null)
                          SliverToBoxAdapter(
                            child: _buildCuratedErrorCard(),
                          )
                        else
                          const SliverToBoxAdapter(
                            child: Padding(
                              padding: EdgeInsets.symmetric(
                                horizontal: 24,
                                vertical: 16,
                              ),
                              child: Text(
                                'No popular recommendations found nearby.',
                                style: TextStyle(color: AppColors.textSecondary),
                              ),
                            ),
                          ),
                        */
                      ];
                    }(),

                    // Cluster suggestion
                    ...() {
                      if (_miniTourPlaces != null &&
                          _miniTourPlaces!.length >= 3) {
                        return <Widget>[
                          SliverToBoxAdapter(
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(24, 12, 24, 12),
                              child: _buildClusterSuggestion(_miniTourPlaces!),
                            ),
                          ),
                        ];
                      }

                      return <Widget>[
                        const SliverToBoxAdapter(child: SizedBox.shrink()),
                      ];
                    }(),

                    const SliverToBoxAdapter(child: SizedBox(height: 90)),
                  ],
                ),
              ),
              
              // Floating Neva Banner (below App Bar on the right)
              Positioned(
                top: MediaQuery.of(context).padding.top + 70,
                right: 0,
                child: AnimatedNevaBanner(
                  isActive: widget.isActive,
                  onTap: () {
                    _showDiscoveryEngineSheet(context);
                  },
                ),
              ),

              // "Tell us": feedback and the quarterly survey, always in reach.
              // It steps aside while the nearby-place alert or the NearBuzz
              // card takes its spot.
              Positioned(
                right: TellUsButton.right,
                bottom: TellUsButton.bottom,
                child: ValueListenableBuilder<bool>(
                  valueListenable: NearbuzzHomeCard.visible,
                  builder: (_, nearbuzzUp, __) => TellUsButton(
                    hidden: nearbuzzUp || (_showProximityAlert && masterAttractions.isNotEmpty),
                  ),
                ),
              ),

              // NearBuzz: new events and food offers near the explorer, when
              // the app opens or they come back after a while. It dims Home
              // while it shows and lets every tap through while it doesn't.
              Positioned.fill(child: NearbuzzHomeCard(isActive: widget.isActive)),

              // Proximity alert bottom sheet
              if (_showProximityAlert && masterAttractions.isNotEmpty)
                _buildProximityAlert(masterAttractions.first),
            ],
          ),
        );
      },
    );
  }

  Widget _buildForumBanner() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: GestureDetector(
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const ForumHomePage()),
        ),
        child: Container(
          height: 104,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.22),
                blurRadius: 16,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(20),
            child: Stack(
              children: [
                // Background Image: forum banner
                Positioned.fill(
                  child: Image.asset(
                    'assets/images/forum_banner_bg.jpg',
                    fit: BoxFit.cover,
                    alignment: Alignment.center,
                    errorBuilder: (context, error, stackTrace) => Container(
                      color: const Color(0xFF0F172A),
                    ),
                  ),
                ),
                // Cinematic dark gradient overlay for optimal text readability
                Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.bottomCenter,
                        end: Alignment.topCenter,
                        colors: [
                          const Color(0xFF0F172A).withValues(alpha: 0.92),
                          const Color(0xFF0F172A).withValues(alpha: 0.65),
                          Colors.black.withValues(alpha: 0.35),
                        ],
                        stops: const [0.0, 0.55, 1.0],
                      ),
                    ),
                  ),
                ),
                // Content Row
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                              decoration: BoxDecoration(
                                color: AppColors.brandGreen,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: const Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.forum_rounded, size: 11, color: Colors.white),
                                  SizedBox(width: 4),
                                  Text(
                                    'COMMUNITY',
                                    style: TextStyle(
                                      fontSize: 8.5,
                                      fontWeight: FontWeight.w900,
                                      letterSpacing: 1.0,
                                      color: Colors.white,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 6),
                            const Text(
                              'Travel Community & Forums',
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w800,
                                color: Colors.white,
                                letterSpacing: -0.2,
                              ),
                            ),
                            const SizedBox(height: 2),
                            const Text(
                              'Ask questions, get local tips & share stories',
                              style: TextStyle(
                                fontSize: 11,
                                color: Colors.white70,
                                fontWeight: FontWeight.w500,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                      const Icon(
                        Icons.arrow_forward_ios_rounded,
                        color: Colors.white54,
                        size: 15,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ).animate().fade(delay: 100.ms).slideY(begin: 0.1, end: 0);
  }

  Widget _buildExploringCard() {
    return GestureDetector(
      onTap: () => _showLocationSearchModal(context),
      child: Container(
        padding: const EdgeInsets.fromLTRB(6, 6, 10, 6),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(100),
          border: Border.all(
            color: AppColors.brandGreen.withOpacity(0.35),
            width: 1.0,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(0.04),
              blurRadius: 8,
              offset: const Offset(0, 2),
            ),
          ],
        ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Container(
                padding: const EdgeInsets.all(5),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: AppColors.primaryGradient,
                  boxShadow: [
                    BoxShadow(
                      color: AppColors.primary.withOpacity(0.3),
                      blurRadius: 10,
                    ),
                  ],
                ),
                child: const Icon(
                  Icons.near_me_rounded,
                  color: Colors.white,
                  size: 12,
                ),
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Text(
                      'EXPLORING',
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.clip,
                      style: TextStyle(
                        fontSize: 7.5,
                        fontWeight: FontWeight.w900,
                        color: AppColors.brandGreen,
                        letterSpacing: 1.4,
                      ),
                    ),
                    _currentLocationName == 'Locating...'
                        ? SizedBox(
                            width: 80,
                            height: 12,
                            child: Shimmer.fromColors(
                              baseColor: Colors.grey[200]!,
                              highlightColor: Colors.grey[50]!,
                              child: Container(
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(6),
                                ),
                              ),
                            ),
                          )
                        : Text(
                            _currentLocationName,
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: AppColors.textPrimary,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
  }

  /// Shows, on a map, the point the nearby search will use, and lets the
  /// traveller move it. [picked] is the search result to start from, or null
  /// for "Choose on map", which starts from the centre already in use.
  ///
  /// Returns `{latitude, longitude, name, district}` once "Explore here" is
  /// tapped, or null when the traveller backs out. Nothing is fetched here.
  Future<Map<String, dynamic>?> _confirmCentreOnMap(Map? picked) async {
    double? lat = (picked?['latitude'] as num?)?.toDouble();
    double? lng = (picked?['longitude'] as num?)?.toDouble();
    String? name = picked?['name'] as String?;
    // A result whose coordinates never arrived comes back as 0,0. Start from
    // the current centre instead, and drop the name: it belongs to a place the
    // pin is not on.
    if (lat == null || lng == null || (lat == 0.0 && lng == 0.0)) {
      lat = _userLatitude;
      lng = _userLongitude;
      name = null;
    }
    if (!mounted) return null;
    return Navigator.push<Map<String, dynamic>>(
      context,
      MaterialPageRoute(
        builder: (_) => ExplorePinPage(
          initialLatitude: lat,
          initialLongitude: lng,
          placeName: name,
          district: name == null ? null : picked?['district'] as String?,
        ),
      ),
    );
  }

  void _showLocationSearchModal(BuildContext context) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: false,
      backgroundColor: Colors.transparent,
      builder: (context) => const LocationSearchModal(offerChooseOnMap: true),
    ).then((result) async {
      // A searched place, or "Choose on map": show the centre on a map first,
      // where it can be moved. The phone's own position needs no confirming.
      if (result == LocationSearchModal.chooseOnMap ||
          (result is Map && result['from_gps'] != true)) {
        result = await _confirmCentreOnMap(result is Map ? result : null);
        if (result == null) {
          // Backed out of the map: return to the search, not to a Home screen
          // where the tap seemed to do nothing.
          if (mounted) _showLocationSearchModal(this.context);
          return;
        }
      }
      if (result != null && result is Map) {
        final double lat = result['latitude'];
        final double lng = result['longitude'];
        final String name = result['name'];
        final String district = result['district'];
        
        setState(() {
          _isLocationOverridden = true;
          _userLatitude = lat;
          _userLongitude = lng;
          _currentLocationName = name;
          _currentDistrict = district;
          CacheService.setLastFetchLocationName(name);
          
          CacheService.overriddenLatitude = lat;
          CacheService.overriddenLongitude = lng;
          
          // Clear previous data so UI shows loading state
          _geminiTrendingPlaces = [];
          _aiExperiences = [];
          _miniTourPlaces = null;
        });
        // NearBuzz's button and page follow the picked place.
        unawaited(NearbuzzService.load(force: true));

        // Clear cache so it forces a fresh fetch
        await CacheService.clearHybridPlacesCache();
        GooglePlacesService.clearErrors();

        // Trigger updates for new location
        if (mounted) {
          _lastFetchedLatitude = lat;
          _lastFetchedLongitude = lng;
          _fetchMiniTourPlaces(lat, lng);
          // The user picked a different location outright, so the cached
          // sections are for somewhere else — refetch rather than show them.
          _fetchBandedSections(lat, lng, forceRefresh: true);
          _refreshNearbyStoriesIfMoved();

          // Re-fetch "Around You" map places from Database / Redis
          context.read<MapBloc>().add(
            FetchNearbyAttractions(
              latitude: lat,
              longitude: lng,
              radius: 5000,
              forceRefresh: true,
            ),
          );
        }
      } else if (result == 'clear_override') {
        // Clear override and show loading briefly
        setState(() {
          _isLocationOverridden = false;
          _currentLocationName = 'Locating...';
          CacheService.overriddenLatitude = null;
          CacheService.overriddenLongitude = null;
        });
        // NearBuzz goes back to where the phone is.
        unawaited(NearbuzzService.load(force: true));

        // Force an immediate GPS update instead of waiting for the stream
        try {
          final position = await geo.Geolocator.getCurrentPosition(
            desiredAccuracy: geo.LocationAccuracy.high,
          );

          if (mounted) {
            _lastFetchedLatitude = position.latitude;
            _lastFetchedLongitude = position.longitude;

            // Dispatch place fetches on the raw position immediately — don't
            // wait on reverse-geocoding, which only produces a display label.
            setState(() {
              _userLatitude = position.latitude;
              _userLongitude = position.longitude;

              // Clear previous data so UI shows loading state
              _geminiTrendingPlaces = [];
              _aiExperiences = [];
              _miniTourPlaces = null;
            });

            // Clear cache so it forces a fresh fetch
            await CacheService.clearHybridPlacesCache();
            GooglePlacesService.clearErrors();

            _fetchMiniTourPlaces(position.latitude, position.longitude);
            _fetchBandedSections(
              position.latitude, position.longitude, forceRefresh: true,
            );
            _refreshNearbyStoriesIfMoved();
            context.read<MapBloc>().add(
              FetchNearbyAttractions(
                latitude: position.latitude,
                longitude: position.longitude,
                radius: 5000,
              ),
            );

            GooglePlacesService.reverseGeocodeDetailed(
              position.latitude,
              position.longitude,
            ).then((details) {
              if (!mounted) return;
              final locationName = details['location_name'] ?? 'Nearby';
              final district = details['district'] ?? 'Nearby';
              setState(() {
                _currentLocationName = locationName;
                _currentDistrict = district;
              });
              CacheService.setLastFetchLocationName(locationName);
            }).catchError((e) {
              debugPrint('Reverse geocode failed: $e');
            });
          }
        } catch (e) {
          debugPrint('Error getting current location on override clear: $e');
        }
        
        _checkLocationAndInit();
      }
    });
  }

  bool _isOpeningDiscoverySheet = false;
  bool _isNavigatingToPlace = false;

  void _showDiscoveryEngineSheet(BuildContext parentContext) async {
    if (_isOpeningDiscoverySheet) return;
    _isOpeningDiscoverySheet = true;

    // Pop any open modal bottom sheets/dialogs first so duplicate sheets never stack
    if (Navigator.of(parentContext).canPop()) {
      Navigator.of(parentContext).popUntil((route) => route.isFirst);
    }

    final readyResult = CacheService.discoveryResultNotifier.value;
    if (readyResult != null) {
      CacheService.discoveryResultNotifier.value = null; // Clear the badge
    }

    // The notifier only carries the result text, so this used to fall back
    // to the page's *current* live location/mode/mood — wrong whenever the
    // user moved, or picked a different mode/mood, since this result was
    // dispatched. Re-fetch history and use its most recent entry instead,
    // matching the same pattern home_page.dart and notifications_page.dart
    // already use for their own discovery-ready reopen paths.
    String locationName = _currentLocationName;
    String? district = _currentDistrict;
    double? latitude = _userLatitude;
    double? longitude = _userLongitude;
    String? mode;
    String? mood;
    // Only look up history when actually reopening a finished result — a
    // fresh "start a new Discovery" open (readyResult == null, e.g. the
    // Around You refresh-button fallback) should keep the sheet's normal
    // fresh-start defaults, not silently pre-fill the last session's picks.
    if (readyResult != null) {
      try {
        final history = await DiscoveryHistoryService.fetchHistory();
        if (history.isNotEmpty) {
          final target = history.first;
          locationName = (target['location'] as String?) ?? locationName;
          mode = target['mode'] as String?;
          mood = target['mood'] as String?;
        }
      } catch (e) {
        debugPrint('Error fetching discovery history for reopen: $e');
      }
    }

    if (!mounted) {
      _isOpeningDiscoverySheet = false;
      return;
    }
    await showModalBottomSheet(
      context: parentContext,
      isScrollControlled: true,
      showDragHandle: false,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => DiscoveryEngineSheet(
        locationName: locationName,
        district: district,
        latitude: latitude,
        longitude: longitude,
        initialResult: readyResult,
        initialMode: mode,
        initialMood: mood,
        onPlaceSelected: (placeName) async {
          if (!mounted) return;
          if (_isNavigatingToPlace) return; // Prevent multiple rapid clicks from opening multiple maps
          _isNavigatingToPlace = true;

          ScaffoldMessenger.of(parentContext).hideCurrentSnackBar();
          ScaffoldMessenger.of(parentContext).showSnackBar(
            SnackBar(
              content: Text('Locating $placeName...'),
              duration: const Duration(seconds: 1),
            ),
          );
          
          try {
            final double? searchLat =
                _userLatitude ?? CacheService.getLastFetchLat();
            final double? searchLng =
                _userLongitude ?? CacheService.getLastFetchLng();
            if (searchLat == null || searchLng == null) {
              ScaffoldMessenger.of(parentContext).hideCurrentSnackBar();
              ScaffoldMessenger.of(parentContext).showSnackBar(
                const SnackBar(
                  content: Text(
                    'Location unavailable — turn on location to find nearby places.',
                  ),
                ),
              );
              return;
            }
            final results = await GooglePlacesService.searchPlaces(
              query: placeName,
              latitude: searchLat,
              longitude: searchLng,
            );
            
            if (!mounted) return;
            
            if (results.isNotEmpty) {
              final matchedPlace = results.first;
              await Navigator.push(
                parentContext,
                MaterialPageRoute(
                  builder: (_) => SmartTourismMapPage(
                    initialLat: matchedPlace.latitude,
                    initialLng: matchedPlace.longitude,
                    destinationName: matchedPlace.name,
                  ),
                ),
              );
            } else {
              ScaffoldMessenger.of(parentContext).showSnackBar(
                SnackBar(content: Text('Could not locate $placeName on the map.')),
              );
            }
          } catch (e) {
            if (mounted) {
              ScaffoldMessenger.of(parentContext).showSnackBar(
                const SnackBar(content: Text('Error finding place.')),
              );
            }
          } finally {
            _isNavigatingToPlace = false;
          }
        },
      ),
    );
    _isOpeningDiscoverySheet = false;
  }

  Widget _buildGlassCircle(
    IconData icon, {
    VoidCallback? onTap,
    int badge = 0,
    Widget? customChild,
    Color? bgColor,
    Color? iconColor,
  }) {
    final circle = ClipRRect(
      borderRadius: BorderRadius.circular(24),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
        child: Container(
          width: 46,
          height: 46,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: bgColor ?? AppColors.glassWhite,
            border: Border.all(color: bgColor != null ? bgColor.withOpacity(0.4) : AppColors.glassBorder),
          ),
          child: customChild ?? Icon(icon, color: iconColor ?? (bgColor != null ? Colors.white : AppColors.textPrimary), size: 20),
        ),
      ),
    );
    if (onTap == null && badge == 0) return circle;
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          circle,
          if (badge > 0)
            Positioned(
              right: -2,
              top: -2,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                constraints: const BoxConstraints(minWidth: 18, minHeight: 18),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: AppColors.brandGreen,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppColors.background, width: 1.5),
                ),
                child: Text(
                  badge > 9 ? '9+' : '$badge',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 9.5,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildGreeting() {
    return BlocBuilder<AuthBloc, AuthState>(
      builder: (context, state) {
        String name = 'Explorer';
        if (state is AuthAuthenticated) {
          name = state.user.displayName.split(' ')[0];
        }

        final hour = DateTime.now().hour;
        String timeGreeting = 'Good Morning';
        if (hour >= 12 && hour < 17)
          timeGreeting = 'Good Afternoon';
        else if (hour >= 17 || hour < 5)
          timeGreeting = 'Good Evening';

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '$timeGreeting, $name',
              style: TextStyle(
                fontSize: 14,
                color: AppColors.textTertiary,
                fontWeight: FontWeight.w500,
              ),
            ).animate().fade(),
            const SizedBox(height: 8),
            const Text(
              'Where shall we\ndiscover today?',
              style: TextStyle(
                fontSize: 36,
                fontWeight: FontWeight.w700,
                height: 1.15,
                color: AppColors.textPrimary,
                letterSpacing: -1,
              ),
            ).animate().fade(delay: 100.ms).slideY(begin: 0.15, end: 0),
          ],
        );
      },
    );
  }

  /// Full-width AR preview card — simulates an AR camera viewfinder with
  /// floating place-detail cards, pins, and distance markers.
  static const double _arSpotlightHeight = 175;

  Widget _buildArSpotlight() {
    return GestureDetector(
      onTap: () => (context.findAncestorStateOfType<HomePageState>() ?? HomePage.homeKey.currentState)?.switchToAr(),
      child: Container(
        width: double.infinity,
        // 175, not 200: with the tiles under it, the first screen then ends
        // above the floating menu bar on an iPhone 17 (the tiles' bottoms
        // were hidden behind it).
        height: _arSpotlightHeight,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(24),
          // Dark background simulating a camera viewfinder
          gradient: const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFF1B2838), Color(0xFF0F1923), Color(0xFF0A1018)],
          ),
          border: Border.all(color: Colors.white.withOpacity(0.08)),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(24),
          child: Stack(
            children: [
              // ── 3D Revolving Holographic World Map Globe ──
              Positioned.fill(
                child: Center(
                  child: AnimatedBuilder(
                    animation: _globeController,
                    builder: (context, _) {
                      return SizedBox(
                        width: 160,
                        height: 160,
                        child: CustomPaint(
                          painter: _SpotlightWorldMapPainter(
                            rotation: _globeController.value * 2 * pi,
                            tilt: 0.35,
                            points: _globePoints,
                            placePoints: _globePlacePoints,
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),

              // ── Subtle environment dots (simulating a night cityscape) ──
              ...List.generate(8, (i) {
                final positions = [
                  [0.1, 0.7],
                  [0.25, 0.5],
                  [0.4, 0.65],
                  [0.55, 0.45],
                  [0.7, 0.6],
                  [0.85, 0.4],
                  [0.15, 0.85],
                  [0.6, 0.8],
                ];
                final colors = [
                  const Color(0xFFFFB74D),
                  const Color(0xFF4FC3F7),
                  const Color(0xFFAED581),
                  const Color(0xFFFF8A65),
                  const Color(0xFF81D4FA),
                  const Color(0xFFFFD54F),
                  const Color(0xFFA5D6A7),
                  const Color(0xFFCE93D8),
                ];
                return Positioned(
                  left: positions[i][0] * 350,
                  top: positions[i][1] * _arSpotlightHeight,
                  child:
                      Container(
                            width: 4,
                            height: 4,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: colors[i].withOpacity(0.3),
                            ),
                          )
                          .animate(onPlay: (c) => c.repeat(reverse: true))
                          .fade(
                            begin: 0.2,
                            end: 0.6,
                            duration: Duration(milliseconds: 1500 + i * 300),
                          ),
                );
              }),

              // ── Viewfinder corner brackets ──
              const Positioned(
                top: 14,
                left: 14,
                child: _ArCorner(top: true, left: true),
              ),
              const Positioned(
                top: 14,
                right: 14,
                child: _ArCorner(top: true, left: false),
              ),
              const Positioned(
                bottom: 14,
                left: 14,
                child: _ArCorner(top: false, left: true),
              ),
              const Positioned(
                bottom: 14,
                right: 14,
                child: _ArCorner(top: false, left: false),
              ),

              // ── Floating place card 1 (left side) ──
              Positioned(
                left: 20,
                top: 30,
                child:
                    _buildMiniPlaceCard(
                          name: 'Café Mocha',
                          category: 'Food & Drink',
                          distance: '85 m',
                          rating: '4.6',
                          color: AppColors.brandGreen,
                        )
                        .animate(onPlay: (c) => c.repeat(reverse: true))
                        .moveY(
                          begin: -5,
                          end: 5,
                          duration: 2800.ms,
                          curve: Curves.easeInOut,
                        )
                        .fade(begin: 0.7, end: 1.0, duration: 2800.ms),
              ),

              // ── Floating place card 2 (right side) ──
              // A little higher than before, to stay clear of the bottom text
              // in the shorter card.
              Positioned(
                right: 16,
                top: 44,
                child:
                    _buildMiniPlaceCard(
                          name: 'City Museum',
                          category: 'Attraction',
                          distance: '320 m',
                          rating: '4.9',
                          color: const Color(0xFFEF5350),
                        )
                        .animate(onPlay: (c) => c.repeat(reverse: true))
                        .moveY(
                          begin: 4,
                          end: -4,
                          duration: 3200.ms,
                          curve: Curves.easeInOut,
                        )
                        .moveX(
                          begin: -2,
                          end: 2,
                          duration: 4000.ms,
                          curve: Curves.easeInOut,
                        ),
              ),

              // ── Floating pin marker 1 (emerald - Coffee) ──
              Positioned(
                left: 145,
                top: 35,
                child: _buildPinMarker(
                  icon: Icons.local_cafe_rounded,
                  color: AppColors.brandGreen,
                ),
              ),

              // ── Floating pin marker 2 (coral - Museum) ──
              Positioned(
                right: 145,
                top: 55,
                child: _buildPinMarker(
                  icon: Icons.museum_rounded,
                  color: const Color(0xFFEF5350),
                ),
              ),

              // ── Floating pin marker 3 (violet - Park, small background) ──
              Positioned(
                left: 180,
                top: 75,
                child: _buildPinMarker(
                  icon: Icons.park_rounded,
                  color: const Color(0xFFAB47BC),
                  small: true,
                ),
              ),

              // ── Floating pin marker 4 (amber - Shopping, far background) ──
              Positioned(
                right: 180,
                top: 25,
                child: _buildPinMarker(
                  icon: Icons.shopping_bag_rounded,
                  color: const Color(0xFFFFB74D),
                  small: true,
                ),
              ),

              // ── Bottom overlay with text + CTA ──
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: Container(
                  padding: const EdgeInsets.fromLTRB(18, 20, 18, 16),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.transparent,
                        const Color(0xFF0A1018).withOpacity(0.9),
                        const Color(0xFF0A1018),
                      ],
                      stops: const [0.0, 0.5, 1.0],
                    ),
                  ),
                  child: Row(
                    children: [
                      // Left text
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Row(
                              children: [
                                const Icon(
                                  Icons.view_in_ar_rounded,
                                  color: Color(0xFF4FC3F7),
                                  size: 16,
                                ),
                                const SizedBox(width: 6),
                                const Text(
                                  'AR VIEW',
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w900,
                                    color: Color(0xFF4FC3F7),
                                    letterSpacing: 1.5,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Container(
                                      width: 5,
                                      height: 5,
                                      decoration: const BoxDecoration(
                                        shape: BoxShape.circle,
                                        color: AppColors.brandGreen,
                                      ),
                                    )
                                    .animate(
                                      onPlay: (c) => c.repeat(reverse: true),
                                    )
                                    .fade(
                                      begin: 0.3,
                                      end: 1.0,
                                      duration: 900.ms,
                                    ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            const Text(
                              'Point camera to discover places',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: Colors.white70,
                              ),
                            ),
                          ],
                        ),
                      ),
                      // CTA button
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(24),
                          color: Colors.white,
                        ),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.camera_alt_rounded,
                              size: 15,
                              color: Color(0xFF0A1018),
                            ),
                            SizedBox(width: 6),
                            Text(
                              'Open AR',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFF0A1018),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ).animate().fade(delay: 300.ms).slideY(begin: 0.1, end: 0);
  }

  /// Mini place-info card used inside the AR preview.
  Widget _buildMiniPlaceCard({
    required String name,
    required String category,
    required String distance,
    required String rating,
    required Color color,
  }) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        color: Colors.white.withOpacity(0.1),
        border: Border.all(color: color.withOpacity(0.3)),
        boxShadow: [BoxShadow(color: color.withOpacity(0.15), blurRadius: 12)],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(8),
              color: color.withOpacity(0.2),
            ),
            child: Icon(Icons.location_on_rounded, color: color, size: 18),
          ),
          const SizedBox(width: 8),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                name,
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                ),
              ),
              const SizedBox(height: 2),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.star_rounded,
                    size: 10,
                    color: const Color(0xFFFFD700),
                  ),
                  const SizedBox(width: 2),
                  Text(
                    rating,
                    style: TextStyle(
                      fontSize: 9,
                      color: Colors.white.withOpacity(0.7),
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    distance,
                    style: const TextStyle(
                      fontSize: 9,
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// Pulsing neon icon bubble marker for the AR preview card.
  Widget _buildPinMarker({
    required IconData icon,
    required Color color,
    bool small = false,
  }) {
    final size = small ? 24.0 : 32.0;
    final iconSize = small ? 12.0 : 16.0;
    return Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: const Color(0xFF0D1520),
            border: Border.all(color: color, width: 2),
            boxShadow: [
              BoxShadow(
                color: color.withOpacity(0.5),
                blurRadius: 8,
                spreadRadius: 1,
              ),
            ],
          ),
          child: Center(
            child: Icon(icon, color: color, size: iconSize),
          ),
        )
        .animate(onPlay: (c) => c.repeat(reverse: true))
        .scale(
          begin: const Offset(0.9, 0.9),
          end: const Offset(1.1, 1.1),
          duration: 1600.ms,
        )
        .moveY(begin: -2, end: 2, duration: 2000.ms, curve: Curves.easeInOut);
  }

  /// Pulsing "LIVE" pill that signals the AR experience is ready to go.
  Widget _buildLiveBadge() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(30),
        color: Colors.black.withOpacity(0.25),
        border: Border.all(color: Colors.white.withOpacity(0.18)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          FadeTransition(
            opacity: _pulseController,
            child: Container(
              width: 7,
              height: 7,
              decoration: const BoxDecoration(
                shape: BoxShape.circle,
                color: AppColors.neonGreen,
              ),
            ),
          ),
          const SizedBox(width: 6),
          const Text(
            'LIVE',
            style: TextStyle(
              fontSize: 9,
              fontWeight: FontWeight.w900,
              color: Colors.white,
              letterSpacing: 1.5,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCurrencyIntelligence() {
    return BlocBuilder<AuthBloc, AuthState>(
      builder: (context, state) {
        String baseCurrency = 'USD';
        if (state is AuthAuthenticated) {
          baseCurrency = state.user.preferences['currency'] ?? 'USD';
        }

        return FutureBuilder<Map<String, double>>(
          future: CurrencyService.getExchangeRates(baseCurrency),
          builder: (context, snapshot) {
            final rates = snapshot.data ?? {};
            final topRates = [
              'USD',
              'EUR',
              'LKR',
              'INR',
            ].where((c) => c != baseCurrency).take(3).toList();

            return GlassCard(
              padding: const EdgeInsets.all(20),
              glowColor: AppColors.actionTeal,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'CURRENCY INTELLIGENCE',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w900,
                              color: AppColors.actionTeal,
                              letterSpacing: 1.5,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Base: $baseCurrency',
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: AppColors.textPrimary,
                            ),
                          ),
                        ],
                      ),
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: AppColors.actionTeal.withOpacity(0.1),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.currency_exchange_rounded,
                          color: AppColors.actionTeal,
                          size: 18,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  if (snapshot.connectionState == ConnectionState.waiting)
                    const LinearProgressIndicator(
                      minHeight: 2,
                      backgroundColor: Colors.transparent,
                    )
                  else
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: topRates.map((code) {
                        final rate = rates[code] ?? 0.0;
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              code,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                                color: AppColors.textTertiary,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              rate.toStringAsFixed(2),
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w800,
                                color: AppColors.textPrimary,
                              ),
                            ),
                          ],
                        );
                      }).toList(),
                    ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  /// Home's tiles under the AR card, laid out like Curated Hubs (the
  /// client's layout): Odyssey tall on the left, Trip Split and Experiences
  /// stacked on the right.
  Widget _buildHomeTiles() {
    const gap = 10.0;
    return LayoutBuilder(
      builder: (context, constraints) {
        final height = (constraints.maxWidth * 0.85).clamp(260.0, 340.0);
        final small = (height - gap) / 2;
        return SizedBox(
          height: height,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(flex: 105, child: _buildOdysseyTile()),
              const SizedBox(width: gap),
              Expanded(
                flex: 100,
                child: Column(
                  children: [
                    // The Curated Hubs tile, with Home's title: heavy capitals
                    // and the arrow joined on, like the Experiences tile below.
                    HubTile(
                      height: small,
                      accentColor: const Color(0xFF4ADE80),
                      title: 'Trip Split',
                      arrowOnTitle: true,
                      // The client's slogan at the top; the title stays put.
                      topText: const TripSplitTagline(twoLines: true),
                      imageAsset: 'assets/images/trip_wallet_header.jpg',
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => const TripWalletPage()),
                      ),
                    ),
                    const SizedBox(height: gap),
                    SizedBox(height: small, child: _buildExperienceTile()),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  /// The Experiences tile: the Home banner's look (adventure photo, dark
  /// green fade, "UNFORGETTABLE EXPERIENCES") in a small tile. The banner's
  /// second line is left out: the tile has no room for it. Opens Curated Hubs.
  Widget _buildExperienceTile() {
    return GestureDetector(
      onTap: () {
        final homeState = context.findAncestorStateOfType<HomePageState>() ??
            HomePage.homeKey.currentState;
        if (homeState != null) {
          homeState.switchToPlans(initialTab: 1);
        } else {
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => const FeatureScreen(feature: AppFeature.plans, child: MyOdysseysPage(initialTabIndex: 1)),
            ),
          );
        }
      },
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: Colors.white.withOpacity(0.08),
            width: 1,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(0.35),
              blurRadius: 18,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(20),
          child: Stack(
            fit: StackFit.expand,
            children: [
              // ── Background Adventure Collage Image ──
              Image.asset(
                'assets/images/experiences_banner_bg.png',
                fit: BoxFit.cover,
                alignment: const Alignment(-0.4, 0),
              ),

              // ── Brand Emerald Darkening & Contrast Gradient Overlay ──
              Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.centerLeft,
                    end: Alignment.centerRight,
                    colors: [
                      Colors.black.withOpacity(0.72),
                      const Color(0xFF051C14).withOpacity(0.45),
                      Colors.transparent,
                      Colors.black.withOpacity(0.30),
                    ],
                    stops: const [0.0, 0.45, 0.75, 1.0],
                  ),
                ),
              ),

              // ── Subtle top-edge shine & a darker foot under the title ──
              Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.white.withOpacity(0.08),
                      Colors.transparent,
                      Colors.black.withOpacity(0.55),
                    ],
                    stops: const [0.0, 0.30, 1.0],
                  ),
                ),
              ),

              Positioned(
                left: 14,
                right: 12,
                bottom: 14,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.bottomLeft,
                  // The arrow joined to the title says the tile opens, as on
                  // the Trip Split tile above.
                  child: Text.rich(
                    TextSpan(
                      text: 'UNFORGETTABLE\nEXPERIENCES',
                      children: const [
                        WidgetSpan(
                          alignment: PlaceholderAlignment.middle,
                          child: Padding(padding: EdgeInsets.only(left: 6), child: TitleArrow()),
                        ),
                      ],
                    ),
                    style: titleCapsStyle,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ).animate().fade(delay: 200.ms);
  }

  /// The tall Odyssey tile: a misty-meadow walker photo with "BUILD AN
  /// ODYSSEY / Craft your journey" at the top under the arrow and the "MY
  /// ODYSSEYS" button at the bottom, so the walker shows between them. Dark
  /// teal fades (the Odyssey card's colours) sit behind the words and the
  /// button only. The tile opens the planner.
  Widget _buildOdysseyTile() {
    return GestureDetector(
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => OdysseyPlannerPage()),
      ),
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(24),
          boxShadow: [
            BoxShadow(
              color: AppColors.brandGreen.withOpacity(0.3),
              blurRadius: 22,
              offset: const Offset(0, 10),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(24),
          child: Stack(
            fit: StackFit.expand,
            children: [
              Image.asset(
                'assets/images/odyssey_card_bg.jpg',
                fit: BoxFit.cover,
                alignment: const Alignment(0, -0.1),
                errorBuilder: (_, __, ___) => const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(colors: [Color(0xFF003D3E), Color(0xFF001F20)]),
                  ),
                ),
              ),
              // Dark teal from the top, behind the words; clear by the middle
              // so the walker shows.
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      const Color(0xFF001F20).withOpacity(0.92),
                      const Color(0xFF001F20).withOpacity(0.6),
                      Colors.transparent,
                    ],
                    stops: const [0.0, 0.34, 0.58],
                  ),
                ),
              ),
              // A shorter one from the foot, behind the button.
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.bottomCenter,
                    end: Alignment.topCenter,
                    colors: [
                      const Color(0xFF001F20).withOpacity(0.85),
                      Colors.transparent,
                    ],
                    stops: const [0.0, 0.3],
                  ),
                ),
              ),
              Positioned(
                top: 12,
                right: 12,
                child: Container(
                  width: 34,
                  height: 34,
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    color: AppColors.brandGreen,
                  ),
                  child: const Icon(Icons.arrow_forward_rounded, color: Colors.white, size: 17),
                ),
              ),
              // Words at the top, just under the arrow.
              const Positioned(
                left: 14,
                right: 14,
                top: 56,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'BUILD AN ODYSSEY',
                      maxLines: 1,
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF00A3A6),
                        letterSpacing: 2,
                      ),
                    ),
                    SizedBox(height: 4),
                    Text(
                      'Craft your\njourney',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                        height: 1.12,
                      ),
                    ),
                  ],
                ),
              ),
              // View all generated trip plans → Plans section (My Odysseys tab).
              // Its own tap handler so it doesn't trigger the tile's "build" action.
              Positioned(
                left: 14,
                right: 14,
                bottom: 14,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => (context.findAncestorStateOfType<HomePageState>() ?? HomePage.homeKey.currentState)?.switchToPlans(),
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    decoration: BoxDecoration(
                      color: AppColors.brandGreen,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: const Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.list_alt_rounded, color: Colors.white, size: 16),
                        SizedBox(width: 6),
                        Flexible(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              'MY ODYSSEYS',
                              style: TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w800,
                                fontSize: 11,
                                letterSpacing: 1,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ).animate().fade(delay: 400.ms).slideX(begin: 0.1, end: 0);
  }

  Widget _buildCategoryScroller(List<CategoryEntity> categories) {
    final List<CategoryEntity> resolvedCategories = categories.isNotEmpty
        ? categories
        // Fallback when the categories call has not landed. Mirrors the six
        // sections so the scroller offers the same filters the cards below use.
        : const [
            CategoryEntity(id: '1', name: 'Food & Drink', sortOrder: 1),
            CategoryEntity(id: '2', name: 'POI', sortOrder: 2),
            CategoryEntity(id: '3', name: 'Nature', sortOrder: 3),
            CategoryEntity(id: '4', name: 'Shopping', sortOrder: 4),
            CategoryEntity(id: '5', name: 'Medical', sortOrder: 5),
            CategoryEntity(id: '6', name: 'Hospital', sortOrder: 6),
          ];

    final displayCategories = [
      'All',
      ...resolvedCategories
          .map((c) => c.name)
          .where((name) => name != 'Transport'),
    ];

    return SizedBox(
      height: 44,
      child: ListView.builder(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        scrollDirection: Axis.horizontal,
        itemCount: displayCategories.length,
        itemBuilder: (context, index) {
          final catName = displayCategories[index];
          final isActive = _selectedCategory == catName;
          return GestureDetector(
            onTap: () async {
              setState(() => _selectedCategory = catName);

              double lat = _userLatitude ?? 0.0;
              double lng = _userLongitude ?? 0.0;

              if (lat == 0.0 || lng == 0.0) {
                final position = await geo.Geolocator.getCurrentPosition();
                lat = position.latitude;
                lng = position.longitude;
              }

              String? catId;
              if (catName != 'All') {
                catId = resolvedCategories
                    .firstWhere((c) => c.name == catName)
                    .id;
              }

              if (mounted) {
                context.read<MapBloc>().add(
                  FetchNearbyAttractions(
                    latitude: lat,
                    longitude: lng,
                    categoryId: catId,
                    categoryName: catName == 'All' ? null : catName,
                  ),
                );
              }
            },
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 300),
              margin: const EdgeInsets.only(right: 10),
              padding: const EdgeInsets.symmetric(horizontal: 20),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                color: isActive
                    ? AppColors.brandGreen
                    : AppColors.surfaceVariant,
                border: Border.all(
                  color: isActive ? Colors.transparent : AppColors.border,
                ),
                boxShadow: isActive
                    ? [
                        BoxShadow(
                          color: AppColors.brandGreen.withOpacity(0.3),
                          blurRadius: 10,
                        ),
                      ]
                    : null,
              ),
              child: Center(
                child: Text(
                  catName,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: isActive ? FontWeight.w700 : FontWeight.w500,
                    color: isActive ? Colors.white : AppColors.textSecondary,
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  /// The Travel Stories filter: 'Global' (the default, which loads level-by-level
  /// based on user location), or a country name from [countriesList].
  String _selectedCountryFilter = 'Global';
  String _modalSearchQuery = '';

  /// Where the stories were last loaded for. They reload once the user is
  /// [_storiesReloadDistanceM] from here when in 'Global' mode.
  double? _storiesLat;
  double? _storiesLng;
  static const double _storiesReloadDistanceM = 5000;
  int _storiesRequest = 0;

  void _refreshNearbyStoriesIfMoved() {
    if (_selectedCountryFilter != 'Global') return;
    final lat = _userLatitude;
    final lng = _userLongitude;
    if (lat == null || lng == null) return;
    final fromLat = _storiesLat;
    final fromLng = _storiesLng;
    if (fromLat != null &&
        fromLng != null &&
        geo.Geolocator.distanceBetween(fromLat, fromLng, lat, lng) <
            _storiesReloadDistanceM) {
      return;
    }
    _loadTravelStories();
  }

  String get _storiesFilterLabel {
    if (_selectedCountryFilter == 'Global') return '🌐 Global';
    return _selectedCountryFilter.length > 14
        ? '${_selectedCountryFilter.substring(0, 12)}...'
        : _selectedCountryFilter;
  }

  void _showCountryFilterBottomSheet() {
    _modalSearchQuery = '';
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: false,
      backgroundColor: Colors.transparent,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            return Container(
              height: MediaQuery.of(context).size.height * 0.75,
              decoration: const BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
              ),
              child: Column(
                children: [
                  Container(
                    width: 40,
                    height: 5,
                    margin: const EdgeInsets.only(top: 12, bottom: 12),
                    decoration: BoxDecoration(
                      color: Colors.grey[300],
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(left: 20, right: 20, top: 4, bottom: 12),
                    child: Row(
                      children: const [
                        Text(
                          'Filter by Country',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: Colors.black87,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const Divider(height: 1, color: AppColors.border),
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Container(
                      decoration: BoxDecoration(
                        color: Colors.grey[100],
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: TextField(
                        onChanged: (val) {
                          setModalState(() {
                            _modalSearchQuery = val.trim();
                          });
                        },
                        style: const TextStyle(color: Colors.black87),
                        decoration: const InputDecoration(
                          hintText: 'Search country...',
                          prefixIcon: Icon(Icons.search, color: Colors.grey),
                          border: InputBorder.none,
                          contentPadding: EdgeInsets.symmetric(vertical: 12),
                        ),
                      ),
                    ),
                  ),
                  Expanded(
                    child: ListView(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      children: [
                        ListTile(
                          leading: const Text('🌐', style: TextStyle(fontSize: 18)),
                          title: const Text('Global (All)', style: TextStyle(fontWeight: FontWeight.w600, color: Colors.black87)),
                          subtitle: Text(
                            'Newest stories from everywhere',
                            style: TextStyle(fontSize: 12, color: Colors.grey[600]),
                          ),
                          trailing: _selectedCountryFilter == 'Global'
                              ? const Icon(Icons.check, color: AppColors.brandGreen)
                              : null,
                          onTap: () {
                            setState(() {
                              _selectedCountryFilter = 'Global';
                              _shownTravelByteId = null;
                            });
                            _loadTravelStories(toFirst: true);
                            Navigator.pop(context);
                          },
                        ),
                        const Divider(height: 1),
                        ...countriesList
                            .where((c) => _modalSearchQuery.isEmpty || c.toLowerCase().contains(_modalSearchQuery.toLowerCase()))
                            .map((country) {
                          final isSelected = _selectedCountryFilter == country;
                          return ListTile(
                            title: Text(country, style: const TextStyle(color: Colors.black87)),
                            trailing: isSelected
                                ? const Icon(Icons.check, color: AppColors.brandGreen)
                                : null,
                            onTap: () {
                              setState(() {
                                _selectedCountryFilter = country;
                                _shownTravelByteId = null;
                              });
                              _loadTravelStories(toFirst: true);
                              Navigator.pop(context);
                            },
                          );
                        }).toList(),
                      ],
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildTravelStoriesHeaderAction() {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        GestureDetector(
          onTap: _showCountryFilterBottomSheet,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _storiesFilterLabel,
                style: const TextStyle(
                  color: AppColors.brandGreen,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const Icon(Icons.arrow_drop_down, color: AppColors.brandGreen, size: 20),
            ],
          ),
        ),
        const SizedBox(width: 12),
        GestureDetector(
          onTap: _showPostStorySheet,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
            decoration: BoxDecoration(
              color: const Color(0xFF00695C), // dark teal
              borderRadius: BorderRadius.circular(20),
            ),
            child: const Text(
              '+ Share',
              style: TextStyle(
                color: Colors.white,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// [toFirst]: slide the row back to the first story once it has loaded,
  /// for reloads that are about showing what is newest (pull-to-refresh,
  /// coming back to the app, a silent push, a new country filter).
  Future<void> _loadTravelStories({bool toFirst = false}) async {
    final isGlobal = _selectedCountryFilter == 'Global';
    // When Global (default), load proximity stories level-by-level based on user location.
    // If location is not yet known, fall back to last cached location.
    final rawLat = isGlobal ? (_userLatitude ?? CacheService.getLastFetchLat()) : null;
    final rawLng = isGlobal ? (_userLongitude ?? CacheService.getLastFetchLng()) : null;
    final hasLocation = rawLat != null && rawLng != null;
    _storiesLat = hasLocation ? rawLat : null;
    _storiesLng = hasLocation ? rawLng : null;
    final request = ++_storiesRequest;
    try {
      final stories = await TravelStoriesService().getStories(
        country: isGlobal ? null : _selectedCountryFilter,
        lat: _storiesLat,
        lng: _storiesLng,
      );
      // A newer load (another filter, or a move) has started; its answer wins.
      if (request != _storiesRequest) return;
      if (mounted) {
        setState(() {
          _travelStories = stories.where((s) => !s.isJournal).toList();
        });
        _storiesChanged.value++;
        if (toFirst) _showFirstStory();
      }
    } catch (e) {
      debugPrint('⚠️ Failed to load travel stories: $e');
    }
  }

  /// Pull-to-refresh on the home screen: the Travel Stories row again, with
  /// the TravelByte card back on the top one, so a TravelByte posted since
  /// shows at once. (Places nearby keep their own refresh rules.)
  Future<void> _pullToRefresh() async {
    _shownTravelByteId = null;
    _travelBytesToShuffle = [];
    await _loadTravelStories(toFirst: true);
  }

  /// TravelBytes lead [_travelStories] (the server puts them first) and share
  /// one card at the front of the row: this many stories sit behind it.
  int get _travelByteCount => _travelStories.takeWhile((s) => s.isOfficial).length;

  /// The TravelByte on the front card: the first (for the traveller's or the
  /// picked country, else the newest) until the shuffle button shows another.
  /// Kept by id, so it stays through reloads; a new country pick or the next
  /// app start begins again at the first. Only when there are TravelBytes.
  TravelStory get _shownTravelByte {
    for (final s in _travelStories.take(_travelByteCount)) {
      if (s.id == _shownTravelByteId) return s;
    }
    return _travelStories.first;
  }

  /// Puts another TravelByte on the front card, Spotify style: each of the
  /// others once, in random order, before any comes round again, and never
  /// the one already showing.
  void _shuffleTravelByte() {
    final ids = _travelStories.take(_travelByteCount).map((s) => s.id).toList();
    final current = _shownTravelByte.id;
    _travelBytesToShuffle.removeWhere((id) => id == current || !ids.contains(id));
    if (_travelBytesToShuffle.isEmpty) {
      _travelBytesToShuffle = ids.where((id) => id != current).toList()
        ..shuffle(_shuffleRandom);
    }
    if (_travelBytesToShuffle.isEmpty) return;
    setState(() => _shownTravelByteId = _travelBytesToShuffle.removeAt(0));
  }

  /// [startIndex] is the story's place in [_travelStories].
  void _navigateToTravelStories(int startIndex, {int initialImageIndex = 0}) async {
    // The viewer plays one TravelByte - the one on the front card - then its
    // "See more" page; the rest are in Exclusive. So it is given that one and
    // travellers' stories.
    final travelBytes = _travelByteCount;
    final stories = travelBytes > 1
        ? [_shownTravelByte, ..._travelStories.skip(travelBytes)]
        : _travelStories;
    final index = travelBytes > 1 && startIndex > 0
        ? startIndex - (travelBytes - 1)
        : startIndex;
    await _openStoriesViewer(stories, index, initialImageIndex: initialImageIndex);
  }

  /// The story viewer on [stories] from [index], for the row and the
  /// Explore page.
  Future<void> _openStoriesViewer(
    List<TravelStory> stories,
    int index, {
    int initialImageIndex = 0,
  }) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => TravelStoriesPage(
          stories: stories,
          initialIndex: index,
          initialImageIndex: initialImageIndex,
          travelByteCount: _travelByteCount,
          onStoryDeleted: (storyId) {
            setState(() {
              _travelStories.removeWhere((s) => s.id == storyId);
            });
            _storiesChanged.value++;
          },
        ),
      ),
    );
    // Refresh stories from server when returning, so we pick up
    // changes from other users (new stories, deletions, etc.)
    _loadTravelStories();
  }

  /// All the row's stories as a photo grid, with chips to narrow them.
  void _openExploreStories() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => ExploreStoriesPage(
          stories: () => _travelStories,
          filterLabel: () => _storiesFilterLabel,
          changes: _storiesChanged,
          onPickCountry: _showCountryFilterBottomSheet,
          onOpen: (stories, index) => _openStoriesViewer(stories, index),
        ),
      ),
    );
  }

  /// The row shows this many story cards, then the Explore card; the rest
  /// of the stories are on the Explore page.
  static const int _storyCardsInRow = 5;

  /// Cards for all the stories: the TravelBytes share the first.
  int get _allStoryCards =>
      _travelStories.length - (_travelByteCount > 1 ? _travelByteCount - 1 : 0);

  /// The row ends in the Explore card once there is more than one story.
  bool get _showExploreCard => _travelStories.length > 1;

  /// Where the stories without a card in the row begin: past the row's
  /// cards, the first of which holds every TravelByte.
  int get _firstStoryWithoutCard =>
      _storyCardsInRow + (_travelByteCount > 1 ? _travelByteCount - 1 : 0);

  /// The Explore card's "+N".
  int get _storiesWithoutCard =>
      max(0, _travelStories.length - _firstStoryWithoutCard);

  /// The photos the Explore card deals, up to six: one TravelByte other than
  /// the one on the front card, picked at random (again only when it is gone
  /// or the shuffle put it on the front card), then stories that have no
  /// card in the row. When there are none of those, the other stories.
  List<TravelStory> get _exploreCollage {
    bool hasPhoto(TravelStory s) => ExploreStoriesCard.firstPhoto(s).isNotEmpty;
    final travelBytes = _travelByteCount;
    final front = travelBytes > 0 ? _shownTravelByte.id : null;
    final others = _travelStories
        .take(travelBytes)
        .where((s) => s.id != front && hasPhoto(s))
        .toList();
    if (!others.any((s) => s.id == _collageTravelByteId)) {
      _collageTravelByteId = others.isEmpty
          ? null
          : others[_shuffleRandom.nextInt(others.length)].id;
    }
    final collage = [
      ...others.where((s) => s.id == _collageTravelByteId),
      ..._travelStories.skip(_firstStoryWithoutCard).where(hasPhoto),
    ].take(6).toList();
    if (collage.isNotEmpty) return collage;
    return _travelStories
        .where((s) => s.id != front && hasPhoto(s))
        .take(6)
        .toList();
  }

  void _showPostStorySheet() {
    // A story carries these coordinates into the database and onto other
    // users' feeds, so a guessed location would be persisted as fact. Require
    // a real one rather than defaulting.
    final double? storyLat = _userLatitude ?? CacheService.getLastFetchLat();
    final double? storyLng = _userLongitude ?? CacheService.getLastFetchLng();
    if (storyLat == null || storyLng == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Location unavailable — turn on location to post a story.',
          ),
        ),
      );
      return;
    }
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: false,
      backgroundColor: Colors.transparent,
      builder: (context) {
        return PostStorySheet(
          userLatitude: storyLat,
          userLongitude: storyLng,
          onStorySubmitted: (newStory) async {
            // Send to backend first to persist in DB and get the real UUID
            final savedStory = await TravelStoriesService().addStory(newStory);
            if (mounted) {
              setState(() {
                // After the TravelBytes, which always lead the row.
                _travelStories.insert(_travelByteCount, savedStory ?? newStory);
              });
              _storiesChanged.value++;
            }
          },
        );
      },
    );
  }

  void _showCommentsDialog(TravelStory story) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: false,
      backgroundColor: Colors.transparent,
      builder: (context) {
        return StoriesCommentsDialog(
          story: story,
          imageIndex: 0,
          onCommentAdded: (commentText, imgIndex) {
            setState(() {});
          },
        );
      },
    );
  }

  Widget _buildTravelStoriesFeed() {
    if (_travelStories.isEmpty) {
      return Container(
        height: 160,
        margin: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: AppColors.border),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(0.03),
              blurRadius: 10,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                Icons.photo_library_outlined,
                size: 36,
                color: Colors.grey[400],
              ),
              const SizedBox(height: 12),
              Text(
                'No travel stories posted yet',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                  color: Colors.grey[700],
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Tap "+ Share" to post your experience!',
                style: TextStyle(fontSize: 11.5, color: Colors.grey[500]),
              ),
            ],
          ),
        ),
      );
    }
    return SizedBox(
      height: 425,
      child: ListView.builder(
        controller: _storiesScroll,
        padding: const EdgeInsets.fromLTRB(24, 12, 6, 0),
        scrollDirection: Axis.horizontal,
        // All TravelBytes share the first card. It shows one at a time
        // (_shownTravelByte; its shuffle button picks another) and opens the
        // viewer on that one.
        // At most _storyCardsInRow of them, then the Explore card.
        itemCount: min(_allStoryCards, _storyCardsInRow) +
            (_showExploreCard ? 1 : 0),
        itemBuilder: (context, row) {
          final travelBytes = _travelByteCount;
          if (row == min(_allStoryCards, _storyCardsInRow)) {
            return ExploreStoriesCard(
              collage: _exploreCollage,
              moreCount: _storiesWithoutCard,
              storyCount: _travelStories.length,
              countryCount: _travelStories
                  .map((s) => s.country?.trim() ?? '')
                  .where((c) => c.isNotEmpty)
                  .toSet()
                  .length,
              onTap: _openExploreStories,
            );
          }
          final index = travelBytes > 1 && row > 0 ? row + travelBytes - 1 : row;
          final stack = index == 0 && travelBytes > 1;
          final story = stack ? _shownTravelByte : _travelStories[index];
          return TravelStoryCard(
            story: story,
            travelByteCount: stack ? travelBytes : 1,
            onShuffle: stack ? _shuffleTravelByte : null,
            onLikeTap: () {
              TravelStoriesService().toggleLike(story.id);
            },
            onCommentTap: () => _showCommentsDialog(story),
            onLocationTap: () {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text('Exploring ${story.locationName}...'),
                  duration: const Duration(seconds: 1),
                ),
              );
            },
            onTap: () => _navigateToTravelStories(index),
            onImageTap: (imgIndex) => _navigateToTravelStories(
              index,
              initialImageIndex: imgIndex,
            ),
          );
        },
      ),
    );
  }


  Widget _buildSectionHeader(
    String title,
    String? action, {
    String? imageIconPath,
    VoidCallback? onTap,
    VoidCallback? onTitleTap,
    Widget? customAction,
  }) {
    final headerContent = Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        if (imageIconPath != null) ...[
          Image.asset(
            imageIconPath,
            width: 36,
            height: 36,
            fit: BoxFit.contain,
          ),
          const SizedBox(width: 8),
        ],
        Flexible(
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w700,
              color: AppColors.textPrimary,
            ),
          ),
        ),
        if (onTitleTap != null) ...[
          const SizedBox(width: 6),
          const Icon(
            Icons.arrow_forward_ios_rounded,
            size: 14,
            color: AppColors.textSecondary,
          ),
        ],
      ],
    );

    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(
          child: onTitleTap != null
              ? GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: onTitleTap,
                  child: headerContent,
                )
              : headerContent,
        ),
        if (customAction != null) ...[
          const SizedBox(width: 8),
          customAction,
        ] else if (action != null && action.isNotEmpty) ...[
          const SizedBox(width: 8),
          GestureDetector(
            onTap: onTap ?? () {},
            child: ShaderMask(
              shaderCallback: (b) => AppColors.primaryGradient.createShader(
                Rect.fromLTWH(0, 0, b.width, b.height),
              ),
              child: Text(
                action,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildNevaReportButton() {
    final hasReport = _geminiTrendingMarkdown != null;

    Widget buttonContent = GestureDetector(
      onTap: hasReport ? _showAiReportBottomSheet : null,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          gradient: LinearGradient(
            colors: hasReport
                ? [
                    AppColors.primary.withOpacity(0.9),
                    AppColors.actionTeal.withOpacity(0.9),
                  ]
                : [Colors.grey.shade800, Colors.grey.shade900],
          ),
          border: Border.all(
            color: hasReport
                ? AppColors.actionTeal.withOpacity(0.5)
                : Colors.white24,
            width: 1,
          ),
          boxShadow: hasReport
              ? [
                  BoxShadow(
                    color: AppColors.actionTeal.withOpacity(0.3),
                    blurRadius: 8,
                    spreadRadius: 1,
                  ),
                ]
              : [],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Circular Neva Avatar
            Container(
              width: 24,
              height: 24,
              decoration: const BoxDecoration(
                shape: BoxShape.circle,
                image: DecorationImage(
                  image: AssetImage('assets/images/neva_avatar.png'),
                  fit: BoxFit.cover,
                ),
              ),
            ),
            const SizedBox(width: 6),
            // Report icon
            Icon(
              Icons.analytics_outlined,
              size: 14,
              color: hasReport ? Colors.white : Colors.grey.shade400,
            ),
            const SizedBox(width: 4),
            Text(
              'Report',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: hasReport ? Colors.white : Colors.grey.shade400,
              ),
            ),
            if (hasReport) ...[
              const SizedBox(width: 4),
              // Pulse/Live indicator dot
              Container(
                    width: 6,
                    height: 6,
                    decoration: const BoxDecoration(
                      color: Colors.redAccent,
                      shape: BoxShape.circle,
                    ),
                  )
                  .animate(
                    onPlay: (controller) => controller.repeat(reverse: true),
                  )
                  .scale(
                    begin: const Offset(1, 1),
                    end: const Offset(1.5, 1.5),
                    duration: 800.ms,
                  )
                  .fadeIn(duration: 800.ms),
            ],
          ],
        ),
      ),
    );

    if (hasReport) {
      // Pulsating scale loop animation
      return buttonContent
          .animate(onPlay: (controller) => controller.repeat(reverse: true))
          .scale(
            begin: const Offset(0.97, 0.97),
            end: const Offset(1.03, 1.03),
            duration: 1200.ms,
            curve: Curves.easeInOutSine,
          );
    }

    return buttonContent;
  }

  _LocalEvent? _getEventForPlace(AttractionEntity place) {
    final name = place.name.toLowerCase();
    final tags = place.tags.map((t) => t.toLowerCase()).toList();
    final cat = (place.categoryName ?? '').toLowerCase();

    if (name.contains('park') ||
        tags.any(
          (t) =>
              t.contains('park') ||
              t.contains('nature') ||
              t.contains('garden'),
        )) {
      return _LocalEvent(
        title: 'Farmers Market & Food Fest',
        time: 'Sat & Sun · 9 AM - 6 PM',
        isOngoing:
            DateTime.now().weekday == DateTime.saturday ||
            DateTime.now().weekday == DateTime.sunday,
      );
    }
    if (name.contains('museum') ||
        name.contains('art') ||
        name.contains('gallery') ||
        tags.any(
          (t) =>
              t.contains('museum') ||
              t.contains('art') ||
              t.contains('gallery') ||
              t.contains('culture'),
        )) {
      return _LocalEvent(
        title: 'Art Exhibition & History Tour',
        time: 'Daily · 10 AM - 5 PM',
        isOngoing: true,
      );
    }
    if (name.contains('cafe') ||
        name.contains('coffee') ||
        name.contains('restaurant') ||
        name.contains('pub') ||
        name.contains('bar') ||
        cat.contains('food')) {
      return _LocalEvent(
        title: 'Live Acoustic Session',
        time: 'Tonight · 7 PM - 10 PM',
        isOngoing: true,
      );
    }
    if (name.contains('stadium') ||
        name.contains('hall') ||
        name.contains('center') ||
        name.contains('college') ||
        name.contains('school') ||
        tags.any(
          (t) =>
              t.contains('stadium') ||
              t.contains('college') ||
              t.contains('education'),
        )) {
      return _LocalEvent(
        title: 'Community Music Fest',
        time: 'Live Now · 4 PM - 9 PM',
        isOngoing: true,
      );
    }
    return null;
  }

  _LocalEvent _getEventOrTrendingInfo(AttractionEntity place) {
    final event = _getEventForPlace(place);
    if (event != null) return event;
    return _LocalEvent(
      title: 'Popular Local Gathering',
      time: 'Popular on You',
      isOngoing: false,
    );
  }

  bool _hasEventOpportunity(AttractionEntity place) {
    return _getEventForPlace(place) != null;
  }

  /// Ranks a place for the "Trending Near You" row. A place trends when many
  /// people rate it highly (social proof) AND it's close by. Pure function of
  /// already-loaded data — no network calls, so this is instant and free.
  double _trendingScore(AttractionEntity place) {
    // Quality: rating (0–5) → 0–1.
    // Free-map-data places: our popularity score stands in for rating and buzz,
    // blended with our travellers' ratings once they have some.
    if (place.isFreeData) {
      final double pop = (PlaceScore.combined(place) / 4.0).clamp(0.0, 1.0);
      final double near = (1.0 - (place.distanceM ?? 0).toDouble() / 5000.0).clamp(0.0, 1.0);
      return pop * 0.7 + near * 0.15 + (_hasEventOpportunity(place) ? 0.35 : 0.0);
    }
    // Our travellers' ratings count like extra Google reviews.
    final int ourCount = (place.ourRating ?? 0.0) > 0 ? place.ourReviewCount : 0;
    final int allReviews = place.reviewCount + ourCount;
    final double mixedRating = allReviews > 0 && place.rating > 0
        ? (place.rating * place.reviewCount + (place.ourRating ?? 0.0) * ourCount) / allReviews
        : place.rating;
    final double quality = mixedRating.clamp(0.0, 5.0) / 5.0;

    // Buzz: review count, log-scaled so 500 reviews ≫ 5 reviews but doesn't
    // 100× dominate. log10(reviews + 1) / 3 ≈ 1.0 around 1000 reviews.
    final double buzz = (log(allReviews + 1) / ln10 / 3.0).clamp(
      0.0,
      1.0,
    );

    // Proximity: closer = higher. Full credit at 0 m, none beyond 5 km. When
    // distance is unknown (null/0) this is 1.0, so quality + buzz decide.
    final double dist = (place.distanceM ?? 0).toDouble();
    final double proximity = (1.0 - dist / 5000.0).clamp(0.0, 1.0);

    // Event Bonus: If the place has tags/types indicating it is an event venue,
    // we add a strong multiplier/bonus.
    final bool isEventVenue = _hasEventOpportunity(place);
    final double eventBonus = isEventVenue ? 0.35 : 0.0;

    return (quality * 0.35) + (buzz * 0.35) + (proximity * 0.15) + eventBonus;
  }

  Widget _buildTrendingCards(List<AttractionEntity> attractions) {
    return SizedBox(
      height: 240,
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(24, 16, 0, 0),
        scrollDirection: Axis.horizontal,
        itemCount: min(attractions.length, 10),
        itemBuilder: (context, index) {
          final p = attractions[index];
          return _buildPlaceCard(p, index);
        },
      ),
    );
  }

  Widget _buildCuratedErrorCard() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
      child: GestureDetector(
        onTap: () {
          if (_currentDistrict != null &&
              _userLatitude != null &&
              _userLongitude != null) {
            setState(() {
              _geminiError = null;
              _lastFetchedDistrict = null;
            });
            _fetchGeminiTrending(
              _currentDistrict!,
              _userLatitude!,
              _userLongitude!,
            );
          }
        },
        child: Container(
          height: 120,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                const Color(0xFF1A1E2E),
                const Color(0xFF0D1117),
              ],
            ),
            border: Border.all(
              color: Colors.redAccent.withOpacity(0.3),
              width: 1,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.redAccent.withOpacity(0.08),
                blurRadius: 20,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: Row(
            children: [
              const SizedBox(width: 20),
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.redAccent.withOpacity(0.15),
                  border: Border.all(
                    color: Colors.redAccent.withOpacity(0.3),
                  ),
                ),
                child: const Icon(
                  Icons.wifi_off_rounded,
                  color: Colors.redAccent,
                  size: 22,
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Could not load recommendations',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Check your connection and try again',
                      style: TextStyle(
                        color: Colors.white.withOpacity(0.5),
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                margin: const EdgeInsets.only(right: 20),
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  gradient: const LinearGradient(
                    colors: [Color(0xFF00E5FF), Color(0xFF00B8D4)],
                  ),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.refresh_rounded, color: Colors.white, size: 16),
                    SizedBox(width: 6),
                    Text(
                      'Retry',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTrendingPlacesList(MapState state) {
    // Pre-filter AI experiences to only those that resolve to a real Google Place
    final resolvedExperiences = <AiExperience>[];
    final resolvedMap = <AiExperience, AttractionEntity>{};

    for (final exp in _aiExperiences) {
      final lowerExpName = exp.name.toLowerCase().trim();
      AttractionEntity? resolvedPlace;
      
      // Try to find a resolved Google Place matching the AI recommendation name
      for (final p in _geminiTrendingPlaces) {
        final lowerPName = p.name.toLowerCase().trim();
        if (lowerPName == lowerExpName ||
            lowerPName.contains(lowerExpName) ||
            lowerExpName.contains(lowerPName) ||
            _shareSignificantWords(lowerPName, lowerExpName)) {
          resolvedPlace = p;
          break;
        }
      }

      if (resolvedPlace == null) {
        for (final p in state.allAttractions.isNotEmpty ? state.allAttractions : state.attractions) {
          final lowerPName = p.name.toLowerCase().trim();
          if (lowerPName == lowerExpName ||
              lowerPName.contains(lowerExpName) ||
              lowerExpName.contains(lowerPName) ||
              _shareSignificantWords(lowerPName, lowerExpName)) {
            resolvedPlace = p;
            break;
          }
        }
      }

      if (resolvedPlace != null) {
        resolvedExperiences.add(exp);
        resolvedMap[exp] = resolvedPlace;
      }
    }

    if (resolvedExperiences.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(horizontal: 24, vertical: 16),
        child: Text(
          'No popular recommendations found nearby.',
          style: TextStyle(color: AppColors.textSecondary),
        ),
      );
    }

    return SizedBox(
      height: 240,
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(24, 16, 0, 0),
        scrollDirection: Axis.horizontal,
        itemCount: resolvedExperiences.length,
        itemBuilder: (context, index) {
          final exp = resolvedExperiences[index];
          final resolvedPlace = resolvedMap[exp]!;
          return _buildPlaceCard(resolvedPlace, index);
        },
      ),
    );
  }

  Widget _buildAiExperienceList() {
    return SizedBox(
      height: 245,
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(24, 16, 0, 0),
        scrollDirection: Axis.horizontal,
        itemCount: _aiExperiences.length + 1,
        itemBuilder: (context, index) {
          if (index == 0) {
            return _buildAiReportCard();
          }
          final exp = _aiExperiences[index - 1];
          return _buildAiExperienceCard(exp, index - 1);
        },
      ),
    );
  }

  Widget _buildAiExperienceCard(AiExperience exp, int index) {
    final isEvent = exp.type == 'event';
    final badgeColor = isEvent ? AppColors.actionTeal : AppColors.ratingGold;
    final badgeBg = isEvent
        ? AppColors.actionTeal.withOpacity(0.1)
        : AppColors.ratingGold.withOpacity(0.1);

    String matchText = '90%';
    if (exp.confidence.isNotEmpty) {
      final cleanConf = exp.confidence
          .replaceAll('/100', '')
          .replaceAll('%', '')
          .trim();
      if (int.tryParse(cleanConf) != null) {
        matchText = '$cleanConf%';
      } else {
        matchText = exp.confidence;
      }
    }

    return GestureDetector(
          onTap: () => _showAiExperienceDetailsBottomSheet(exp),
          child: Container(
            width: 220,
            margin: const EdgeInsets.only(right: 16),
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: AppColors.border, width: 1),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(0.04),
                  blurRadius: 12,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Top Badge Row
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(8),
                        color: badgeBg,
                      ),
                      child: Text(
                        isEvent ? 'EVENT' : 'GEM',
                        style: TextStyle(
                          fontSize: 8,
                          fontWeight: FontWeight.w900,
                          color: badgeColor,
                          letterSpacing: 0.5,
                        ),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(8),
                        color: AppColors.actionTeal.withOpacity(0.08),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.bolt_rounded,
                            size: 10,
                            color: AppColors.actionTeal,
                          ),
                          const SizedBox(width: 2),
                          Text(
                            matchText,
                            style: const TextStyle(
                              fontSize: 9,
                              fontWeight: FontWeight.w800,
                              color: AppColors.actionTeal,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const Spacer(),
                // Title
                Text(
                  exp.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w800,
                    color: Colors.black87,
                    height: 1.25,
                  ),
                ),
                const SizedBox(height: 10),
                // When Info
                if (exp.when.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.calendar_today_rounded,
                          size: 11,
                          color: AppColors.actionTeal,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            exp.when,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 10.5,
                              color: AppColors.textSecondary,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                // Distance Info
                Row(
                  children: [
                    const Icon(
                      Icons.location_on_rounded,
                      size: 11,
                      color: AppColors.actionTeal,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        exp.distance.isNotEmpty
                            ? '${exp.distance}${exp.travelTime.isNotEmpty ? ' (${exp.travelTime})' : ''}'
                            : 'Nearby',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 10.5,
                          color: AppColors.textSecondary,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                const Divider(height: 1, color: AppColors.border),
                const SizedBox(height: 8),
                // Description / Why you'll love it
                Text(
                  exp.why,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10.5,
                    color: AppColors.textSecondary.withOpacity(0.85),
                    height: 1.3,
                    fontStyle: FontStyle.italic,
                  ),
                ),
              ],
            ),
          ),
        )
        .animate()
        .fade(delay: Duration(milliseconds: 80 * index))
        .slideX(begin: 0.1, end: 0);
  }

  void _showAiExperienceDetailsBottomSheet(AiExperience exp) {
    final lowerName = exp.name.toLowerCase().trim();
    AttractionEntity? matchedPlace;
    for (final p in _geminiTrendingPlaces) {
      if (p.name.toLowerCase().trim() == lowerName) {
        matchedPlace = p;
        break;
      }
    }

    final hasImage = matchedPlace != null && matchedPlace.photoUrls.isNotEmpty;
    final imageUrl = hasImage ? matchedPlace.photoUrls.first : null;
    final resolvedUrl = imageUrl != null && imageUrl.startsWith('/')
        ? '${ApiConstants.baseUrl}$imageUrl'
        : imageUrl;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) {
        return Container(
          height: MediaQuery.of(context).size.height * 0.75,
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
            border: Border.all(color: AppColors.border, width: 1.5),
            boxShadow: [
              BoxShadow(color: Colors.black.withOpacity(0.15), blurRadius: 24),
            ],
          ),
          child: ClipRRect(
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Top Hero Image / Gradient Block
                Stack(
                  children: [
                    Container(
                      height: 180,
                      width: double.infinity,
                      child: resolvedUrl != null && resolvedUrl.isNotEmpty
                          ? CachedNetworkImage(
                              imageUrl: resolvedUrl,
                              fit: BoxFit.cover,
                              memCacheWidth: 1080, // 180dp-tall hero at 3x DPR
                              placeholder: (_, __) => Container(
                                color: AppColors.surfaceVariant,
                                child: const Center(
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: AppColors.actionTeal,
                                  ),
                                ),
                              ),
                              errorWidget: (_, __, ___) =>
                                  Container(color: AppColors.surfaceVariant),
                            )
                          : Container(
                              decoration: const BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topLeft,
                                  end: Alignment.bottomRight,
                                  colors: [
                                    Color(0xFF007A7C),
                                    Color(0xFF121212),
                                  ],
                                ),
                              ),
                              child: const Center(
                                child: Opacity(
                                  opacity: 0.15,
                                  child: Icon(
                                    Icons.auto_awesome_rounded,
                                    size: 80,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                            ),
                    ),
                    Positioned.fill(
                      child: Container(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.bottomCenter,
                            end: Alignment.topCenter,
                            colors: [
                              Colors.white,
                              Colors.white.withOpacity(0.4),
                              Colors.transparent,
                            ],
                          ),
                        ),
                      ),
                    ),
                    // Drag indicator
                    Align(
                      alignment: Alignment.topCenter,
                      child: Container(
                        width: 40,
                        height: 5,
                        margin: const EdgeInsets.only(top: 10),
                        decoration: BoxDecoration(
                          color: Colors.black.withOpacity(0.2),
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                    ),
                    // Close button
                    Positioned(
                      top: 15,
                      right: 15,
                      child: CircleAvatar(
                        backgroundColor: Colors.white.withOpacity(0.9),
                        radius: 18,
                        child: IconButton(
                          padding: EdgeInsets.zero,
                          icon: const Icon(
                            Icons.close,
                            color: Colors.black87,
                            size: 18,
                          ),
                          onPressed: () => Navigator.pop(context),
                        ),
                      ),
                    ),
                  ],
                ),
                // Details area
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    child: ListView(
                      physics: const BouncingScrollPhysics(),
                      children: [
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(8),
                                color:
                                    (exp.type == 'event'
                                            ? AppColors.actionTeal
                                            : AppColors.ratingGold)
                                        .withOpacity(0.15),
                                border: Border.all(
                                  color:
                                      (exp.type == 'event'
                                              ? AppColors.actionTeal
                                              : AppColors.ratingGold)
                                          .withOpacity(0.3),
                                ),
                              ),
                              child: Text(
                                exp.type.toUpperCase(),
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w800,
                                  color: exp.type == 'event'
                                      ? AppColors.actionTeal
                                      : AppColors.ratingGold,
                                ),
                              ),
                            ),
                            if (exp.confidence.isNotEmpty) ...[
                              const SizedBox(width: 10),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(8),
                                  color: AppColors.actionTeal.withOpacity(0.15),
                                  border: Border.all(
                                    color: AppColors.actionTeal.withOpacity(
                                      0.3,
                                    ),
                                  ),
                                ),
                                child: Text(
                                  'Match Score: ${exp.confidence}',
                                  style: const TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w800,
                                    color: AppColors.actionTeal,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 14),
                        Text(
                          exp.name,
                          style: const TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w800,
                            color: Colors.black87,
                          ),
                        ),
                        if (matchedPlace != null) ...[
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              PlaceRating(
                              place: matchedPlace,
                              iconSize: 16,
                              textStyle: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: Colors.black87,
                                ),
                            ),
                            ],
                          ),
                        ],
                        const SizedBox(height: 20),

                        // Metadata Grid
                        _buildDetailMetadataRow(
                          Icons.calendar_today_rounded,
                          'When',
                          exp.when,
                        ),
                        _buildDetailMetadataRow(
                          Icons.location_on_rounded,
                          'Distance',
                          exp.distance.isNotEmpty ? exp.distance : 'Nearby',
                        ),
                        if (exp.travelTime.isNotEmpty)
                          _buildDetailMetadataRow(
                            Icons.directions_run_rounded,
                            'Travel Time',
                            exp.travelTime,
                          ),
                        _buildDetailMetadataRow(
                          Icons.attach_money_rounded,
                          'Cost',
                          exp.cost.isNotEmpty ? exp.cost : 'N/A',
                        ),
                        if (exp.bestFor.isNotEmpty)
                          _buildDetailMetadataRow(
                            Icons.people_rounded,
                            'Best For',
                            exp.bestFor,
                          ),

                        const SizedBox(height: 20),
                        const Divider(height: 1, color: AppColors.border),
                        const SizedBox(height: 16),

                        // Why you'll love it
                        Text(
                          exp.type == 'event'
                              ? "Why You'll Love It"
                              : "Why Locals Love It",
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            color: Colors.black87,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          exp.why,
                          style: TextStyle(
                            fontSize: 13.5,
                            color: Colors.black87.withOpacity(0.8),
                            height: 1.4,
                          ),
                        ),

                        const SizedBox(height: 30),

                        // Locate on Map Action Button
                        _buildLocateOnMapButton(exp, matchedPlace),
                        const SizedBox(height: 40),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildDetailMetadataRow(IconData icon, String label, String value) {
    if (value.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: AppColors.actionTeal),
          const SizedBox(width: 12),
          Expanded(
            child: RichText(
              text: TextSpan(
                style: const TextStyle(fontSize: 13, color: Colors.black87),
                children: [
                  TextSpan(
                    text: '$label: ',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  TextSpan(text: value),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLocateOnMapButton(
    AiExperience exp,
    AttractionEntity? matchedPlace,
  ) {
    bool locating = false;
    return StatefulBuilder(
      builder: (sheetContext, setSheetState) {
        return ElevatedButton.icon(
          onPressed: locating
              ? null
              : () async {
                  if (matchedPlace != null) {
                    final pageNav = Navigator.of(context);
                    Navigator.pop(sheetContext);
                    pageNav.push(
                      MaterialPageRoute(
                        builder: (_) => SmartTourismMapPage(
                          initialLat: matchedPlace.latitude,
                          initialLng: matchedPlace.longitude,
                          destinationName: matchedPlace.name,
                        ),
                      ),
                    );
                  } else {
                    // Both the search bias and the "couldn't find it" fallback
                    // below centre on the user, so they need a real user
                    // position. Colombo used to stand in for one, which opened
                    // a Sri Lankan map for a user anywhere in the world.
                    final double? knownLat =
                        _userLatitude ?? CacheService.getLastFetchLat();
                    final double? knownLng =
                        _userLongitude ?? CacheService.getLastFetchLng();
                    if (knownLat == null || knownLng == null) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text(
                            'Location unavailable — turn on location to locate this experience.',
                          ),
                        ),
                      );
                      return;
                    }
                    final double userLat = knownLat;
                    final double userLng = knownLng;
                    setSheetState(() => locating = true);
                    try {
                      final results = await GooglePlacesService.searchPlaces(
                        query: exp.name,
                        latitude: userLat,
                        longitude: userLng,
                      );
                      if (!mounted) return;
                      final pageNav = Navigator.of(context);
                      Navigator.pop(sheetContext);
                      if (results.isNotEmpty) {
                        pageNav.push(
                          MaterialPageRoute(
                            builder: (_) => SmartTourismMapPage(
                              initialLat: results.first.latitude,
                              initialLng: results.first.longitude,
                              destinationName: results.first.name,
                            ),
                          ),
                        );
                      } else {
                        pageNav.push(
                          MaterialPageRoute(
                            builder: (_) => SmartTourismMapPage(
                              initialLat: userLat,
                              initialLng: userLng,
                              destinationName: exp.name,
                            ),
                          ),
                        );
                      }
                    } catch (e) {
                      debugPrint('Locating experience error: $e');
                      if (!mounted) return;
                      final pageNav = Navigator.of(context);
                      Navigator.pop(sheetContext);
                      pageNav.push(
                        MaterialPageRoute(
                          builder: (_) => SmartTourismMapPage(
                            initialLat: userLat,
                            initialLng: userLng,
                            destinationName: exp.name,
                          ),
                        ),
                      );
                    }
                  }
                },
          icon: locating
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
              : const Icon(Icons.map_rounded),
          label: Text(locating ? 'Searching Map...' : 'Locate on Map'),
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.actionTeal,
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(vertical: 14),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
            textStyle: const TextStyle(
              fontWeight: FontWeight.w800,
              fontSize: 14,
            ),
          ),
        );
      },
    );
  }

  Widget _buildAiReportCard() {
    return GestureDetector(
      onTap: _showAiReportBottomSheet,
      child: Container(
        width: 200,
        margin: const EdgeInsets.only(right: 16),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(24),
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color(0xFF0F1E36), // Deep premium dark blue
              Color(0xFF050B14),
            ],
          ),
          border: Border.all(
            color: AppColors.actionTeal.withOpacity(0.4),
            width: 1.5,
          ),
          boxShadow: [
            BoxShadow(
              color: AppColors.actionTeal.withOpacity(0.15),
              blurRadius: 15,
              spreadRadius: 1,
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(24),
          child: Stack(
            children: [
              // Decorative light glow
              Positioned(
                top: -20,
                right: -20,
                child: Container(
                  width: 80,
                  height: 80,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: AppColors.actionTeal.withOpacity(0.15),
                    boxShadow: [
                      BoxShadow(
                        color: AppColors.actionTeal.withOpacity(0.15),
                        blurRadius: 30,
                      ),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Text('🤖', style: TextStyle(fontSize: 24)),
                        const Spacer(),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(8),
                            color: AppColors.actionTeal.withOpacity(0.2),
                          ),
                          child: const Text(
                            'NEXAROUND AI',
                            style: TextStyle(
                              fontSize: 8.5,
                              fontWeight: FontWeight.w800,
                              color: AppColors.actionTeal,
                              letterSpacing: 1,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const Spacer(),
                    const Text(
                      "AI Experience Report",
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                        height: 1.2,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      "See why leaving home today is worth it.",
                      style: TextStyle(
                        fontSize: 11,
                        color: Colors.white.withOpacity(0.7),
                        height: 1.2,
                      ),
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const Spacer(),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(12),
                        color: AppColors.actionTeal,
                      ),
                      child: const Center(
                        child: Text(
                          'Read Report →',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showAiReportBottomSheet() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: false,
      backgroundColor: Colors.transparent,
      builder: (context) {
        return Container(
          height: MediaQuery.of(context).size.height * 0.85,
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
            border: Border.all(color: AppColors.border, width: 1.5),
            boxShadow: [
              BoxShadow(color: Colors.black.withOpacity(0.15), blurRadius: 24),
            ],
          ),
          child: ClipRRect(
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 20),
              child: Column(
                children: [
                  // Handle/drag indicator
                  Container(
                    width: 40,
                    height: 5,
                    margin: const EdgeInsets.only(bottom: 20),
                    decoration: BoxDecoration(
                      color: Colors.black.withOpacity(0.2),
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  // Header
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        children: [
                          const Text('✨', style: TextStyle(fontSize: 20)),
                          const SizedBox(width: 8),
                          const Text(
                            'NexAround AI Discovery',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                              color: Colors.black87,
                            ),
                          ),
                        ],
                      ),
                      IconButton(
                        onPressed: () => Navigator.pop(context),
                        icon: const Icon(Icons.close, color: Colors.black87),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  // Markdown body
                  Expanded(
                    child: Markdown(
                      data: _geminiTrendingMarkdown ?? '',
                      styleSheet: MarkdownStyleSheet(
                        p: TextStyle(
                          color: Colors.black87.withOpacity(0.85),
                          fontSize: 14,
                          height: 1.4,
                        ),
                        h1: const TextStyle(
                          color: Colors.black87,
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                          height: 1.5,
                        ),
                        h2: const TextStyle(
                          color: AppColors.actionTeal,
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          height: 1.5,
                        ),
                        h3: const TextStyle(
                          color: AppColors.ratingGold,
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          height: 1.4,
                        ),
                        listBullet: const TextStyle(
                          color: AppColors.actionTeal,
                          fontSize: 14,
                        ),
                        horizontalRuleDecoration: BoxDecoration(
                          border: Border(
                            top: BorderSide(
                              color: AppColors.border,
                              width: 1.0,
                            ),
                          ),
                        ),
                        blockSpacing: 16.0,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildShimmerTrendingCards() {
    return SizedBox(
      height: 240,
      child: Stack(
        alignment: Alignment.center,
        children: [
          // Background Skeleton Carousel
          ListView.builder(
            padding: const EdgeInsets.fromLTRB(24, 16, 0, 0),
            scrollDirection: Axis.horizontal,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: 3,
            itemBuilder: (context, index) {
              return Shimmer.fromColors(
                baseColor: Colors.grey[200]!,
                highlightColor: Colors.white,
                period: const Duration(milliseconds: 1500),
                child: Container(
                  width: 200,
                  margin: const EdgeInsets.only(right: 16),
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(color: Colors.grey[200]!),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 32,
                            height: 32,
                            decoration: const BoxDecoration(
                              color: Colors.white,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const Spacer(),
                          Container(
                            width: 60,
                            height: 18,
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ),
                        ],
                      ),
                      const Spacer(),
                      Container(
                        width: 140,
                        height: 14,
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Container(
                        width: 100,
                        height: 14,
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
          
          // Premium Glassmorphism Overlay
          Positioned.fill(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(24),
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 3.5, sigmaY: 3.5),
                  child: Container(
                    color: Colors.white.withOpacity(0.45),
                  ),
                ),
              ),
            ),
          ),
          
          // The beautiful message badge
          Padding(
            padding: const EdgeInsets.only(top: 16.0),
            child: Container(
              width: 280,
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
              decoration: BoxDecoration(
                color: Colors.white.withOpacity(0.95),
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: Colors.white, width: 2.0),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withOpacity(0.06),
                    blurRadius: 30,
                    offset: const Offset(0, 10),
                  ),
                  BoxShadow(
                    color: const Color(0xFFE91E63).withOpacity(0.08),
                    blurRadius: 40,
                    offset: const Offset(0, 15),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(
                    width: 36,
                    height: 36,
                    child: CircularProgressIndicator(
                      strokeWidth: 3.5,
                      valueColor: AlwaysStoppedAnimation<Color>(Color(0xFFE91E63)), // Pink theme for Curated
                    ),
                  ),
                  const SizedBox(height: 18),
                  const Text(
                    'Discovering experiences for you...',
                    style: TextStyle(
                      color: Colors.black87,
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.2,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'This may take a few moments',
                    style: TextStyle(
                      color: Colors.grey[600],
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                    ),
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildShimmerHiddenGemCards() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
      child: Stack(
        alignment: Alignment.center,
        children: [
          // Background Skeleton Carousel
          Shimmer.fromColors(
            baseColor: Colors.grey[300]!,
            highlightColor: Colors.grey[100]!,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    children: List.generate(2, (index) {
                      return Container(
                        height: index == 0 ? 160.0 : 120.0,
                        margin: const EdgeInsets.only(bottom: 16),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(24),
                        ),
                      );
                    }),
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    children: List.generate(2, (index) {
                      return Container(
                        height: index == 0 ? 130.0 : 150.0,
                        margin: const EdgeInsets.only(bottom: 16),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(24),
                        ),
                      );
                    }),
                  ),
                ),
              ],
            ),
          ),
          
          // Premium Glassmorphism Overlay
          Positioned.fill(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(24),
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 3.5, sigmaY: 3.5),
                child: Container(
                  color: Colors.white.withOpacity(0.45),
                ),
              ),
            ),
          ),
          
          // The beautiful message badge
          Container(
            width: 280,
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
            decoration: BoxDecoration(
              color: Colors.white.withOpacity(0.95),
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: Colors.white, width: 2.0),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(0.06),
                  blurRadius: 30,
                  offset: const Offset(0, 10),
                ),
                BoxShadow(
                  color: const Color(0xFF00BFA5).withOpacity(0.08),
                  blurRadius: 40,
                  offset: const Offset(0, 15),
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(
                  width: 36,
                  height: 36,
                  child: CircularProgressIndicator(
                    strokeWidth: 3.5,
                    valueColor: AlwaysStoppedAnimation<Color>(Color(0xFF00BFA5)), // Teal theme for Around You
                  ),
                ),
                const SizedBox(height: 18),
                const Text(
                  'Discovering Locations for you...',
                  style: TextStyle(
                    color: Colors.black87,
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.2,
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 6),
                Text(
                  'This may take a few moments',
                  style: TextStyle(
                    color: Colors.grey[600],
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                  ),
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  double _getAccurateDistanceM(AttractionEntity place) {
    // Prefer cached route distance (actual road distance from Google Directions)
    if (_routeDistanceCache.containsKey(place.id)) {
      return _routeDistanceCache[place.id]!;
    }
    if (_userLatitude != null &&
        _userLongitude != null &&
        place.latitude != 0 &&
        place.longitude != 0) {
      return geo.Geolocator.distanceBetween(
        _userLatitude!,
        _userLongitude!,
        place.latitude,
        place.longitude,
      );
    }
    return place.distanceM?.toDouble() ?? 0.0;
  }

  String _getAccurateDistanceString(
    AttractionEntity place, [
    AiExperience? matchedExp,
  ]) {
    if (matchedExp != null &&
        (place.distanceM == null || place.distanceM == 0) &&
        place.latitude == 0) {
      return matchedExp.distance.isNotEmpty ? matchedExp.distance : 'Nearby';
    }
    final distM = _getAccurateDistanceM(place);
    final isRouteDistance = _routeDistanceCache.containsKey(place.id);
    final distKm = (distM / 1000).toStringAsFixed(1);
    return isRouteDistance ? '$distKm km' : '~$distKm km';
  }

  /// Batch-fetch actual road distances for a list of places using Google Directions API.
  Future<void> _batchFetchRouteDistances(List<AttractionEntity> places) async {
    return; // OPTIMIZATION: Disable background Directions API calls to save Maps API billing.
    if (_userLatitude == null || _userLongitude == null) return;
    if (_isFetchingRouteDistances) return;
    
    // Filter out places we've already fetched or are cached
    final toFetch = places.where((p) {
      if (p.latitude == 0 && p.longitude == 0) return false;
      if (_routeDistanceCache.containsKey(p.id)) return false;
      if (_routeDistanceFetchedIds.contains(p.id)) return false;
      return true;
    }).toList();
    
    if (toFetch.isEmpty) return;
    
    _isFetchingRouteDistances = true;
    final Map<String, double> newDistances = {};
    
    for (final place in toFetch) {
      _routeDistanceFetchedIds.add(place.id);
      try {
        final result = await GooglePlacesService.getDirections(
          originLat: _userLatitude!,
          originLng: _userLongitude!,
          destLat: place.latitude,
          destLng: place.longitude,
          profile: 'driving',
        );
        if (result != null) {
          final distM = result['distance_meters'] as double? ?? 0.0;
          if (distM > 0) {
            newDistances[place.id] = distM;
          }
        }
      } catch (e) {
        debugPrint('Route distance fetch failed for ${place.name}: $e');
      }
    }
    
    _isFetchingRouteDistances = false;
    
    // Single batched setState for all fetched distances
    if (newDistances.isNotEmpty && mounted) {
      setState(() {
        _routeDistanceCache.addAll(newDistances);
      });
    }
  }

  Widget _buildPlaceCard(AttractionEntity place, int index) {
    final lowerName = place.name.toLowerCase().trim();
    AiExperience? matchedExp;
    for (final exp in _aiExperiences) {
      if (exp.name.toLowerCase().trim() == lowerName) {
        matchedExp = exp;
        break;
      }
    }
    final isEvent = matchedExp != null
        ? matchedExp.type == 'event'
        : (_getEventForPlace(place) != null);
    final isGem = matchedExp != null ? matchedExp.type == 'gem' : false;

    return GestureDetector(
          onTap: () {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => AttractionDetailPage(
                  id: place.id,
                  name: place.name,
                  category: place.categoryName ?? (isEvent ? 'Event' : 'Gem'),
                  rating: place.rating,
                  distance: _getAccurateDistanceString(place, matchedExp),
                  emoji: isEvent ? '📅' : '✨',
                  imageUrl: place.photoUrls.isNotEmpty
                      ? place.photoUrls.first
                      : null,
                  latitude: place.latitude,
                  longitude: place.longitude,
                  reviewCount: place.reviewCount,
                  aiWhy: matchedExp?.why,
                  aiWhen: matchedExp?.when,
                  aiCost: matchedExp?.cost,
                  aiBestFor: matchedExp?.bestFor,
                  aiConfidence: matchedExp?.confidence,
                ),
              ),
            );
          },
          child: Container(
            width: 200,
            margin: const EdgeInsets.only(right: 16),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(24),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(0.2),
                  blurRadius: 20,
                  offset: const Offset(0, 10),
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(24),
              child: Stack(
                children: [
                  Positioned.fill(
                    child: (() {
                      final hasImage = place.photoUrls.isNotEmpty;
                      final imageUrl = hasImage ? place.photoUrls.first : null;
                      final resolvedUrl =
                          imageUrl != null && imageUrl.startsWith('/')
                          ? '${ApiConstants.baseUrl}$imageUrl'
                          : imageUrl;

                      Widget buildFallbackBackground() {
                        return Container(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(24),
                            gradient: LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [
                                AppColors.primary.withOpacity(0.3),
                                AppColors.surfaceVariant,
                              ],
                            ),
                            border: Border.all(color: AppColors.border),
                          ),
                          child: Center(
                            child: Opacity(
                              opacity: 0.15,
                              child: Icon(
                                _getCategoryIcon(
                                  place.categoryName ?? 'Attraction',
                                  place.name,
                                ),
                                size: 100,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        );
                      }

                      return resolvedUrl != null && resolvedUrl.isNotEmpty
                          ? CachedNetworkImage(
                              imageUrl: resolvedUrl,
                              fit: BoxFit.cover,
                              memCacheWidth: 1080, // card image at 3x DPR
                              placeholder: (_, __) => Container(
                                color: AppColors.surfaceVariant,
                                child: const Center(
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white24,
                                  ),
                                ),
                              ),
                              errorWidget: (_, __, ___) =>
                                  buildFallbackBackground(),
                            )
                          : buildFallbackBackground();
                    })(),
                  ),
                  Positioned.fill(
                    child: Container(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.bottomCenter,
                          end: Alignment.topCenter,
                          colors: [
                            Colors.black.withOpacity(0.9),
                            Colors.black.withOpacity(0.2),
                            Colors.transparent,
                          ],
                        ),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Text('📍', style: TextStyle(fontSize: 28)),
                            const Spacer(),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(8),
                                color: isEvent
                                    ? AppColors.actionTeal.withOpacity(0.85)
                                    : isGem
                                    ? AppColors.ratingGold.withOpacity(0.85)
                                    : Colors.white.withOpacity(0.2),
                              ),
                              child: Text(
                                isEvent
                                    ? 'EVENT'
                                    : isGem
                                    ? 'GEM'
                                    : (place.categoryName ?? 'LANDMARK')
                                          .toUpperCase(),
                                style: const TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w800,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                            if (matchedExp != null &&
                                matchedExp.confidence.isNotEmpty) ...[
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(8),
                                  color: Colors.white.withOpacity(0.25),
                                ),
                                child: Text(
                                  (() {
                                    final cleanConf = matchedExp!.confidence
                                        .replaceAll('/100', '')
                                        .replaceAll('%', '')
                                        .trim();
                                    if (int.tryParse(cleanConf) != null) {
                                      return '$cleanConf%';
                                    }
                                    return matchedExp!.confidence;
                                  })(),
                                  style: const TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w800,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        const Spacer(),
                        (() {
                          final eventInfo = _getEventOrTrendingInfo(place);
                          final displayTitle = matchedExp != null
                              ? matchedExp.when
                              : eventInfo.title;
                          final isEventCard = matchedExp != null
                              ? matchedExp.type == 'event'
                              : (_getEventForPlace(place) != null);

                          return Container(
                            margin: const EdgeInsets.only(bottom: 8),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: isEventCard
                                  ? Colors.red.withOpacity(0.4)
                                  : AppColors.brandGreen.withOpacity(0.25),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: isEventCard
                                    ? Colors.red.withOpacity(0.6)
                                    : AppColors.brandGreen.withOpacity(0.4),
                                width: 1,
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  isEventCard
                                      ? Icons.calendar_today_rounded
                                      : Icons.auto_awesome_rounded,
                                  size: 11,
                                  color: Colors.white,
                                ),
                                const SizedBox(width: 4),
                                Flexible(
                                  child: Text(
                                    displayTitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 9.5,
                                      fontWeight: FontWeight.w900,
                                      color: Colors.white,
                                      letterSpacing: 0.5,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          );
                        })(),
                        Text(
                          place.name,
                          style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                            height: 1.2,
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            PlaceRating(
                              place: place,
                              iconSize: 14,
                              textStyle: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                                color: Colors.white,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Icon(
                              Icons.location_on_rounded,
                              size: 12,
                              color: Colors.white.withOpacity(0.7),
                            ),
                            const SizedBox(width: 3),
                            Expanded(
                              child: Text(
                                _getAccurateDistanceString(place, matchedExp),
                                style: TextStyle(
                                  fontSize: 12,
                                  color: Colors.white.withOpacity(0.7),
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(12),
                            gradient: AppColors.primaryGradient,
                          ),
                          child: const Text(
                            'Explore →',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        )
        .animate()
        .fade(delay: Duration(milliseconds: 100 * index))
        .slideX(begin: 0.1, end: 0);
  }

  void _showAiPlaceDetailsBottomSheet(
    AttractionEntity place,
    Map<String, String> aiDetails,
  ) {
    final distText = _getAccurateDistanceString(place);
    final hasImage = place.photoUrls.isNotEmpty;
    final imageUrl = hasImage ? place.photoUrls.first : null;
    final resolvedUrl = imageUrl != null && imageUrl.startsWith('/')
        ? '${ApiConstants.baseUrl}$imageUrl'
        : imageUrl;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        return Container(
          height: MediaQuery.of(context).size.height * 0.75,
          decoration: BoxDecoration(
            color: const Color(0xFF0A1018), // Dark theme matching app
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
            border: Border.all(
              color: Colors.white.withOpacity(0.12),
              width: 1.5,
            ),
          ),
          child: ClipRRect(
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Top Hero Image / Gradient Block
                Stack(
                  children: [
                    Container(
                      height: 180,
                      width: double.infinity,
                      child: resolvedUrl != null && resolvedUrl.isNotEmpty
                          ? CachedNetworkImage(
                              imageUrl: resolvedUrl,
                              fit: BoxFit.cover,
                              memCacheWidth: 1080, // 180dp-tall hero at 3x DPR
                              placeholder: (_, __) => Container(
                                color: AppColors.surfaceVariant,
                                child: const Center(
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white24,
                                  ),
                                ),
                              ),
                              errorWidget: (_, __, ___) =>
                                  Container(color: AppColors.surfaceVariant),
                            )
                          : Container(
                              decoration: const BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topLeft,
                                  end: Alignment.bottomRight,
                                  colors: [
                                    Color(0xFF0F1E36),
                                    Color(0xFF050B14),
                                  ],
                                ),
                              ),
                              child: Center(
                                child: Opacity(
                                  opacity: 0.15,
                                  child: Icon(
                                    _getCategoryIcon(
                                      place.categoryName ?? 'Attraction',
                                      place.name,
                                    ),
                                    size: 80,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                            ),
                    ),
                    Positioned.fill(
                      child: Container(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.bottomCenter,
                            end: Alignment.topCenter,
                            colors: [
                              const Color(0xFF0A1018),
                              const Color(0xFF0A1018).withOpacity(0.4),
                              Colors.transparent,
                            ],
                          ),
                        ),
                      ),
                    ),
                    // Drag indicator
                    Align(
                      alignment: Alignment.topCenter,
                      child: Container(
                        width: 40,
                        height: 5,
                        margin: const EdgeInsets.only(top: 10),
                        decoration: BoxDecoration(
                          color: Colors.white.withOpacity(0.3),
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                    ),
                    // Close button
                    Positioned(
                      top: 15,
                      right: 15,
                      child: CircleAvatar(
                        backgroundColor: Colors.black.withOpacity(0.4),
                        radius: 18,
                        child: IconButton(
                          padding: EdgeInsets.zero,
                          icon: const Icon(
                            Icons.close,
                            color: Colors.white,
                            size: 18,
                          ),
                          onPressed: () => Navigator.pop(context),
                        ),
                      ),
                    ),
                  ],
                ),
                // Details area
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    child: ListView(
                      children: [
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(8),
                                color: AppColors.actionTeal.withOpacity(0.15),
                                border: Border.all(
                                  color: AppColors.actionTeal.withOpacity(0.3),
                                ),
                              ),
                              child: Text(
                                place.categoryName?.toUpperCase() ??
                                    'ATTRACTION',
                                style: const TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w800,
                                  color: AppColors.actionTeal,
                                ),
                              ),
                            ),
                            if (aiDetails['confidence'] != null) ...[
                              const SizedBox(width: 10),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(8),
                                  color: AppColors.ratingGold.withOpacity(0.15),
                                  border: Border.all(
                                    color: AppColors.ratingGold.withOpacity(
                                      0.3,
                                    ),
                                  ),
                                ),
                                child: Text(
                                  'Confidence: ${aiDetails['confidence']}',
                                  style: const TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w800,
                                    color: AppColors.ratingGold,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 14),
                        Text(
                          place.name,
                          style: const TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            PlaceRating(
                              place: place,
                              iconSize: 16,
                              textStyle: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: Colors.white,
                              ),
                            ),
                            const SizedBox(width: 16),
                            const Icon(
                              Icons.location_on_rounded,
                              size: 14,
                              color: AppColors.textSecondary,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              distText,
                              style: const TextStyle(
                                fontSize: 13,
                                color: AppColors.textSecondary,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 20),
                        const Text(
                          'WHY YOU\'LL LOVE IT',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            color: AppColors.actionTeal,
                            letterSpacing: 1,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          aiDetails['why'] ??
                              'A highly rated local recommendation.',
                          style: TextStyle(
                            fontSize: 14,
                            color: Colors.white.withOpacity(0.9),
                            height: 1.4,
                          ),
                        ),
                        const SizedBox(height: 20),
                        const Divider(color: Colors.white10),
                        const SizedBox(height: 12),
                        // Grid of key info
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            if (aiDetails['when'] != null)
                              Expanded(
                                child: _buildInfoGridCell(
                                  'When',
                                  aiDetails['when']!,
                                  Icons.access_time_filled_rounded,
                                ),
                              ),
                            if (aiDetails['cost'] != null)
                              Expanded(
                                child: _buildInfoGridCell(
                                  'Cost',
                                  aiDetails['cost']!,
                                  Icons.attach_money_rounded,
                                ),
                              ),
                            if (aiDetails['bestFor'] != null)
                              Expanded(
                                child: _buildInfoGridCell(
                                  'Best For',
                                  aiDetails['bestFor']!,
                                  Icons.people_alt_rounded,
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 30),
                        // Navigate / Details Button
                        SizedBox(
                          width: double.infinity,
                          height: 52,
                          child: ElevatedButton(
                            onPressed: () {
                              final pageNav = Navigator.of(context);
                              Navigator.pop(sheetContext);
                              pageNav.push(
                                MaterialPageRoute(
                                  builder: (_) => AttractionDetailPage(
                                    id: place.id,
                                    name: place.name,
                                    category:
                                        place.categoryName ?? 'Attraction',
                                    rating: place.rating,
                                    distance: distText,
                                    emoji: '📍',
                                    imageUrl: place.photoUrls.isNotEmpty
                                        ? place.photoUrls.first
                                        : null,
                                    latitude: place.latitude,
                                    longitude: place.longitude,
                                    reviewCount: place.reviewCount,
                                    aiWhy: aiDetails['why'],
                                    aiWhen: aiDetails['when'],
                                    aiCost: aiDetails['cost'],
                                    aiBestFor: aiDetails['bestFor'],
                                    aiConfidence: aiDetails['confidence'],
                                  ),
                                ),
                              );
                            },
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppColors.brandGreen,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(16),
                              ),
                            ),
                            child: const Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(Icons.explore, color: Colors.white),
                                SizedBox(width: 8),
                                Text(
                                  'Explore details & Navigation',
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w800,
                                    color: Colors.white,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 20),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildInfoGridCell(String label, String value, IconData icon) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, size: 14, color: AppColors.actionTeal),
            const SizedBox(width: 6),
            Text(
              label.toUpperCase(),
              style: const TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w800,
                color: AppColors.textTertiary,
                letterSpacing: 0.5,
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          value,
          style: const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: Colors.white,
          ),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
      ],
    );
  }

  String _getCategoryImagePath(String category) {
    final cat = category.toLowerCase();
    if (cat.contains('nature') || cat.contains('beach') || cat.contains('park')) {
      return 'assets/images/cat_nature.png';
    }
    if (cat.contains('poi') ||
        cat.contains('historic') ||
        cat.contains('history') ||
        cat.contains('museum') ||
        cat.contains('attraction')) {
      return 'assets/images/cat_historical.png';
    }
    if (cat.contains('hotel') || cat.contains('stay'))
      return 'assets/images/cat_hotels.png';
    if (cat.contains('shop') || cat.contains('market') || cat.contains('mall') || cat.contains('store')) {
      return 'assets/images/cat_shopping.png';
    }
    if (cat.contains('food') || cat.contains('drink') || cat.contains('restaurant') || cat.contains('cafe') || cat.contains('dining')) {
      return 'assets/images/cat_food.png';
    }
    if (cat.contains('hospital'))
      return 'assets/images/cat_hospital.png';
    if (cat.contains('medical') || cat.contains('pharmacy') || cat.contains('clinic'))
      return 'assets/images/cat_medical.png';
    return 'assets/images/cat_nature.png'; // default
  }

  Color _getCategoryColor(String category) {
    switch (category) {
      case 'Food':
      case 'Food & Drink':
        return Colors.orange.withOpacity(0.15);
      case 'POI':
      case 'Attractions':
        return const Color(0xFF00BFA5).withOpacity(0.15);
      case 'Nature':
      case 'Beach':
        return const Color(0xFF2E7D32).withOpacity(0.15);
      case 'Shopping':
        return Colors.blue.withOpacity(0.15);
      case 'Medical':
        return const Color(0xFFEF5350).withOpacity(0.15);
      case 'Hospital':
        return const Color(0xFFC62828).withOpacity(0.15);
      default:
        return Colors.grey.withOpacity(0.15);
    }
  }

  Color _getCategoryBorderColor(String category) {
    switch (category) {
      case 'Food':
      case 'Food & Drink':
        return Colors.orange.withOpacity(0.40);
      case 'POI':
      case 'Attractions':
        return Colors.teal.withOpacity(0.40);
      case 'Nature':
      case 'Beach':
        return const Color(0xFF2E7D32).withOpacity(0.40);
      case 'Shopping':
        return Colors.blue.withOpacity(0.40);
      case 'Medical':
        return const Color(0xFFEF5350).withOpacity(0.40);
      case 'Hospital':
        return const Color(0xFFC62828).withOpacity(0.40);
      default:
        return Colors.white.withOpacity(0.25);
    }
  }

  String _getDirectionString(
    double? userLat,
    double? userLng,
    double placeLat,
    double placeLng,
  ) {
    if (userLat == null || userLng == null) return '';
    final latDiff = placeLat - userLat;
    final lngDiff = placeLng - userLng;

    // Simple 8-point compass calculation
    final angle = atan2(lngDiff, latDiff) * 180 / pi;
    final normalizedAngle = (angle + 360) % 360;

    if (normalizedAngle >= 337.5 || normalizedAngle < 22.5) return 'N';
    if (normalizedAngle >= 22.5 && normalizedAngle < 67.5) return 'NE';
    if (normalizedAngle >= 67.5 && normalizedAngle < 112.5) return 'E';
    if (normalizedAngle >= 112.5 && normalizedAngle < 157.5) return 'SE';
    if (normalizedAngle >= 157.5 && normalizedAngle < 202.5) return 'S';
    if (normalizedAngle >= 202.5 && normalizedAngle < 247.5) return 'SW';
    if (normalizedAngle >= 247.5 && normalizedAngle < 292.5) return 'W';
    return 'NW';
  }

  Widget _buildCategoryCard(
    String categoryName,
    List<AttractionEntity> places,
    int index,
    MapStatus status,
  ) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 24, top: 12),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          // 1. Frosted Glass Background
          Positioned.fill(
            child: Container(
              decoration: BoxDecoration(
                color: Colors.black.withOpacity(
                  0.25,
                ), // Dark frosted glass style
                borderRadius: BorderRadius.circular(24),
                border: Border.all(
                  color: _getCategoryBorderColor(categoryName),
                  width: 1.0,
                ),
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    Colors.black.withOpacity(0.35), // darker frosted look
                    _getCategoryColor(categoryName),
                  ],
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withOpacity(0.12),
                    blurRadius: 15,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
            ),
          ),
          // 2. 3D Pop-out Category Icon (rendered behind text, but on top of card background)
          Positioned(
            top: -24,
            right: -4,
            child: Image.asset(
              _getCategoryImagePath(categoryName),
              width: 88,
              height: 88,
              fit: BoxFit.contain,
            ),
          ),
          // 3. Card Content (defines size of the stack)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                // Category Header Badge & Distance meter row
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white.withOpacity(0.1),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: _getCategoryBorderColor(categoryName),
                          width: 0.6,
                        ),
                      ),
                      child: Text(
                        categoryName,
                        style: const TextStyle(
                          color: AppColors.textPrimary,
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.2,
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(
                        right: 90,
                      ), // Shift left to clear the larger top-right 3D icon
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: _getCategoryBorderColor(
                            categoryName,
                          ).withOpacity(0.12),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: _getCategoryBorderColor(
                              categoryName,
                            ).withOpacity(0.35),
                            width: 0.6,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.radar_rounded,
                              size: 11,
                              color: _getCategoryBorderColor(
                                categoryName,
                              ).withOpacity(0.95),
                            ),
                            const SizedBox(width: 4),
                            Text(
                              // Read off the band table rather than hardcoded:
                              // six categories with four different ranges is
                              // more than a ternary can stay honest about.
                              '0-${PlaceBands.maxKmFor(categoryName).toStringAsFixed(0)} km',
                              style: TextStyle(
                                color: _getCategoryBorderColor(
                                  categoryName,
                                ).withOpacity(0.95),
                                fontSize: 9.5,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                // Places horizontal carousel!
                places.isEmpty
                    ? (status == MapStatus.loading
                        ? SizedBox(
                            height: 200,
                            child: Shimmer.fromColors(
                              baseColor: Colors.white.withOpacity(0.06),
                              highlightColor: Colors.white.withOpacity(0.18),
                              child: ListView.builder(
                                scrollDirection: Axis.horizontal,
                                padding: const EdgeInsets.only(bottom: 8),
                                itemCount: 3,
                                itemBuilder: (context, idx) {
                                  return Container(
                                    width: 170,
                                    margin: const EdgeInsets.only(right: 12),
                                    decoration: BoxDecoration(
                                      color: Colors.white,
                                      borderRadius: BorderRadius.circular(16),
                                    ),
                                  );
                                },
                              ),
                            ),
                          )
                        : () {
                            final String err =
                                GooglePlacesService.lastErrorFor(categoryName);
                            return SizedBox(
                              height: 200,
                              child: Center(
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 24),
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Icon(
                                        categoryName == 'Medical'
                                            ? Icons.local_pharmacy_outlined
                                            : categoryName == 'Hospital'
                                                ? Icons.local_hospital_outlined
                                                : categoryName == 'Nature'
                                                    ? Icons.park_outlined
                                                    : Icons.map_outlined,
                                        color: Colors.white.withOpacity(0.35),
                                        size: 36,
                                      ),
                                      const SizedBox(height: 10),
                                      Text(
                                        err.isNotEmpty
                                            ? err
                                            : 'No $categoryName found within '
                                                '${PlaceBands.maxKmFor(categoryName).toStringAsFixed(0)} km.',
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          color: Colors.white.withOpacity(0.55),
                                          fontSize: 12.5,
                                          fontStyle: FontStyle.italic,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          }())
                    : SizedBox(
                        height: 200,
                        child: ListView.builder(
                          scrollDirection: Axis.horizontal,
                          padding: const EdgeInsets.only(bottom: 8),
                          itemCount: () {
                            final Set<String> seenIds = {};
                            final List<AttractionEntity> uniquePlaces = [];
                            for (final p in places) {
                              if (!seenIds.contains(p.id)) {
                                seenIds.add(p.id);
                                uniquePlaces.add(p);
                              }
                            }
                            return uniquePlaces.take(15).length;
                          }(),
                          itemBuilder: (context, idx) {
                            final Set<String> seenIds = {};
                            final List<AttractionEntity> uniquePlaces = [];
                            for (final p in places) {
                              if (!seenIds.contains(p.id)) {
                                seenIds.add(p.id);
                                uniquePlaces.add(p);
                              }
                            }
                            final finalPlaces = uniquePlaces.take(15).toList();
                            final place = finalPlaces[idx];
                            return _buildCategoryPlaceCard(place, categoryName);
                          },
                        ),
                      ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHiddenGemCards(List<AttractionEntity> attractions, MapStatus status) {

    // The same split Discovery uses, over the same pool.
    //
    // This screen used to build its own `grouped` map from `attractions` alone,
    // with a private copy of the section rules. That pool excluded
    // `bandedPlaces` — the backend's distance-banded fetch — so Around You was
    // choosing from a strictly smaller set than the Discovery tab it is meant
    // to be a shortcut into. At Kinniya that left the Nature card with five
    // weak places while the Nature tab listed far more, from the same server.
    final Map<String, List<AttractionEntity>> grouped =
        PlaceSections.sectionsFrom(context.read<MapBloc>().state);

    int compareDistanceAndRating(AttractionEntity a, AttractionEntity b) {
      final distA = _getAccurateDistanceM(a);
      final distB = _getAccurateDistanceM(b);
      if ((distA - distB).abs() < 100) {
        final rateA = a.rating ?? 0.0;
        final rateB = b.rating ?? 0.0;
        return rateB.compareTo(rateA);
      }
      return distA.compareTo(distB);
    }


    // ── Distance-band selection ────────────────────────────────────────────
    // Each section fills from the category's three distance bands on the quotas
    // in PlaceBands.bandQuotas, so the list reads as a progression outward
    // instead of a dozen variations on whatever happens to be closest.
    //
    // The backend's banded result is preferred where it has arrived: it can
    // issue extra Google requests aimed at a band that came up short, which
    // this screen cannot — a circle centred on the user never reaches a
    // 25–50 km band however wide the radius. Where it hasn't arrived yet, the
    // map's own places are banded locally so the section still fills.
    final bandedFromBackend = context.read<MapBloc>().state.bandedPlaces;

    // Claimed across every section, not just within one.
    //
    // The database holds the same real place under several rows — "Pasikudah
    // Beach" exists twice under POI and once under Attractions — so a place can
    // occupy a slot in two cards at once and read as a duplicate. Sections are
    // filled in PlaceBands.sections order and the first to claim a place keeps
    // it. Names are matched alongside ids because the duplicate rows have
    // different ids; what they share is the name and the coordinates.
    //
    // This cannot catch rows that are the same place spelled differently
    // ("Pasikuda Beach" vs "Pasikudah Beach", 832m apart) — those are distinct
    // to every check available here, and only a merge in the database fixes it.
    final claimedIds = <String>{};
    final claimedNames = <String>{};
    bool claim(AttractionEntity p) {
      final name = p.name.trim().toLowerCase();
      if (claimedIds.contains(p.id) || claimedNames.contains(name)) return false;
      claimedIds.add(p.id);
      claimedNames.add(name);
      return true;
    }

    // A band keeps its reserved slots only while it can fill them with places
    // clearing this bar; below it the slot goes back to a nearer band. The
    // quotas assume places thin out with distance, which is true in the country
    // and false in a town: Batticaloa's shops are all inside 7km, so reserving
    // three slots for 10–15km dragged in a tailor with 3 reviews while Abans
    // (73 reviews, 0.7km) went unused.
    const int minReviewsForBandSlot = 10;

    // Reviews from Google and from our travellers together; then the combined
    // score, which also orders free-map-data places by popularity.
    int byPopularity(AttractionEntity a, AttractionEntity b) {
      final byReviews = PlaceScore.reviews(b).compareTo(PlaceScore.reviews(a));
      if (byReviews != 0) return byReviews;
      final byScore = PlaceScore.combined(b).compareTo(PlaceScore.combined(a));
      if (byScore != 0) return byScore;
      return _getAccurateDistanceM(a).compareTo(_getAccurateDistanceM(b));
    }

    for (final category in PlaceBands.sections) {
      final fromBackendRaw = bandedFromBackend[category];
      if (fromBackendRaw != null && fromBackendRaw.isNotEmpty) {
        // Admin-managed exclude keywords (see the admin panel's "Exclude
        // Keywords" section) hide a place from this card only. Discover reads
        // the same `bandedFromBackend` pool through PlaceSections.sectionsFrom
        // and never looks at `excludedByKeyword`, so a keyword-excluded place
        // still shows there — that duplication is the whole point of the
        // keyword existing.
        final fromBackend = [
          for (final band in fromBackendRaw)
            band.where((p) => !p.excludedByKeyword).toList()
        ];
        // The backend is asked for Discovery-depth bands so one fetch serves
        // both surfaces. Around You is the quick-access strip, so it takes only
        // its quota off the top of each band — the rest stays in state for the
        // Discovery tabs to list.
        //
        // Ordered by review count rather than the backend's rating score: this
        // card is meant to read as the places people actually go to, and that
        // order answers "which is best rated?" instead — two reviews at 5.0
        // outrank seven at 3.0. Reordering here leaves Discovery's slice, which
        // is decided by that same backend order, untouched.
        final trimmed = <AttractionEntity>[];
        final ranked = [
          for (final band in fromBackend) [...band]..sort(byPopularity)
        ];

        var spareSlots = 0;
        for (var i = 0; i < ranked.length; i++) {
          final quota = PlaceBands.quotaForBand(i);
          var taken = 0;
          for (final p in ranked[i]) {
            if (taken >= quota) break;
            if (PlaceScore.reviews(p) < minReviewsForBandSlot) continue;
            if (!claim(p)) continue;
            trimmed.add(p);
            taken++;
          }
          spareSlots += quota - taken;
        }

        // Nearest band first, so a slot a far band could not earn is spent on
        // the closest strong place rather than the next-farthest weak one.
        for (var i = 0; i < ranked.length && spareSlots > 0; i++) {
          for (final p in ranked[i]) {
            if (spareSlots <= 0) break;
            if (PlaceScore.reviews(p) < minReviewsForBandSlot) continue;
            if (!claim(p)) continue;
            trimmed.add(p);
            spareSlots--;
          }
        }

        // A band can hold fewer places than its quota — central Colombo has
        // only three pharmacies inside 10 km — and the shortfall would
        // otherwise just shrink the card. Make it up from whatever is left,
        // best-known first, so the count holds at ten even where nothing clears
        // the bar.
        if (trimmed.length < PlaceBands.totalPerCategory) {
          final spare = fromBackend.expand((band) => band).toList()
            ..sort(byPopularity);
          for (final p in spare) {
            if (trimmed.length >= PlaceBands.totalPerCategory) break;
            if (!claim(p)) continue;
            trimmed.add(p);
          }
        }

        if (trimmed.isNotEmpty) {
          trimmed.sort((a, b) =>
              _getAccurateDistanceM(a).compareTo(_getAccurateDistanceM(b)));
          grouped[category] = trimmed;
          continue;
        }
      }
      // Nothing from the backend for this section. Say so in the log, with the
      // size of the local pool standing in for it — a card quietly showing five
      // weak places instead of the backend's ten looks like bad data rather
      // than a fetch that never landed, and the two need telling apart.
      // Do not fall back to past locations; show fresh data for current position only
      grouped[category] = [];
    }

    final allGroupedPlaces = grouped.values.expand((x) => x).toList();
    if (allGroupedPlaces.isNotEmpty && !_isFetchingRouteDistances) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _batchFetchRouteDistances(allGroupedPlaces);
      });
    }

    final bool isLoadingAny = status == MapStatus.loading ||
        status == MapStatus.initial ||
        context.read<MapBloc>().state.enrichingCategories.isNotEmpty ||
        context.read<MapBloc>().state.loadingBandCategories.isNotEmpty ||
        grouped.values.every((l) => l.isEmpty);

    final int rawMaxPlaces = grouped.values
        .map((l) => l.length)
        .fold(0, (max, len) => len > max ? len : max);

    final int effectiveMaxPlaces = isLoadingAny
        ? 10
        : (rawMaxPlaces == 0 ? 0 : rawMaxPlaces.clamp(1, 10));

    // Explorer's locked third-band row (LockedBandRow) sits under the list:
    // the card grows by its height, or the column overflows.
    final double lockedRowExtra =
        PlaceBands.sections.any(PlanGate.bandsLimited) ? 44.0 : 0.0;
    final double cardHeight = effectiveMaxPlaces == 0
        ? 160.0
        : (76.0 + effectiveMaxPlaces * 37.0).clamp(160.0, 448.0) + lockedRowExtra;

    // Six streamlined cards, in the order PlaceBands.sections declares.
    return SizedBox(
      height: cardHeight,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(24, 6, 24, 6),
        itemCount: PlaceBands.sections.length,
        separatorBuilder: (_, __) => const SizedBox(width: 16),
        itemBuilder: (_, i) {
          final category = PlaceBands.sections[i];
          _ensureSectionRequested(category);
          return _buildCategoryPanel(category, grouped[category]!, status);
        },
      ),
    );
  }

  Widget _buildCategoryPanel(String categoryName, List<AttractionEntity> places, MapStatus status) {
    Color themeColor;
    Color lightTint;
    String displayTitle = categoryName;

    switch (categoryName) {
      case 'Food & Drink':
        themeColor = Colors.orange;
        lightTint = const Color(0xFFFFF3E0);
        break;
      case 'POI':
        displayTitle = 'POI - Point of Interest';
        themeColor = const Color(0xFF00BFA5);
        lightTint = const Color(0xFFE0F2F1);
        break;
      case 'Nature':
        displayTitle = 'Nature';
        themeColor = const Color(0xFF2E7D32);
        lightTint = const Color(0xFFE8F5E9);
        break;
      case 'Shopping':
        themeColor = const Color(0xFF2979FF);
        lightTint = const Color(0xFFE3F2FD);
        break;
      case 'Medical':
        // Lighter than Hospital: the two sit side by side, and the darker red
        // should read as the more urgent of the pair.
        displayTitle = 'Medical';
        themeColor = const Color(0xFFEF5350);
        lightTint = const Color(0xFFFFEBEE);
        break;
      case 'Hospital':
        displayTitle = 'Hospitals';
        themeColor = const Color(0xFFC62828);
        lightTint = const Color(0xFFFFCDD2);
        break;
      default:
        themeColor = Colors.grey;
        lightTint = const Color(0xFFF5F5F5);
    }

    final int targetDiscoverTab = DiscoverPage.tabIndexFor(categoryName);

    final mapState = context.read<MapBloc>().state;
    final mapBloc = context.read<MapBloc>();
    final bool isCategoryLoading = mapState.loadingBandCategories.contains(categoryName) ||
        mapState.enrichingCategories.contains(categoryName);
    // A section nobody has asked for yet reads as loading, not as empty. Only
    // the first two are fetched on open; the rest are requested as their card
    // scrolls into view, and until that lands "no places" here means "not
    // fetched", which should shimmer rather than say there is nothing nearby.
    final bool isAwaitingLazyFetch =
        places.isEmpty && mapBloc.needsBandFetch(categoryName);
    final bool isLoadingState = (status == MapStatus.loading ||
        status == MapStatus.initial ||
        isCategoryLoading ||
        isAwaitingLazyFetch);

    if (places.isEmpty && !isLoadingState) {
      return Align(
        alignment: Alignment.topCenter,
        child: Container(
          width: 320,
          height: 148,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Colors.white.withOpacity(0.92),
                Colors.white.withOpacity(0.70),
              ],
            ),
            borderRadius: BorderRadius.circular(24),
            border: Border.all(
              color: themeColor.withOpacity(0.24),
              width: 1.2,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(0.05),
                blurRadius: 20,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: Center(
            child: Text(
              'No $categoryName nearby',
              style: const TextStyle(
                color: Colors.black87,
                fontWeight: FontWeight.w600,
                fontSize: 14,
              ),
            ),
          ),
        ),
      );
    }

    final String maxRange =
        '0-${PlaceBands.maxKmFor(categoryName).toStringAsFixed(0)} kms';

    return Align(
      alignment: Alignment.topCenter,
      child: Container(
        width: 320,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(24),
          border: Border.all(
            color: themeColor.withOpacity(0.24),
            width: 1.2,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(0.05),
              blurRadius: 20,
              offset: const Offset(0, 8),
            ),
            BoxShadow(
              color: Colors.black.withOpacity(0.02),
              blurRadius: 8,
              offset: const Offset(0, 2),
            ),
          ],
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              lightTint.withOpacity(0.92),
              Colors.white.withOpacity(0.80),
            ],
          ),
        ),
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned(
              top: -6,
              right: 0,
              child: Opacity(
                opacity: 0.85,
                child: Image.asset(
                  _getCategoryImagePath(categoryName),
                  width: 56,
                  height: 56,
                  fit: BoxFit.contain,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Flexible(
                        child: GestureDetector(
                          onTap: () {
                            HomePage.homeKey.currentState?.switchToDiscover(initialTab: targetDiscoverTab);
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                            decoration: BoxDecoration(
                              color: themeColor.withOpacity(0.08),
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(color: themeColor.withOpacity(0.20), width: 0.8),
                            ),
                            child: Text(
                              displayTitle,
                              style: TextStyle(color: themeColor, fontSize: 13.5, fontWeight: FontWeight.w800),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Stack(
                        alignment: Alignment.center,
                        children: [
                          Container(
                            width: 12,
                            height: 12,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: themeColor.withOpacity(0.35),
                                width: 1.2,
                              ),
                            ),
                          ),
                          Container(
                            width: 6,
                            height: 6,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: themeColor.withOpacity(0.60),
                                width: 1.0,
                              ),
                            ),
                          ),
                          Container(
                            width: 2.5,
                            height: 2.5,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: themeColor,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(width: 4),
                      Text(
                        maxRange,
                        style: TextStyle(color: themeColor.withOpacity(0.8), fontSize: 10.5, fontWeight: FontWeight.w700),
                      ),
                    ],
                  ),
                  const SizedBox(height: 9),
                  Builder(builder: (_) {
                    final displayPlaces = places.take(10).toList();
                    final int loadedCount = displayPlaces.length;
                    final int targetSlotCount = isLoadingState ? 10 : loadedCount;
                    final int itemCount = targetSlotCount.clamp(0, 10);

                    return ListView.separated(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      padding: EdgeInsets.zero,
                      itemCount: itemCount,
                      separatorBuilder: (context, index) => const SizedBox(height: 4.5),
                      itemBuilder: (context, index) {
                        if (index >= loadedCount) {
                          return WaveSkeletonRow(themeColor: themeColor, height: 31.0);
                        }
                        final place = displayPlaces[index];
                      final distKm = _getAccurateDistanceM(place) / 1000.0;
                      final distStr = distKm < 1.0 ? '${(distKm * 1000).toInt()}m' : '${distKm.toStringAsFixed(1)}km';
                      final direction = _getDirectionString(_userLatitude, _userLongitude, place.latitude ?? 0.0, place.longitude ?? 0.0);
                      final ratingVal = place.rating;

                      return Container(
                        height: 31.0,
                        decoration: BoxDecoration(
                          color: Colors.white.withOpacity(0.92),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: themeColor.withOpacity(0.18),
                            width: 0.8,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withOpacity(0.03),
                              blurRadius: 4,
                              offset: const Offset(0, 1.5),
                            ),
                          ],
                        ),
                        child: Material(
                          color: Colors.transparent,
                          child: InkWell(
                            borderRadius: BorderRadius.circular(10),
                            onTap: () {
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => AttractionDetailPage(
                                    id: place.id,
                                    name: place.name,
                                    category: place.categoryName ?? (categoryName == 'POI' ? 'POI' : categoryName),
                                    rating: place.rating,
                                    distance: distStr,
                                    emoji: '📍',
                                    imageUrl: place.photoUrls.isNotEmpty ? place.photoUrls.first : null,
                                    latitude: place.latitude,
                                    longitude: place.longitude,
                                  ),
                                ),
                              );
                            },
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 9),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.center,
                                children: [
                                  Expanded(
                                    child: Text(
                                      place.name,
                                      style: const TextStyle(
                                        color: Color(0xFF1E293B),
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  if (ratingVal != null && ratingVal > 0) ...[
                                    Icon(
                                      Icons.star_rounded,
                                      size: 12,
                                      color: AppColors.warning,
                                    ),
                                    const SizedBox(width: 2),
                                    Text(
                                      ratingVal.toStringAsFixed(1),
                                      style: const TextStyle(
                                        color: Color(0xFF334155),
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    const SizedBox(width: 4),
                                    const Text(
                                      '•',
                                      style: TextStyle(
                                        color: Color(0xFF94A3B8),
                                        fontSize: 10,
                                      ),
                                    ),
                                    const SizedBox(width: 4),
                                  ],
                                  Text(
                                    distStr,
                                    style: TextStyle(
                                      color: themeColor.withOpacity(0.9),
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  const SizedBox(width: 5),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1.5),
                                    decoration: BoxDecoration(
                                      color: themeColor.withOpacity(0.12),
                                      borderRadius: BorderRadius.circular(4),
                                      border: Border.all(
                                        color: themeColor.withOpacity(0.20),
                                        width: 0.6,
                                      ),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          direction,
                                          style: TextStyle(
                                            color: themeColor,
                                            fontSize: 8.5,
                                            fontWeight: FontWeight.w900,
                                          ),
                                        ),
                                        const SizedBox(width: 2),
                                        Icon(
                                          Icons.chevron_right_rounded,
                                          size: 10,
                                          color: themeColor,
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  );
                }),
                  // Explorer sees the nearest two bands: the third, locked.
                  if (PlanGate.bandsLimited(categoryName) &&
                      PlaceBands.forCategory(categoryName).length >= 3)
                    LockedBandRow(
                      themeColor: themeColor,
                      fromKm: PlaceBands.forCategory(categoryName)[2].minKm,
                      toKm: PlaceBands.forCategory(categoryName)[2].maxKm,
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildClusterSuggestion(List<AttractionEntity> attractions) {
    // Commented out by client request (will restore in the future)
    return const SizedBox.shrink();
    if (attractions.isEmpty) return const SizedBox.shrink();

    // Deduplicate attractions to make sure no two stops on the walk route are the same
    final List<AttractionEntity> uniqueAttractions = [];
    final Set<String> seenNames = {};
    final Set<String> seenIds = {};
    for (final p in attractions) {
      final normName = p.name.trim().toLowerCase();
      if (!seenNames.contains(normName) && !seenIds.contains(p.id)) {
        seenNames.add(normName);
        seenIds.add(p.id);
        uniqueAttractions.add(p);
      }
    }

    if (uniqueAttractions.isEmpty) return const SizedBox.shrink();

    return GlassCard(
      padding: const EdgeInsets.all(20),
      glowColor: AppColors.brandGreen,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: AppColors.brandGradient,
                ),
                child: const Icon(
                  Icons.route_rounded,
                  color: Colors.white,
                  size: 18,
                ),
              ),
              const SizedBox(width: 12),
              const Text(
                'Take a walk',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: AppColors.brandGreen,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          // Route items
          ...uniqueAttractions.take(5).toList().asMap().entries.map((entry) {
            final p = entry.value;
            final i = entry.key;
            final totalStops = min(uniqueAttractions.length, 5);

            final dist = p.distanceM;
            final distLabel = dist == null
                ? '—'
                : (dist < 1000
                      ? '${dist.toInt()} m'
                      : '${(dist / 1000).toStringAsFixed(1)} km');
            final walkMin = dist == null ? 0 : (dist / 80).round();
            final walkLabel = walkMin <= 0 ? '' : ' · $walkMin min walk';
            final info = '$distLabel$walkLabel';

            return Column(
              children: [
                _buildRouteItem('${i + 1}', p.name, info, AppColors.primary),
                if (i < totalStops - 1) _buildRouteConnector(),
              ],
            );
          }),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: AppColors.brandGreen.withOpacity(0.35),
                ),
              ),
              child: TextButton(
                onPressed: () => launchMiniTour(
                  context,
                  lat: _userLatitude,
                  lng: _userLongitude,
                  areaName: _currentLocationName,
                  preFetchedPlaces: uniqueAttractions,
                ),
                child: const Text(
                  'START TOUR',
                  style: TextStyle(
                    color: AppColors.brandGreen,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.5,
                    fontSize: 13,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRouteItem(String num, String name, String info, Color color) {
    return Row(
      children: [
        Container(
          width: 28,
          height: 28,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: Colors.black.withOpacity(0.05),
            border: Border.all(color: Colors.black.withOpacity(0.1)),
          ),
          child: Center(
            child: Text(
              num,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: Colors.black,
              ),
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            name,
            style: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: AppColors.textPrimary,
            ),
          ),
        ),
        Text(
          info,
          style: TextStyle(fontSize: 11, color: AppColors.textTertiary),
        ),
      ],
    );
  }

  Widget _buildRouteConnector() {
    return Padding(
      padding: const EdgeInsets.only(left: 13),
      child: Container(width: 2, height: 20, color: AppColors.border),
    );
  }

  Widget _buildProximityAlert(AttractionEntity place) {
    return Positioned(
      bottom: 110,
      left: 20,
      right: 20,
      child:
          GlassCard(
                padding: const EdgeInsets.all(20),
                glowColor: AppColors.primary,
                child: Column(
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: AppColors.primary.withOpacity(0.15),
                          ),
                          child: Icon(
                            Icons.location_on_rounded,
                            color: AppColors.primary,
                            size: 22,
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'PROXIMITY ALERT',
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w800,
                                  color: AppColors.primary,
                                  letterSpacing: 1.5,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'You are near ${place.name}',
                                style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.textPrimary,
                                ),
                              ),
                            ],
                          ),
                        ),
                        GestureDetector(
                          onTap: () =>
                              setState(() => _showProximityAlert = false),
                          child: Icon(
                            Icons.close_rounded,
                            color: AppColors.textTertiary,
                            size: 20,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        Expanded(
                          child: Container(
                            height: 44,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(14),
                              gradient: AppColors.primaryGradient,
                            ),
                            child: TextButton(
                              onPressed: () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => AttractionDetailPage(
                                    id: place.id,
                                    name: place.name,
                                    category:
                                        place.categoryName ?? 'Attraction',
                                    rating: place.rating,
                                    distance: _getAccurateDistanceString(place),
                                    emoji: '📍',
                                    imageUrl: place.photoUrls.isNotEmpty
                                        ? place.photoUrls.first
                                        : null,
                                    latitude: place.latitude,
                                    longitude: place.longitude,
                                    reviewCount: place.reviewCount,
                                  ),
                                ),
                              ),
                              child: const Text(
                                'View Details',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w700,
                                  fontSize: 13,
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Container(
                            height: 44,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: AppColors.secondary.withOpacity(0.4),
                              ),
                            ),
                            child: TextButton(
                              onPressed: () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => FeatureScreen(feature: AppFeature.ar, child: ArCameraPage(
                                    initialPlace: {
                                      'name': place.name,
                                      'category':
                                          place.categoryName ?? 'Attraction',
                                      'distance':
                                          '${(_getAccurateDistanceM(place)).toStringAsFixed(0)} m',
                                      'distanceM': _getAccurateDistanceM(place),
                                      'rating': place.rating ?? 0.0,
                                      'latitude': place.latitude,
                                      'longitude': place.longitude,
                                    },
                                  )),
                                ),
                              ),
                              child: Text(
                                'Start AR',
                                style: TextStyle(
                                  color: AppColors.secondary,
                                  fontWeight: FontWeight.w700,
                                  fontSize: 13,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              )
              .animate()
              .slideY(
                begin: 1,
                end: 0,
                duration: 500.ms,
                curve: Curves.easeOutBack,
              )
              .fade(),
    );
  }

  IconData _getCategoryIcon(String category, String name) {
    final cat = category.toLowerCase();
    final nm = name.toLowerCase();

    if (cat.contains('food') ||
        cat.contains('drink') ||
        cat.contains('restaurant') ||
        cat.contains('cafe') ||
        nm.contains('cafe') ||
        nm.contains('restaurant')) {
      if (cat.contains('cafe') ||
          cat.contains('coffee') ||
          nm.contains('cafe') ||
          nm.contains('coffee')) {
        return Icons.coffee_rounded;
      }
      if (cat.contains('street') ||
          cat.contains('fast') ||
          nm.contains('burger') ||
          nm.contains('pizza')) {
        return Icons.local_pizza_rounded;
      }
      return Icons.restaurant_rounded;
    }

    if (cat.contains('shop') ||
        cat.contains('mall') ||
        cat.contains('market') ||
        cat.contains('store')) {
      if (cat.contains('clothing') ||
          cat.contains('fashion') ||
          nm.contains('fashion') ||
          nm.contains('boutique')) {
        return Icons.shopping_bag_rounded;
      }
      if (cat.contains('market') ||
          cat.contains('local') ||
          nm.contains('market') ||
          nm.contains('bazaar')) {
        return Icons.storefront_rounded;
      }
      return Icons.shopping_cart_rounded;
    }

    if (cat.contains('hotel') ||
        cat.contains('accommodation') ||
        cat.contains('stay') ||
        cat.contains('lodging')) {
      return Icons.hotel_rounded;
    }

    if (cat.contains('park') ||
        cat.contains('nature') ||
        cat.contains('garden') ||
        cat.contains('forest') ||
        cat.contains('beach')) {
      return Icons.park_rounded;
    }

    if (cat.contains('museum') ||
        cat.contains('gallery') ||
        nm.contains('museum') ||
        nm.contains('gallery')) {
      return Icons.museum_rounded;
    }

    return Icons.attractions_rounded;
  }

  ImageProvider _getImageProvider(String? url, String category, String name) {
    return PlaceImageHelper.getImageProvider(url, category, name);
  }

  ImageProvider? _getNetworkImageProvider(String? url) {
    if (url == null || url.isEmpty || url == 'null') return null;
    String resolvedUrl = url;
    if (resolvedUrl.startsWith('/')) {
      resolvedUrl = '${ApiConstants.baseUrl}$resolvedUrl';
    }
    return CachedNetworkImageProvider(resolvedUrl);
  }

  bool _shouldShowImageForPlace(AttractionEntity place) {
    return true;
  }

  Widget _buildEmojiThumbnail(String? category) {
    final cat = (category ?? '').toLowerCase();
    final String emoji;
    if (cat.contains('food') ||
        cat.contains('drink') ||
        cat.contains('restaurant') ||
        cat.contains('cafe')) {
      emoji = '🍽';
    } else if (cat.contains('shop') ||
        cat.contains('mall') ||
        cat.contains('market')) {
      emoji = '🛍';
    } else if (cat.contains('hotel') || cat.contains('accommodation')) {
      emoji = '🏨';
    } else if (cat.contains('park') ||
        cat.contains('nature') ||
        cat.contains('garden')) {
      emoji = '🌿';
    } else if (cat.contains('museum') ||
        cat.contains('heritage') ||
        cat.contains('historic')) {
      emoji = '🏛';
    } else if (cat.contains('beach') ||
        cat.contains('coast') ||
        cat.contains('sea')) {
      emoji = '🏖';
    } else if (cat.contains('temple') ||
        cat.contains('religious') ||
        cat.contains('church')) {
      emoji = '⛩';
    } else {
      emoji = '📌';
    }
    return Container(
      width: 52,
      height: 52,
      decoration: BoxDecoration(
        color: AppColors.surfaceVariant,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Center(child: Text(emoji, style: const TextStyle(fontSize: 24))),
    );
  }

  Widget _buildCategoryPlaceCard(AttractionEntity place, String categoryName) {
    final distText = _getAccurateDistanceString(place);
    final dirText = _getDirectionString(
      _userLatitude,
      _userLongitude,
      place.latitude,
      place.longitude,
    );

    final hasImage = place.photoUrls.isNotEmpty;
    final imageUrl = hasImage ? place.photoUrls.first : null;
    final resolvedUrl = imageUrl != null && imageUrl.startsWith('/')
        ? '${ApiConstants.baseUrl}$imageUrl'
        : imageUrl;

    Widget buildFallbackBackground() {
      return Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Colors.white.withOpacity(0.05),
              Colors.white.withOpacity(0.12),
            ],
          ),
          border: Border.all(color: Colors.white.withOpacity(0.1)),
        ),
        child: Center(
          child: Opacity(
            opacity: 0.15,
            child: Icon(
              _getCategoryIcon(categoryName, place.name),
              size: 50,
              color: Colors.white,
            ),
          ),
        ),
      );
    }

    return GestureDetector(
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => AttractionDetailPage(
            id: place.id,
            name: place.name,
            category: place.categoryName ?? categoryName,
            rating: place.rating,
            distance: distText,
            emoji: '📍',
            imageUrl: place.photoUrls.isNotEmpty ? place.photoUrls.first : null,
            latitude: place.latitude,
            longitude: place.longitude,
            reviewCount: place.reviewCount,
          ),
        ),
      ),
      child: Container(
        width: 170,
        margin: const EdgeInsets.only(right: 12),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(0.2),
              blurRadius: 10,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: Stack(
            fit: StackFit.expand,
            children: [
              // Photo background
              resolvedUrl != null && resolvedUrl.isNotEmpty
                  ? CachedNetworkImage(
                      imageUrl: resolvedUrl,
                      fit: BoxFit.cover,
                      memCacheWidth: 1080, // rounded photo card at 3x DPR
                      placeholder: (_, __) => Container(
                        color: Colors.black.withOpacity(0.3),
                        child: const Center(
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white24,
                          ),
                        ),
                      ),
                      errorWidget: (_, __, ___) => buildFallbackBackground(),
                    )
                  : buildFallbackBackground(),
              // Gradient Overlay
              Positioned.fill(
                child: Container(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.bottomCenter,
                      end: Alignment.topCenter,
                      colors: [
                        Colors.black.withOpacity(0.85),
                        Colors.black.withOpacity(0.2),
                        Colors.transparent,
                      ],
                    ),
                  ),
                ),
              ),
              // Text Content
              Padding(
                padding: const EdgeInsets.all(10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    // Rating (none for places without one, e.g. free map data)
                    PlaceRating(
                      place: place,
                      iconSize: 12,
                      textStyle: const TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(height: 4),
                    // Title
                    Text(
                      place.name,
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.bold,
                        color: Colors.white,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 6),
                    // Distance & Direction Badge
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: Colors.white.withOpacity(0.15),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            distText,
                            style: const TextStyle(
                              fontSize: 9,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                          ),
                        ),
                        if (dirText.isNotEmpty) ...[
                          const SizedBox(width: 4),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                            decoration: BoxDecoration(
                              color: _getCategoryBorderColor(categoryName).withOpacity(0.35),
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(
                                color: _getCategoryBorderColor(categoryName).withOpacity(0.6),
                                width: 0.5,
                              ),
                            ),
                            child: Text(
                              dirText,
                              style: const TextStyle(
                                fontSize: 9,
                                fontWeight: FontWeight.w900,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Helper to construct the dynamic aerodynamic wedge path matching the prototype.
/// Top edge is straight horizontal.
/// Right edge slants back/downward.
/// Bottom edge slants upward towards the right (creating a wedge).
/// Left edge is vertical with smooth rounded corners.
Path _buildSlantedWedgePath(Size size) {
  final path = Path();
  const double r = 16.0;
  const double bottomRise = 18.0;
  const double rightSlant = 24.0;

  final double w = size.width;
  final double h = size.height;

  // Edge 1->2 (right edge slant)
  final double len12 = sqrt(rightSlant * rightSlant + (h - bottomRise) * (h - bottomRise));
  final double dx12 = -rightSlant / len12;
  final double dy12 = (h - bottomRise) / len12;

  // Edge 2->3 (bottom edge upward slope)
  final double dx23Raw = -(w - rightSlant);
  const double dy23Raw = bottomRise;
  final double len23 = sqrt(dx23Raw * dx23Raw + dy23Raw * dy23Raw);
  final double dx23 = dx23Raw / len23;
  final double dy23 = dy23Raw / len23;

  // Start at top-left
  path.moveTo(r, 0);

  // Top edge (straight horizontal)
  path.lineTo(w - r, 0);

  // Top-right corner
  path.quadraticBezierTo(w, 0, w + dx12 * r, dy12 * r);

  // Right edge (slanted inward and down)
  path.lineTo(w - rightSlant - dx12 * r, h - bottomRise - dy12 * r);

  // Bottom-right corner
  path.quadraticBezierTo(
    w - rightSlant,
    h - bottomRise,
    w - rightSlant + dx23 * r,
    h - bottomRise + dy23 * r,
  );

  // Bottom edge (slanted upwards towards the right)
  path.lineTo(-dx23 * r, h - dy23 * r);

  // Bottom-left corner
  path.quadraticBezierTo(0, h, 0, h - r);

  // Left edge (vertical)
  path.lineTo(0, r);

  // Top-left corner
  path.quadraticBezierTo(0, 0, r, 0);

  path.close();
  return path;
}

/// Custom clip path that creates the dynamic slanted wedge shape.
class _SlantedRibbonClipper extends CustomClipper<Path> {
  @override
  Path getClip(Size size) => _buildSlantedWedgePath(size);

  @override
  bool shouldReclip(covariant CustomClipper<Path> oldClipper) => false;
}

/// Paints the luminous neon emerald edge highlight around the slanted wedge.
class _SlantedWedgeBorderPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final path = _buildSlantedWedgePath(size);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.3
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          Color(0x3534D399), // subtle mint at top-left
          Color(0x9934D399), // bright neon mint across top & right edge
          Color(0x1034D399), // faint at bottom
        ],
        stops: [0.0, 0.45, 1.0],
      ).createShader(Offset.zero & size);

    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// L-shaped viewfinder bracket used to frame the AR spotlight card,
/// evoking a camera/AR scanning overlay.
class _ArCorner extends StatelessWidget {
  final bool top;
  final bool left;
  const _ArCorner({required this.top, required this.left});

  @override
  Widget build(BuildContext context) {
    final side = BorderSide(color: Colors.white.withOpacity(0.5), width: 2);
    return SizedBox(
      width: 16,
      height: 16,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(
            top: top ? side : BorderSide.none,
            bottom: top ? BorderSide.none : side,
            left: left ? side : BorderSide.none,
            right: left ? BorderSide.none : side,
          ),
        ),
      ),
    );
  }
}

/// Smaller viewfinder corner brackets for the mini AR preview inside the
/// homepage AR spotlight card.
class _MiniCorner extends StatelessWidget {
  final bool top;
  final bool left;
  const _MiniCorner({required this.top, required this.left});

  @override
  Widget build(BuildContext context) {
    final side = BorderSide(
      color: const Color(0xFF00E5FF).withOpacity(0.6),
      width: 1.5,
    );
    return SizedBox(
      width: 10,
      height: 10,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(
            top: top ? side : BorderSide.none,
            bottom: top ? BorderSide.none : side,
            left: left ? side : BorderSide.none,
            right: left ? BorderSide.none : side,
          ),
        ),
      ),
    );
  }
}

class _SpotlightWorldMapPainter extends CustomPainter {
  final double rotation;
  final double tilt; // tilt angle in radians
  final List<_SpotlightPoint3D> points;
  final List<_SpotlightPoint3D> placePoints;

  _SpotlightWorldMapPainter({
    required this.rotation,
    required this.tilt,
    required this.points,
    required this.placePoints,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2;

    // Draw outer glow and sphere boundary
    final spherePaint = Paint()
      ..shader = RadialGradient(
        colors: [
          const Color(0xFF00E5FF).withOpacity(0.01),
          const Color(0xFF00E5FF).withOpacity(0.08),
        ],
      ).createShader(Rect.fromCircle(center: center, radius: radius))
      ..style = PaintingStyle.fill;
    canvas.drawCircle(center, radius, spherePaint);

    final borderPaint = Paint()
      ..color = const Color(0xFF00E5FF).withOpacity(0.15)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8;
    canvas.drawCircle(center, radius, borderPaint);

    // Draw grid lines (parallels and meridians)
    final linePaint = Paint()
      ..color = const Color(0xFF00E5FF).withOpacity(0.04)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.5;

    // Draw parallels (latitude lines) every 30 degrees
    for (double latDeg = -60; latDeg <= 60; latDeg += 30) {
      final latRad = latDeg * pi / 180;
      final rLat = radius * cos(latRad);
      final yLat = radius * sin(latRad);

      final cy = center.dy + yLat * cos(tilt);
      final rect = Rect.fromCenter(
        center: Offset(center.dx, cy),
        width: rLat * 2,
        height: (rLat * 2 * sin(tilt)).abs(),
      );
      canvas.drawOval(rect, linePaint);
    }

    // Draw meridians (longitude lines) every 45 degrees
    for (double lngDeg = 0; lngDeg < 180; lngDeg += 45) {
      final lngRad = (lngDeg * pi / 180) + rotation;

      canvas.save();
      canvas.translate(center.dx, center.dy);
      canvas.rotate(tilt);
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset.zero,
          width: (radius * 2 * sin(lngRad)).abs(),
          height: radius * 2,
        ),
        linePaint,
      );
      canvas.restore();
    }

    // Draw world map points (dots)
    final pointPaint = Paint()..style = PaintingStyle.fill;

    for (final pt in points) {
      // Rotate around Y-axis (spin)
      final rotLng = pt.lng + rotation;

      // 3D coordinates before tilt
      final x3d = radius * cos(pt.lat) * sin(rotLng);
      final y3d = radius * sin(pt.lat);
      final z3d = radius * cos(pt.lat) * cos(rotLng);

      // Apply tilt around X-axis (pitch)
      final xTilted = x3d;
      final yTilted = y3d * cos(tilt) - z3d * sin(tilt);
      final zTilted = y3d * sin(tilt) + z3d * cos(tilt);

      // Depth transparency (front = solid/bright, back = dimmed)
      final isFront = zTilted >= 0;
      final opacity = isFront
          ? (0.15 + 0.5 * (zTilted / radius)).clamp(0.1, 0.7)
          : (0.02 + 0.05 * (1.0 + zTilted / radius)).clamp(0.01, 0.08);

      pointPaint.color = const Color(0xFF00E5FF).withOpacity(opacity);
      final size = isFront ? (1.0 + 1.2 * (zTilted / radius)) : 0.6;

      canvas.drawCircle(
        Offset(center.dx + xTilted, center.dy + yTilted),
        size,
        pointPaint,
      );
    }

    // Draw highlighted place points (yellow dots with pulsing ring)
    final placePaint = Paint()..style = PaintingStyle.fill;
    final ringPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;

    for (final pt in placePoints) {
      // Rotate around Y-axis (spin)
      final rotLng = pt.lng + rotation;

      // 3D coordinates before tilt
      final x3d = radius * cos(pt.lat) * sin(rotLng);
      final y3d = radius * sin(pt.lat);
      final z3d = radius * cos(pt.lat) * cos(rotLng);

      // Apply tilt around X-axis (pitch)
      final xTilted = x3d;
      final yTilted = y3d * cos(tilt) - z3d * sin(tilt);
      final zTilted = y3d * sin(tilt) + z3d * cos(tilt);

      // We only draw them if they are on the front side (facing viewer) for clean occlusion
      if (zTilted >= 0) {
        final opacity = (0.5 + 0.4 * (zTilted / radius)).clamp(0.2, 0.9);

        // Draw outer ring
        ringPaint.color = const Color(0xFFFFD54F).withOpacity(opacity * 0.4);
        canvas.drawCircle(
          Offset(center.dx + xTilted, center.dy + yTilted),
          6.0 * (zTilted / radius),
          ringPaint,
        );

        // Draw inner solid dot
        placePaint.color = const Color(0xFFFFD54F).withOpacity(opacity);
        canvas.drawCircle(
          Offset(center.dx + xTilted, center.dy + yTilted),
          3.0 * (zTilted / radius),
          placePaint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _SpotlightWorldMapPainter old) {
    return old.rotation != rotation ||
        old.tilt != tilt ||
        old.placePoints != placePoints;
  }
}

class _SpotlightPoint3D {
  final double lat; // in radians
  final double lng; // in radians

  _SpotlightPoint3D(double latDeg, double lngDeg)
    : lat = latDeg * pi / 180,
      lng = lngDeg * pi / 180;
}

class AiExperience {
  final String name;
  final String type; // 'event' or 'gem'
  final String why;
  final String distance;
  final String travelTime;
  final String when;
  final String cost;
  final String bestFor;
  final String confidence;

  AiExperience({
    required this.name,
    required this.type,
    required this.why,
    required this.distance,
    required this.travelTime,
    required this.when,
    required this.cost,
    required this.bestFor,
    required this.confidence,
  });
}

class WaveSkeletonRow extends StatefulWidget {
  final Color themeColor;
  final double height;

  const WaveSkeletonRow({
    Key? key,
    required this.themeColor,
    this.height = 31.0,
  }) : super(key: key);

  @override
  State<WaveSkeletonRow> createState() => _WaveSkeletonRowState();
}

class _WaveSkeletonRowState extends State<WaveSkeletonRow>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        final v = _controller.value;
        return Container(
          height: widget.height,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: widget.themeColor.withOpacity(0.12),
              width: 0.8,
            ),
            gradient: LinearGradient(
              begin: Alignment(-1.0 + (v * 3.0), -0.2),
              end: Alignment(-0.2 + (v * 3.0), 0.2),
              colors: [
                Colors.white.withOpacity(0.45),
                widget.themeColor.withOpacity(0.20),
                Colors.white.withOpacity(0.45),
              ],
              stops: const [0.0, 0.5, 1.0],
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            child: Row(
              children: [
                Container(
                  width: 110,
                  height: 11,
                  decoration: BoxDecoration(
                    color: widget.themeColor.withOpacity(0.22),
                    borderRadius: BorderRadius.circular(5),
                  ),
                ),
                const Spacer(),
                Container(
                  width: 35,
                  height: 10,
                  decoration: BoxDecoration(
                    color: widget.themeColor.withOpacity(0.18),
                    borderRadius: BorderRadius.circular(5),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
