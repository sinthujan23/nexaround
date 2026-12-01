class ApiConstants {
  static const String baseUrl = 'https://api.nexaround.com';
  static const String apiVersion = '/api/v1';
  static String googleMapsApiKey = '';
  static String geminiApiKey = '';
  static String serpApiKey = '';
  // RevenueCat public SDK keys (appl_… / goog_…), from /config/keys.
  static String revenueCatAppleKey = '';
  static String revenueCatGoogleKey = '';
  // Builds older than this are asked to update (from /config/keys).
  static String minAppVersion = '';
  
  // Custom Google Sign-In credentials (from Google Cloud Project with Google Drive API enabled)
  static const String googleClientId = '';       // For iOS OAuth Client ID
  static const String googleServerClientId = '375268962043-dsvvrgcdc9l38dnfkkveb2f51qcf6o43.apps.googleusercontent.com'; // Web Client ID from google-services.json
  
  // Secure proxy endpoints
  static const String geminiProxy = '$apiVersion/proxy/gemini/generate';
  static const String mapboxProxy = '$apiVersion/proxy/mapbox/directions';
  static const String googleMapsProxy = '$apiVersion/proxy/google-maps';
  
  // Auth endpoints
  static const String register = '$apiVersion/auth/register';
  static const String verifyOtp = '$apiVersion/auth/verify-otp';
  static const String resendOtp = '$apiVersion/auth/resend-otp';
  static const String login = '$apiVersion/auth/login';
  static const String forgotPassword = '$apiVersion/auth/forgot-password';
  static const String verifyResetOtp = '$apiVersion/auth/verify-reset-otp';
  static const String resetPassword = '$apiVersion/auth/reset-password';
  static const String googleLogin = '$apiVersion/auth/google';
  static const String appleLogin = '$apiVersion/auth/apple';
  static const String refreshToken = '$apiVersion/auth/refresh';
  static const String me = '$apiVersion/auth/me';
  static const String updatePreferences = '$apiVersion/auth/me/preferences';
  static const String fcmToken = '$apiVersion/auth/me/fcm-token';
  
  // Attraction endpoints
  static const String attractionsNearby = '$apiVersion/attractions/nearby';
  static const String attractionsSearch = '$apiVersion/attractions/search';
  static const String categories = '$apiVersion/categories';
  static String placeDetails(String placeId) => '$apiVersion/places/$placeId/details';
  
  // Navigation endpoints
  static const String directions = '$apiVersion/navigation/directions';
  
  // Itinerary endpoints
  static const String itineraries = '$apiVersion/itineraries';
  
  // Travel Stories endpoints
  static const String travelStories = '$apiVersion/travel-stories';
  
  // Discovery endpoints
  static const String discoveryHistory = '$apiVersion/discovery/history';

  // NearBuzz: events and food offers near the explorer
  static const String nearbuzz = '$apiVersion/nearbuzz';

  // Experiences (vendor marketplace)
  static const String experiencesNearby = '$apiVersion/experiences/nearby';
  static const String experiencesCountries = '$apiVersion/experiences/countries';
  static const String experiencePackages = '$apiVersion/experiences/packages';
  static const String experienceVendors = '$apiVersion/experiences/vendors';
  static const String experienceEnquiries = '$apiVersion/experiences/enquiries';
  static const String experienceProviderApplications =
      '$apiVersion/experiences/provider-applications';
  static const String experienceTerms = '$apiVersion/legal/experience_customer';
  static const String myExperienceRequests = '$apiVersion/experiences/enquiries/mine';
  static const String discoveryGenerate = '$apiVersion/discovery/generate';

  // Forum endpoints
  static const String forumHome = '$apiVersion/forums/home';
  static const String forumCategories = '$apiVersion/forums/categories';
  static const String forumTopics = '$apiVersion/forums/topics';
  static String forumTopicDetail(String id) => '$apiVersion/forums/topics/$id';
  static String forumTopicReplies(String id) => '$apiVersion/forums/topics/$id/replies';
  static String forumTopicLike(String id) => '$apiVersion/forums/topics/$id/like';
  static String forumPostLike(String id) => '$apiVersion/forums/posts/$id/like';
  static String forumTopicBookmark(String id) => '$apiVersion/forums/topics/$id/bookmark';
  static String forumBestAnswer(String topicId, String postId) => '$apiVersion/forums/topics/$topicId/best-answer/$postId';
  static String forumPostDelete(String id) => '$apiVersion/forums/posts/$id';
  static String forumTopicDelete(String id) => '$apiVersion/forums/topics/$id';
  
  // Mapbox Configuration
  static String mapboxAccessToken = '';
  
  // Mapbox Tile Style URLs (for flutter_map)
  static String mapboxStyleUrl(String styleId) =>
    'https://api.mapbox.com/styles/v1/mapbox/$styleId/tiles/256/{z}/{x}/{y}@2x?access_token=$mapboxAccessToken';
  
  static String get mapboxStreets => mapboxStyleUrl('streets-v12');
  static String get mapboxLight => mapboxStyleUrl('light-v11');
  static String get mapboxDark => mapboxStyleUrl('dark-v11');
  static String get mapboxSatellite => mapboxStyleUrl('satellite-streets-v12');
  static String get mapboxOutdoors => mapboxStyleUrl('outdoors-v12');
  static String get mapboxNavigation => mapboxStyleUrl('navigation-night-v1');
}
