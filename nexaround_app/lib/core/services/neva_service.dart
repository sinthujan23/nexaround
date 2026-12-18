import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:path_provider/path_provider.dart';
import 'package:nexaround_app/core/constants/api_constants.dart';
import 'package:nexaround_app/core/network/api_client.dart';
import 'package:nexaround_app/features/attractions/data/models/attraction_model.dart';
import 'package:nexaround_app/features/attractions/domain/entities/attraction.dart';
import 'package:nexaround_app/core/services/plan_service.dart';

/// One clip of Neva's reply that the backend signed for speaking: only these
/// can be turned into audio, by [NevaService.speak].
class NevaSpeechClip {
  final String text;
  final String lang;
  final String sig;

  const NevaSpeechClip({required this.text, required this.lang, required this.sig});

  Map<String, dynamic> toMap() => {'text': text, 'lang': lang, 'sig': sig};

  static NevaSpeechClip? fromMap(Map map) {
    final text = (map['text'] ?? '').toString();
    final sig = (map['sig'] ?? '').toString();
    if (text.isEmpty || sig.isEmpty) return null;
    return NevaSpeechClip(text: text, lang: (map['lang'] ?? '').toString(), sig: sig);
  }

  static List<NevaSpeechClip> listFrom(dynamic raw) {
    final clips = <NevaSpeechClip>[];
    if (raw is List) {
      for (final item in raw) {
        if (item is Map) {
          final clip = fromMap(item);
          if (clip != null) clips.add(clip);
        }
      }
    }
    return clips;
  }
}

/// A button under Neva's answer that opens a web page or an app's store
/// page: a ride app (one page per platform) or luggage storage.
class NevaLink {
  final String kind;
  final String label;
  final String url;
  final String iosUrl;
  final String androidUrl;
  final String iconUrl;

  const NevaLink({
    required this.kind,
    required this.label,
    this.url = '',
    this.iosUrl = '',
    this.androidUrl = '',
    this.iconUrl = '',
  });

  /// The page to open on this phone, or '' when there is none.
  String get target {
    final own = Platform.isIOS ? iosUrl : androidUrl;
    return own.isNotEmpty ? own : url;
  }

  factory NevaLink.fromMap(Map map) => NevaLink(
        kind: (map['kind'] ?? '').toString(),
        label: (map['label'] ?? '').toString(),
        url: (map['url'] ?? '').toString(),
        iosUrl: (map['ios_url'] ?? '').toString(),
        androidUrl: (map['android_url'] ?? '').toString(),
        iconUrl: (map['icon_url'] ?? '').toString(),
      );

  Map<String, String> toMap() => {
        'kind': kind,
        'label': label,
        'url': url,
        'ios_url': iosUrl,
        'android_url': androidUrl,
        'icon_url': iconUrl,
      };

  static List<NevaLink> listFrom(dynamic raw) => [
        for (final item in (raw is List ? raw : const []))
          if (item is Map) NevaLink.fromMap(item),
      ].where((l) => l.label.isNotEmpty && l.target.isNotEmpty).toList();
}

/// One Neva reply from the backend: her text, plus the real places she found
/// when the question was "where is…" (empty otherwise), nearest first.
class NevaReply {
  final String text;
  final List<AttractionEntity> places;
  final String query;

  /// Buttons under the answer (ride apps, luggage storage).
  final List<NevaLink> links;

  /// The reply as clips to speak, first one short so playback starts early.
  final List<NevaSpeechClip> speech;

  /// For a spoken question: what the user said ("" if it could not be written).
  final String transcript;

  /// For a spoken question: today's voice allowance is used up, so the reply
  /// is text only.
  final bool voicePaused;

  const NevaReply({
    required this.text,
    this.places = const [],
    this.query = '',
    this.links = const [],
    this.speech = const [],
    this.transcript = '',
    this.voicePaused = false,
  });
}

/// Why a spoken question got no reply.
enum NevaVoiceFailure { noSpeech, voiceOff, unavailable, planLimit }

