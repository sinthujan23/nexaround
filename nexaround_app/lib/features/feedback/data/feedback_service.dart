import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:nexaround_app/core/constants/api_constants.dart';
import 'package:nexaround_app/core/network/api_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// One "What should we build next?" choice of a survey round.
class SurveyOption {
  const SurveyOption({required this.key, required this.label, required this.icon});
  final String key;
  final String label;
  final String icon;

  factory SurveyOption.fromJson(Map<String, dynamic> j) => SurveyOption(
        key: (j['key'] ?? '').toString(),
        label: (j['label'] ?? '').toString(),
        icon: (j['icon'] ?? 'lightbulb').toString(),
      );
}

/// One of the team's own questions for a round (up to 3), asked after
/// "Would you pay?". [type] is one | many | rating | yesno | text.
class SurveyExtraQuestion {
  const SurveyExtraQuestion({
    required this.key,
    required this.text,
    required this.type,
    required this.required,
    this.options = const [],
    this.low = 'Poor',
    this.high = 'Great',
  });

  static const types = {'one', 'many', 'rating', 'yesno', 'text'};

  final String key;
  final String text;
  final String type;
  final bool required;

  /// The choices of a one / many question: (key, label).
  final List<(String, String)> options;

  /// What 1 and 5 stars mean (rating).
  final String low;
  final String high;

  factory SurveyExtraQuestion.fromJson(Map<String, dynamic> j) => SurveyExtraQuestion(
        key: (j['key'] ?? '').toString(),
        text: (j['text'] ?? '').toString(),
        type: (j['type'] ?? '').toString(),
        required: j['required'] == true,
        options: [
          for (final o in (j['options'] as List? ?? const []))
            ((o as Map)['key'].toString(), (o['label'] ?? '').toString()),
        ],
        low: (j['low'] ?? 'Poor').toString(),
        high: (j['high'] ?? 'Great').toString(),
      );
}

class SurveyRound {
  const SurveyRound({required this.id, required this.name, required this.options, this.extraQuestions = const []});
  final String id;
  final String name;
  final List<SurveyOption> options;
  final List<SurveyExtraQuestion> extraQuestions;

  /// The 5 standard questions plus this round's extra ones.
  int get questionCount => 5 + extraQuestions.length;

  /// "1 min · 5 questions", or "2 min · 7 questions" with extra questions.
  String get lengthLabel => '${extraQuestions.isEmpty ? 1 : 2} min · $questionCount questions';

  factory SurveyRound.fromJson(Map<String, dynamic> j) => SurveyRound(
        id: (j['id'] ?? '').toString(),
        name: (j['name'] ?? '').toString(),
        options: [
          for (final o in (j['build_next_options'] as List? ?? const []))
            SurveyOption.fromJson((o as Map).cast<String, dynamic>()),
        ],
        // A type this app doesn't know (a later version's) is left out.
        extraQuestions: [
          for (final q in (j['extra_questions'] as List? ?? const []))
            SurveyExtraQuestion.fromJson((q as Map).cast<String, dynamic>()),
        ].where((q) => SurveyExtraQuestion.types.contains(q.type) && q.key.isNotEmpty).toList(),
      );
}

/// What Home shows: the open survey round (or none), whether this explorer
/// answered it, and whether it may pop up by itself now.
class SurveyState {
  const SurveyState({this.round, this.answered = false, this.autoShow = false});
  final SurveyRound? round;
  final bool answered;
  final bool autoShow;

  bool get showTicket => round != null && !answered;

  factory SurveyState.fromJson(Map<String, dynamic> j) => SurveyState(
        round: j['round'] is Map ? SurveyRound.fromJson((j['round'] as Map).cast<String, dynamic>()) : null,
        answered: j['answered'] == true,
        autoShow: j['auto_show'] == true,
      );
}

class SurveyAnswer {
  int? nps;
  final Set<String> features = <String>{};
  final List<String> buildNext = <String>[];
  String buildNextOther = '';
  String? wouldPay;
  String? priceRange;
  final Set<String> whyNot = <String>{};
  String comment = '';

  /// Answers to the round's extra questions by key: an option key (one),
  /// option keys (many), 1–5 (rating), "yes"/"no" (yesno) or text.
  final Map<String, Object> extra = <String, Object>{};
}

class MyFeedbackItem {
  const MyFeedbackItem({
    required this.id,
    required this.type,
    required this.text,
    required this.status,
    required this.createdAt,
    required this.replies,
    this.screenshots = 0,
  });
  final String id;
  final String type;
  final String text;
  final String status;
  final DateTime? createdAt;
  final List<({String text, DateTime? at})> replies;