class NevaVoiceOutcome {
  final NevaReply? reply;
  final NevaVoiceFailure? failure;

  const NevaVoiceOutcome.reply(NevaReply this.reply) : failure = null;
  const NevaVoiceOutcome.failed(NevaVoiceFailure this.failure) : reply = null;
}

/// A ready-made question the traveller taps instead of typing.
class NevaQuestion {
  final int id;
  final String text;

  const NevaQuestion({required this.id, required this.text});
}

/// One group of questions, e.g. "Food": a button above the typing box.
class NevaQuestionCategory {
  final int id;

  /// The full name, e.g. "Food, restaurants and dining".
  final String name;

  /// The button's text, e.g. "Food".
  final String shortName;

  /// Which icon the button shows; unknown keys get a general one.
  final String icon;
  final List<NevaQuestion> questions;

  const NevaQuestionCategory({
    required this.id,
    required this.name,
    required this.shortName,
    required this.icon,
    required this.questions,
  });
}

/// The questions that are switched on in the admin panel.
class NevaQuestions {
  final List<NevaQuestionCategory> categories;

  /// The most tapped ones; empty until enough questions were ever tapped.
  final List<NevaQuestion> popular;

  const NevaQuestions({this.categories = const [], this.popular = const []});

  bool get isEmpty => categories.isEmpty;

  factory NevaQuestions.fromJson(Map json) {
    final categories = <NevaQuestionCategory>[];
    final byId = <int, NevaQuestion>{};
    for (final raw in (json['categories'] as List?) ?? const []) {
      if (raw is! Map || raw['id'] is! int) continue;
      final questions = <NevaQuestion>[];
      for (final q in (raw['questions'] as List?) ?? const []) {
        if (q is! Map || q['id'] is! int) continue;
        final text = (q['text'] ?? '').toString().trim();
        if (text.isEmpty) continue;
        final question = NevaQuestion(id: q['id'] as int, text: text);
        questions.add(question);
        byId[question.id] = question;
      }
      final name = (raw['name'] ?? '').toString().trim();
      if (name.isEmpty || questions.isEmpty) continue;
      final short = (raw['short_name'] ?? '').toString().trim();
      categories.add(NevaQuestionCategory(
        id: raw['id'] as int,
        name: name,
        // Without a short name: "Food, restaurants and dining" -> "Food".
        shortName: short.isNotEmpty ? short : name.split(RegExp(r',| and ')).first.trim(),
        icon: (raw['icon'] ?? '').toString(),
        questions: questions,
      ));
    }
    final popular = <NevaQuestion>[];
    for (final p in (json['popular'] as List?) ?? const []) {
      final question = p is Map ? byId[p['id']] : null;
      if (question != null) popular.add(question);
    }
    return NevaQuestions(categories: categories, popular: popular);
  }

  /// The category [question] belongs to.
  NevaQuestionCategory? categoryOf(NevaQuestion question) {
    for (final c in categories) {
      if (c.questions.any((q) => q.id == question.id)) return c;
    }
    return null;
  }
}

/// Neva through `POST /api/v1/neva/chat`, which can search Google Maps near
/// the user and answer from what it finds (client request, 2026-10-01: "respond
/// with map integrated when asking help for location").
///
/// Returns null on any failure so the chat can fall back to the plain Gemini
/// proxy it used before — an older backend, a timeout or a 503 must never
/// leave the user without an answer.
///
/// Voice (2026-10-27): [voice] sends a recorded question to `/neva/voice`,
/// which hears it and answers briefly; [speak] fetches one clip of a reply as
/// audio from `/neva/speak` and keeps it on the device, so a replay is free.
class NevaService {
  static final _options = Options(
    receiveTimeout: const Duration(seconds: 60),
    sendTimeout: const Duration(seconds: 30),
  );

  static const _questionsFresh = Duration(minutes: 10);
  static NevaQuestions? _questions;
  static DateTime? _questionsAt;

  /// The ready-made questions as last seen on this device, so they show at
  /// once and without internet.
  static NevaQuestions get savedQuestions {
    if (_questions == null) {
      try {
        final raw = Hive.box('neva_chat_box').get('questions');
        if (raw is String) _questions = NevaQuestions.fromJson(jsonDecode(raw) as Map);
      } catch (e) {
        debugPrint('Saved Neva questions not read: $e');
      }
    }
    return _questions ?? const NevaQuestions();
  }

  /// The ready-made questions, asked from the backend at most every ten
  /// minutes; [savedQuestions] when it cannot be reached.
  static Future<NevaQuestions> questions() async {
    final at = _questionsAt;
    if (at != null && DateTime.now().difference(at) < _questionsFresh) return savedQuestions;
    try {
      final response = await ApiClient.instance.get('${ApiConstants.apiVersion}/neva/questions');
      final data = response.data;
      if (response.statusCode != 200 || data is! Map) return savedQuestions;
      _questions = NevaQuestions.fromJson(data);
      _questionsAt = DateTime.now();
      await Hive.box('neva_chat_box').put('questions', jsonEncode(data));
    } catch (e) {
      debugPrint('Neva questions not loaded: $e');
    }
    return savedQuestions;
  }

  /// The new answer buttons this app can open. The backend leaves out any
  /// other new button: apps up to 1.0.26 opened unknown ones as the map.
  static const features = [
    'experiences',
    'nearbuzz',
    'city_guides',
    'list_experience',
    'links',
  ];

  /// [questionId] is the ready-made question that was tapped, if any: the
  /// backend adds the rules for that kind of question.
  static Future<NevaReply?> chat({
    required String message,
    int? questionId,
    double? latitude,
    double? longitude,
    String? area,
    List<Map<String, String>>? history,
  }) async {
    try {
      final response = await ApiClient.instance.post(
        '${ApiConstants.apiVersion}/neva/chat',
        data: {
          'message': message,
          if (questionId != null) 'question_id': questionId,
          if (latitude != null && longitude != null) 'latitude': latitude,
          if (latitude != null && longitude != null) 'longitude': longitude,
          if (area != null && area.isNotEmpty && area != 'Nearby') 'area': area,
          if (history != null && history.isNotEmpty) 'history': history,
          'features': features,
        },
        options: _options,
      );
      if (response.statusCode != 200) return null;
      return _parse(response.data);
    } catch (e) {
      // The plan's daily Neva limit is an answer, not an outage: falling back
      // to the plain proxy would only be refused again.
      if (PlanService.isPlanLimit(e)) rethrow;
      debugPrint('Neva chat endpoint failed, falling back: $e');
      return null;
    }
  }

  /// Sends the recording at [audioPath] (16 kHz mono AAC) and returns Neva's
  /// short spoken-style reply with what the user said. When the backend sent
  /// the reply's audio along, it is stored where [speak] finds it.
  static Future<NevaVoiceOutcome> voice({
    required String audioPath,
    double? latitude,
    double? longitude,
    String? area,
    List<Map<String, String>>? history,
  }) async {
    try {
      final form = FormData.fromMap({
        'audio': await MultipartFile.fromFile(audioPath, filename: audioPath.split('/').last),
        if (latitude != null && longitude != null) 'latitude': latitude.toString(),
        if (latitude != null && longitude != null) 'longitude': longitude.toString(),
        if (area != null && area.isNotEmpty && area != 'Nearby') 'area': area,
        if (history != null && history.isNotEmpty) 'history': jsonEncode(history),
        'features': features.join(','),
      });
      final response = await ApiClient.instance.post(
        '${ApiConstants.apiVersion}/neva/voice',
        data: form,
        options: _options,
      );
      final data = response.data;
      final reply = response.statusCode == 200 ? _parse(data) : null;
      if (reply == null) return const NevaVoiceOutcome.failed(NevaVoiceFailure.unavailable);
      final audio = data is Map ? (data['audio'] ?? '').toString() : '';
      if (audio.isNotEmpty && reply.speech.isNotEmpty) {
        try {
          final mime = (data as Map)['audio_mime']?.toString() ?? '';
          await _storeClip(reply.speech.first, base64Decode(audio), mime);
        } catch (e) {
          debugPrint('Neva reply audio not kept: $e');
        }
      }
      return NevaVoiceOutcome.reply(reply);
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      final data = e.response?.data;
      final detail = data is Map ? data['detail']?.toString() : null;
      if (status == 422 && detail == 'no_speech') {
        return const NevaVoiceOutcome.failed(NevaVoiceFailure.noSpeech);
      }
      if (status == 503 && detail == 'voice_off') {
        return const NevaVoiceOutcome.failed(NevaVoiceFailure.voiceOff);
      }
      // Today's Neva messages are used up (the plans sheet is already open).
      if (PlanService.isPlanLimit(e)) {
        return const NevaVoiceOutcome.failed(NevaVoiceFailure.planLimit);
      }
      debugPrint('Neva voice failed: $e');
      return const NevaVoiceOutcome.failed(NevaVoiceFailure.unavailable);
    } catch (e) {
      debugPrint('Neva voice failed: $e');
      return const NevaVoiceOutcome.failed(NevaVoiceFailure.unavailable);
    }
  }