  /// How many screenshots went with it (the pictures stay private to the team).
  final int screenshots;

  factory MyFeedbackItem.fromJson(Map<String, dynamic> j) => MyFeedbackItem(
        id: (j['id'] ?? '').toString(),
        type: (j['type'] ?? 'other').toString(),
        text: (j['text'] ?? '').toString(),
        status: (j['status'] ?? '').toString(),
        createdAt: DateTime.tryParse((j['created_at'] ?? '').toString()),
        screenshots: j['screenshots'] is int ? j['screenshots'] as int : 0,
        replies: [
          for (final r in (j['replies'] as List? ?? const []))
            (text: ((r as Map)['text'] ?? '').toString(), at: DateTime.tryParse((r['at'] ?? '').toString())),
        ],
      );
}

/// Feedback and the quarterly survey, from `/feedback` and `/survey`.
class FeedbackService {
  final Dio _dio = ApiClient.instance;

  static const String _base = ApiConstants.apiVersion;
  static const String pushType = 'feedback_reply';

  /// The "new survey" notification sent to everyone when a survey opens.
  static const String surveyPushType = 'survey_open';

  /// Bumped after the survey is answered or snoozed, so the Home "Tell us"
  /// button reloads (its "1" and survey item go away).
  static final ValueNotifier<int> surveyRevision = ValueNotifier<int>(0);

  static String get _osVersion {
    try {
      final v = '${Platform.operatingSystem} ${Platform.operatingSystemVersion}';
      return v.length > 80 ? v.substring(0, 80) : v;
    } catch (_) {
      return '';
    }
  }

  /// Uploads one screenshot; returns the name to send with the message.
  Future<String> uploadScreenshot(String filePath) async {
    final form = FormData();
    form.files.add(MapEntry(
      'file',
      await MultipartFile.fromFile(filePath, filename: filePath.split('/').last),
    ));
    final r = await _dio.post('$_base/feedback/screenshots', data: form);
    return ((r.data as Map)['name'] ?? '').toString();
  }

  Future<void> send({
    required String type,
    required String text,
    List<String> screenshots = const [],
    bool canReply = true,
    String? sourceScreen,
    String? feature,
    String? refId,
    String? refLabel,
  }) async {
    await _dio.post('$_base/feedback', data: {
      'type': type,
      'text': text,
      'screenshots': screenshots,
      'can_reply': canReply,
      if (sourceScreen != null) 'source_screen': sourceScreen,
      if (feature != null) 'feature': feature,
      if (refId != null) 'ref_id': refId,
      if (refLabel != null) 'ref_label': refLabel,
      'os_version': _osVersion,
    });
  }

  /// The explorer's messages and the team's replies, newest first. Also kept
  /// on the phone ([cachedMine]) so the chat shows them at once next time.
  Future<List<MyFeedbackItem>> mine() async {
    final r = await _dio.get('$_base/feedback/mine');
    final raw = (r.data as Map)['items'] as List? ?? const [];
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(mineCacheKey, jsonEncode(raw));
    } catch (_) {}
    return [for (final i in raw) MyFeedbackItem.fromJson((i as Map).cast<String, dynamic>())];
  }

  /// Cleared on logout (CacheService.clearUserData).
  static const String mineCacheKey = 'feedback_mine_cache_v1';

  /// The last list [mine] fetched on this phone, or null.
  static Future<List<MyFeedbackItem>?> cachedMine() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString(mineCacheKey);
      if (saved == null) return null;
      return [
        for (final i in jsonDecode(saved) as List) MyFeedbackItem.fromJson((i as Map).cast<String, dynamic>()),
      ];
    } catch (_) {
      return null;
    }
  }

  // ── Team replies: "1 new" on the Tell us menu until the chat is opened ──

  static const _repliesSeenKey = 'feedback_replies_seen_v1';

  /// Whether the team replied after the explorer last opened the chat
  /// (asks the server; [savedNewReplies] answers at once from the phone).
  Future<bool> hasNewReplies() async => _repliedSinceSeen(await mine());

  /// [hasNewReplies] from the messages saved on the phone, for a "1 new"
  /// that shows without waiting.
  static Future<bool> savedNewReplies() async => _repliedSinceSeen(await cachedMine() ?? const []);

  static Future<bool> _repliedSinceSeen(List<MyFeedbackItem> items) async {
    DateTime? newest;
    for (final item in items) {
      for (final r in item.replies) {
        if (r.at != null && (newest == null || r.at!.isAfter(newest))) newest = r.at;
      }
    }
    if (newest == null) return false;
    final prefs = await SharedPreferences.getInstance();
    final seen = DateTime.tryParse(prefs.getString(_repliesSeenKey) ?? '');
    return seen == null || newest.isAfter(seen);
  }

  static Future<void> markRepliesSeen() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_repliesSeenKey, DateTime.now().toUtc().toIso8601String());
  }

  // ── One-tap "How was it?" ───────────────────────────────────────────────

  static String _ratedKey(String feature, String refId) => 'feedback_rated_v1:$feature:$refId';

  /// Whether this device already asked about [refId] (each plan, trip or
  /// challenge is asked once).
  static Future<bool> alreadyAsked(String feature, String refId) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_ratedKey(feature, refId)) ?? false;
  }

  static Future<void> markAsked(String feature, String refId) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_ratedKey(feature, refId), true);
  }

  Future<void> rate({
    required String feature,
    required String refId,
    String? refLabel,
    required bool good,
    List<String> reasons = const [],
  }) async {
    await _dio.post('$_base/feedback/quick', data: {
      'feature': feature,
      'ref_id': refId,
      if (refLabel != null) 'ref_label': refLabel,
      'rating': good ? 'good' : 'bad',
      'reasons': reasons,
    });
  }

  // ── Quarterly survey ────────────────────────────────────────────────────

  /// The open survey for this explorer. Also kept on the phone
  /// ([savedSurvey]) so Home's Tell us button knows it at once next time.
  Future<SurveyState> currentSurvey() async {
    final r = await _dio.get('$_base/survey/current');
    final data = (r.data as Map).cast<String, dynamic>();
    await _saveSurvey(data);
    return SurveyState.fromJson(data);
  }

  /// Cleared on logout (CacheService.clearUserData).
  static const String surveyCacheKey = 'survey_current_cache_v1';

  static Future<void> _saveSurvey(Map<String, dynamic> data) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(surveyCacheKey, jsonEncode(data));
    } catch (_) {}
  }

  /// The last survey state saved on the phone, or null. It never pops the
  /// survey up by itself (autoShow is false): only a fresh answer from the
  /// server may, since the rules ("Later", 3 times) live there.
  static Future<SurveyState?> savedSurvey() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString(surveyCacheKey);
      if (saved == null) return null;
      final data = (jsonDecode(saved) as Map).cast<String, dynamic>();
      return SurveyState.fromJson({...data, 'auto_show': false});
    } catch (_) {
      return null;
    }
  }

  /// Keeps the saved state in step after answering or "Later", so a reopened
  /// app doesn't show a "1" for a survey that is done.
  static Future<void> _updateSavedSurvey(Map<String, dynamic> change) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString(surveyCacheKey);
      if (saved == null) return;
      await _saveSurvey({...(jsonDecode(saved) as Map).cast<String, dynamic>(), ...change});
    } catch (_) {}
  }

  Future<void> surveyShown(String roundId) async {
    await _dio.post('$_base/survey/$roundId/shown');
  }

  Future<void> surveyLater(String roundId) async {
    await _dio.post('$_base/survey/$roundId/later');
    await _updateSavedSurvey({'auto_show': false});
    surveyRevision.value++;
  }

  Future<void> answerSurvey(String roundId, SurveyAnswer a) async {
    final pays = a.wouldPay == 'yes' || a.wouldPay == 'maybe';
    // Only "Maybe" asks the price.
    final priced = a.wouldPay == 'maybe';
    await _dio.post('$_base/survey/$roundId/answer', data: {
      'nps': a.nps,
      'features': a.features.toList(),
      'build_next': a.buildNext,
      if (a.buildNextOther.trim().isNotEmpty) 'build_next_other': a.buildNextOther.trim(),
      'would_pay': a.wouldPay,
      if (priced) 'price_range': a.priceRange,
      'why_not': pays ? <String>[] : a.whyNot.toList(),
      if (a.comment.trim().isNotEmpty) 'comment': a.comment.trim(),
      // Always sent, even empty: it tells the server this app shows extra
      // questions, so the required ones are checked.
      'extra_answers': a.extra,
    });
    await _updateSavedSurvey({'answered': true, 'auto_show': false});
    surveyRevision.value++;
  }

  /// The server's message for a failed call, or a plain fallback.
  static String errorText(Object e, String fallback) {
    if (e is DioException) {
      final data = e.response?.data;
      if (data is Map && data['detail'] is String) return data['detail'] as String;
      if (e.type == DioExceptionType.connectionError || e.type == DioExceptionType.connectionTimeout) {
        return 'No connection. Please try again.';
      }
    }
    return fallback;
  }
}