  /// A playable file for [clip]. `path` is null when no audio could be made;
  /// `paused` is true when today's voice allowance is used up or voice is off.
  static Future<({String? path, bool paused})> speak(NevaSpeechClip clip) async {
    try {
      final dir = await _clipDir();
      for (final ext in const ['mp3', 'wav']) {
        final file = File('${dir.path}/${clip.sig}.$ext');
        if (await file.exists() && await file.length() > 0) {
          return (path: file.path, paused: false);
        }
      }
      // A stream, not bytes: the logging interceptor would print every byte.
      final response = await ApiClient.instance.post<ResponseBody>(
        '${ApiConstants.apiVersion}/neva/speak',
        data: clip.toMap(),
        options: Options(
          responseType: ResponseType.stream,
          receiveTimeout: const Duration(seconds: 45),
        ),
      );
      final body = response.data;
      if (body == null) return (path: null, paused: false);
      final bytes = <int>[];
      await for (final chunk in body.stream) {
        bytes.addAll(chunk);
      }
      if (bytes.isEmpty) return (path: null, paused: false);
      final type = response.headers.value(Headers.contentTypeHeader) ?? '';
      return (path: await _storeClip(clip, bytes, type), paused: false);
    } on DioException catch (e) {
      if (e.response?.statusCode == 429) return (path: null, paused: true);
      debugPrint('Neva speech failed: $e');
      return (path: null, paused: false);
    } catch (e) {
      debugPrint('Neva speech failed: $e');
      return (path: null, paused: false);
    }
  }

  static Future<Directory> _clipDir() async =>
      Directory('${(await getTemporaryDirectory()).path}/neva_voice');

  /// Keeps [bytes] as the audio of [clip], so [speak] plays it without a request.
  static Future<String> _storeClip(NevaSpeechClip clip, List<int> bytes, String mime) async {
    final dir = await _clipDir();
    await dir.create(recursive: true);
    final file = File('${dir.path}/${clip.sig}.${mime.contains('wav') ? 'wav' : 'mp3'}');
    await file.writeAsBytes(bytes, flush: true);
    return file.path;
  }

  static NevaReply? _parse(dynamic data) {
    if (data is! Map) return null;
    final text = (data['text'] ?? '').toString().trim();
    if (text.isEmpty) return null;
    final places = <AttractionEntity>[];
    for (final raw in (data['places'] as List?) ?? const []) {
      if (raw is! Map) continue;
      try {
        places.add(AttractionModel.fromJson(raw.cast<String, dynamic>()));
      } catch (e) {
        debugPrint('Neva place skipped: $e');
      }
    }
    return NevaReply(
      text: text,
      places: places,
      query: (data['query'] ?? '').toString(),
      links: NevaLink.listFrom(data['links']),
      speech: NevaSpeechClip.listFrom(data['speech']),
      transcript: (data['transcript'] ?? '').toString().trim(),
      voicePaused: data['voice_paused'] == true,
    );
  }
}
