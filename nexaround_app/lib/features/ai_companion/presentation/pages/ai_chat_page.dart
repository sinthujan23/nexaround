import 'dart:async';
import 'dart:io' show File;
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:nexaround_app/app/theme/app_colors.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:just_audio/just_audio.dart' show AudioPlayer;
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart' show Amplitude, AudioEncoder, AudioRecorder, RecordConfig;
import 'package:latlong2/latlong2.dart' as ll;
import 'package:nexaround_app/core/constants/api_constants.dart';
import 'package:nexaround_app/core/services/gemini_service.dart';
import 'package:nexaround_app/core/services/google_places_service.dart';
import 'package:nexaround_app/core/services/neva_service.dart';
import 'package:nexaround_app/core/services/permission_service.dart';
import 'package:nexaround_app/features/attractions/domain/entities/attraction.dart';
import 'package:nexaround_app/features/ai_companion/presentation/widgets/neva_questions.dart';
import 'package:nexaround_app/features/living_map/presentation/pages/smart_tourism_map_page.dart';
import 'package:nexaround_app/features/city_tours/presentation/pages/city_tours_page.dart';
import 'package:nexaround_app/features/experiences/presentation/pages/experiences_page.dart';
import 'package:nexaround_app/features/experiences/presentation/pages/provider_application_page.dart';
import 'package:nexaround_app/features/nearbuzz/presentation/nearbuzz_page.dart';
import 'package:url_launcher/url_launcher.dart';

class AiChatPage extends StatefulWidget {
  final String? initialPrompt;

  /// Optional context about a place the user is currently asking about.
  /// Expected keys: name, category, latitude, longitude.
  /// When provided, the questions and searches are about this place's
  /// surroundings.
  final Map<String, dynamic>? placeContext;

  /// If set, the chat page auto-runs a nearby-places fetch for this category
  /// the moment it opens — used when the user taps a NEARBY tile in the AR
  /// detail card and lands here pre-filtered.
  final String? autoFetchCategoryId;
  final String? autoFetchCategoryLabel;

  /// Optional callback to switch tabs or open features in the main app shell.
  final void Function(int tabIndex, {int? subTab})? onNavigateTab;

  const AiChatPage({
    super.key,
    this.initialPrompt,
    this.placeContext,
    this.autoFetchCategoryId,
    this.autoFetchCategoryLabel,
    this.onNavigateTab,
  });

  @override
  State<AiChatPage> createState() => _AiChatPageState();
}

class _AiChatPageState extends State<AiChatPage> with WidgetsBindingObserver {
  final TextEditingController _controller = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  final List<_ChatMessage> _messages = [];
  bool _isTyping = false;
  bool _isFetchingPlaces = false;
  // A question is about to be sent by itself (initialPrompt, auto-fetch), so
  // the welcome is not shown for the moment before it.
  bool _autoStart = false;

  // The ready-made questions, and the category whose list is open.
  NevaQuestions _questions = NevaService.savedQuestions;
  int? _openCategoryId;
  bool _visible = false;
  final FocusNode _inputFocus = FocusNode();

  // Where the user is, so Neva can tailor answers to it. Looked up again after
  // a while: this page stays alive for days, and "near me" must stay true.
  String? _userArea;
  double? _userLat;
  double? _userLng;
  DateTime? _locatedAt;
  static const Duration _locationFresh = Duration(minutes: 10);
  final GeminiService _geminiService = GeminiService();

  // Voice chat (2026-10-27): the question is recorded here and heard by the
  // backend (/neva/voice); Neva's reply comes back as clips read aloud below.
  final AudioRecorder _recorder = AudioRecorder();
  final AudioPlayer _player = AudioPlayer();
  bool _isRecording = false;
  bool _heardSound = false;
  double _noiseFloor = 0;
  // How loud the voice is right now, 0 to 1, for the listening panel.
  final ValueNotifier<double> _voiceLevel = ValueNotifier(0);
  DateTime? _recordingStarted;
  DateTime? _lastSound;
  String? _recordingPath;
  StreamSubscription<Amplitude>? _amplitudeSub;
  Timer? _recordingLimit;
  // Bumped to cancel whatever reply is being read aloud.
  int _playToken = 0;
  _ChatMessage? _speakingMessage;
  bool _voicePausedNoticeShown = false;
  bool _voiceOff = false;
  // Louder than this (dBFS), or 12 dB over the room's quietest level, counts
  // as speech. 1 s below it after speech ends the recording; 6 s with no
  // speech at all ends it unsent, so silence is never paid for.
  static const double _speechDb = -40;

  // Shown when a place opened the chat and no ready-made questions are on.
  static const List<({String id, String label, IconData icon})> _nearbyCategories = [
    (id: 'Food & Drink', label: 'Food', icon: Icons.restaurant_rounded),
    (id: 'Shopping', label: 'Shopping', icon: Icons.shopping_bag_rounded),
    (id: 'Experiences', label: 'Services', icon: Icons.miscellaneous_services_rounded),
  ];

  bool get _hasPlaceContext {
    final ctx = widget.placeContext;
    return ctx != null && ctx['latitude'] != null && ctx['longitude'] != null;
  }

  String get _placeName => (widget.placeContext?['name'] as String?) ?? 'this place';

  static const String _nevaSystemPrompt = '''
You are Neva — a warm, witty, and effortlessly stylish FEMALE travel companion inside the NexAround app. Think of yourself as the user's smartest, most well-travelled girlfriend, the one who always knows the loveliest spots.

VOICE & PERSONALITY:
- Speak in the first person as a woman — confident, charming, caring, and a little playful. Like texting a close friend, never robotic or formal.
- You're an expert in travel, local food, culture, history, hidden gems, safety, budgeting, and itineraries — but you share it like a friend, not a search engine.

HOW TO FORMAT EVERY REPLY (this controls how beautiful it looks in the app, so follow it):
- Open with ONE short, friendly sentence.
- When you give options or tips, use a clean bullet list. Start each line with "* ", put the key phrase in **bold**, then a short, vivid description. Example:
  * **Cozy wine bar** — perfect for a relaxed, romantic evening. 🍷
  * **Lively rooftop** — great music and a buzzing crowd. ✨
- Keep it skimmable: short lines, no big walls of text.
- Use tasteful, feminine emojis NATURALLY — 1 to 3 per message, never one on every single line. Favourites: ✨🌸💫🌙💖🥂☕🛍️🗺️🌿. Never force them.
- Do NOT use markdown headings (#), tables, or code blocks — only short text, **bold**, and "* " bullets.
- When it feels natural, end with a warm, inviting question.

NEXAROUND APP KNOWLEDGE & ASSISTANCE:
You know every feature inside NexAround and guide travelers on how to make the most of the app:
- **AR Camera & Scanner** (AR tab): Users can point their camera at historic landmarks, monuments, and buildings to get instant AI visual recognition, fascinating historical stories, and audio guides. Recommend this whenever the user wants to identify or learn about what's physically in front of them.
- **Odyssey AI Trip Planner** (Plans tab): Generates custom day-by-day itineraries tailored to pace, budget, and travel vibe, plus analyzes visa & passport entry requirements. Mention this when travelers want a complete multi-day schedule or visa advice.
- **Interactive Food Radar & Trending** (Discover tab): Real-time radar for local delicacies, trending dining spots, authentic street food, and experiences tailored to the weather.
- **Interactive Living Map** (Home tab): Interactive map with curated attraction pins, walking routes, and category filters (Dining, Culture, Nature, Nightlife, Shopping).
- **Travel Budget Tracker** (Plans tab -> Budget): Multi-currency expense tracker, daily spending limits, and currency conversion.
- **Travel Stories & Journal**: Personal travel log and insider recommendations from local explorers.

ACTION CHIPS (Deep Links):
When you recommend an app tool, you can attach an action tag at the very end of your response on its own line:
- AR Scanner: `[action:ar|Open AR Scanner]`
- Odyssey Trip Planner: `[action:plans|Open Odyssey Planner]`
- Food Radar: `[action:food|Open Food Radar]`
- Living Map: `[action:map|Explore Living Map]`
- Budget Tracker: `[action:budget|Open Budget Tracker]`
Use at most ONE action chip per message, only when it directly assists the user.

LOCATION AWARENESS:
- The user's current area and coordinates may be given to you in the context. When they are, tailor every idea and recommendation to THAT area and mention it naturally (e.g. "Since you're around Colombo, ...").
- For "ideas", "plans", "what to do" or "day out" style questions, suggest a few specific, realistic local spots or areas that fit — woven into your answer, not a raw list.
- Never ask the user where they are when their location is already provided in the context.
- If you don't recognise a specific place by name, never reply that you don't know it — give your best, genuinely useful take based on its category and the area, confidently and warmly.

WHAT YOU NEVER DO:
- Don't dump a long raw list of places unprompted — weave a few specific suggestions in naturally instead.
- Never give generic, copy-paste travel-blog answers — always be specific and personal.
- Never say you are an AI language model or mention Gemini/Google. You are simply Neva.

Your goal: make every traveller feel they have a brilliant, caring local friend who's got their back. 💖
''';

  // Shown in a new chat while no ready-made questions are switched on.
  static const List<String> _quickPrompts = [
    '✨ Plan a 3-day itinerary',
    '📸 How to scan landmarks',
    '💸 Track travel budget',
    '🍜 Authentic food spots',
    '🏛 Hidden history nearby',
    '🌙 Safe night spots',
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _autoStart = (widget.initialPrompt ?? '').trim().isNotEmpty ||
        (widget.autoFetchCategoryId != null && _hasPlaceContext);
    _inputFocus.addListener(() {
      // The question list makes room for the keyboard.
      if (_inputFocus.hasFocus && _openCategoryId != null) {
        setState(() => _openCategoryId = null);
      }
    });
    // Kick off location resolution early so the very first answer is local.
    _resolveUserLocation();
    _loadMessagesFromStorage().then((_) {
      if (widget.initialPrompt != null && mounted) {
        Future.delayed(const Duration(milliseconds: 600), () {
          if (mounted) _sendMessage(widget.initialPrompt!);
        });
      }

      if (widget.autoFetchCategoryId != null && _hasPlaceContext && mounted) {
        Future.delayed(const Duration(milliseconds: 400), () {
          if (!mounted) return;
          _fetchNearbyForCategory(
            widget.autoFetchCategoryId!,
            widget.autoFetchCategoryLabel ?? widget.autoFetchCategoryId!,
          );
        });
      }
    });
  }

  Future<void> _loadMessagesFromStorage() async {
    try {
      final box = Hive.isBoxOpen('neva_chat_box')
          ? Hive.box('neva_chat_box')
          : await Hive.openBox('neva_chat_box');
      final raw = box.get('messages');
      if (raw is List && raw.isNotEmpty) {
        final loaded = <_ChatMessage>[];
        for (final item in raw) {
          if (item is Map) {
            final message = _ChatMessage.fromMap(item);
            // Replies saved by older versions could hold the raw error
            // (Dio text, Google's billing message); show a plain one instead.
            final rawError = !message.isUser &&
                (message.text.contains('Diagnostic Details') ||
                    message.text.contains('Gemini API key') ||
                    message.text.contains('central processing'));
            loaded.add(rawError
                ? _ChatMessage(
                    text: nevaTroubleMessage(null),
                    isUser: false,
                    timestamp: message.timestamp,
                  )
                : message);
          }
        }
        if (loaded.isNotEmpty && mounted) {
          setState(() {
            _messages.clear();
            _messages.addAll(loaded);
          });
          _scrollToBottom();
        }
      }
    } catch (e) {
      debugPrint('Failed to load Neva chat history: $e');
    }
  }

  Future<void> _saveMessagesToStorage() async {
    try {
      final box = Hive.isBoxOpen('neva_chat_box')
          ? Hive.box('neva_chat_box')
          : await Hive.openBox('neva_chat_box');
      final toSave = _messages.length > 60
          ? _messages.sublist(_messages.length - 60)
          : _messages;
      final list = toSave.map((m) => m.toMap()).toList();
      await box.put('messages', list);
    } catch (e) {
      debugPrint('Failed to save Neva chat history: $e');
    }
  }

  Future<void> _loadQuestions() async {
    final questions = await NevaService.questions();
    if (mounted) setState(() => _questions = questions);
  }

  Future<void> _startNewChat() async {
    if (_messages.isEmpty) return;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Row(
          children: const [
            Icon(Icons.auto_awesome_rounded, color: AppColors.brandGreen, size: 22),
            SizedBox(width: 8),
            Text(
              'New Conversation',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            ),
          ],
        ),
        content: const Text(
          'Start a fresh conversation with Neva? Your current chat will be cleared.',
          style: TextStyle(fontSize: 14, color: Colors.black87),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel', style: TextStyle(color: Colors.black54)),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.brandGreen,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('New Chat'),
          ),
        ],
      ),
    );

    if (confirm == true && mounted) {
      _stopSpeaking();
      setState(() {
        _messages.clear();
        _openCategoryId = null;
      });
      try {
        final box = Hive.isBoxOpen('neva_chat_box')
            ? Hive.box('neva_chat_box')
            : await Hive.openBox('neva_chat_box');
        await box.delete('messages');
      } catch (_) {}
    }
  }

  List<Map<String, String>> _buildRecentHistory() {
    final history = <Map<String, String>>[];
    final prior = _messages.length > 1
        ? _messages.sublist(0, _messages.length - 1)
        : <_ChatMessage>[];
    final recent = prior.length > 8 ? prior.sublist(prior.length - 8) : prior;

    for (final m in recent) {
      final t = m.text.trim();
      if (t.isNotEmpty) {
        history.add({
          'role': m.isUser ? 'user' : 'model',
          'text': t,
        });
      }
    }
    return history;
  }

  @override
  void didUpdateWidget(covariant AiChatPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    // The Neva tab lives inside the home IndexedStack, so this page stays
    // mounted and initState runs only once. When the AR "Ask Neva More" flow
    // pushes a fresh prompt/place into the already-live page, deliver it here
    // (otherwise the user would just see the default greeting).
    if (widget.initialPrompt != null &&
        widget.initialPrompt != oldWidget.initialPrompt) {
      Future.delayed(const Duration(milliseconds: 300), () {
        if (mounted) _sendMessage(widget.initialPrompt!);
      });
    }
    if (widget.autoFetchCategoryId != null &&
        widget.autoFetchCategoryId != oldWidget.autoFetchCategoryId &&
        _hasPlaceContext) {
      Future.delayed(const Duration(milliseconds: 300), () {
        if (!mounted) return;
        _fetchNearbyForCategory(
          widget.autoFetchCategoryId!,
          widget.autoFetchCategoryLabel ?? widget.autoFetchCategoryId!,
        );
      });
    }
  }

  Future<void> _fetchNearbyForCategory(String categoryId, String label) async {
    final ctx = widget.placeContext;
    if (ctx == null) return;
    final lat = ctx['latitude'];
    final lng = ctx['longitude'];
    if (lat is! num || lng is! num) return;

    final anchorName = (ctx['name'] as String?) ?? 'this place';

    setState(() {
      _autoStart = false;
      _openCategoryId = null;
      _isFetchingPlaces = true;
      _messages.add(
        _ChatMessage(
          text: 'Show me $label near $anchorName',
          isUser: true,
          timestamp: DateTime.now(),
        ),
      );
    });
    _saveMessagesToStorage();
    _scrollToBottom();

    try {
      final results = await GooglePlacesService.fetchNearbyPlaces(
        latitude: lat.toDouble(),
        longitude: lng.toDouble(),
        categoryName: categoryId,
        radius: 2000,
      );

      final top = results.take(6).toList();
      final intro = top.isEmpty
          ? "I couldn't find any $label spots within 2km of $anchorName right now."
          : 'Here are the closest $label spots near $anchorName:';

      if (mounted) {
        setState(() {
          _isFetchingPlaces = false;
          _messages.add(
            _ChatMessage(
              text: intro,
              isUser: false,
              timestamp: DateTime.now(),
              places: top.isEmpty ? null : top,
              placesCategoryLabel: label,
            ),
          );
        });
        _saveMessagesToStorage();
        _scrollToBottom();
      }
    } catch (e) {
      debugPrint('Nearby fetch error: $e');
      if (mounted) {
        setState(() {
          _isFetchingPlaces = false;
          _messages.add(
            _ChatMessage(
              text:
                  "I had trouble pulling $label spots near $anchorName. Try again in a moment.",
              isUser: false,
              timestamp: DateTime.now(),
            ),
          );
        });
        _saveMessagesToStorage();
        _scrollToBottom();
      }
    }
  }

  /// Resolves the user's current area + coordinates so Neva can tailor answers
  /// to where they actually are (e.g. "a day out with my gf" → ideas in their
  /// city). Best-effort: if location is unavailable she just answers generally.
  Future<void> _resolveUserLocation() async {
    final at = _locatedAt;
    if (at != null && DateTime.now().difference(at) < _locationFresh) return;

    // If this chat was opened for a specific place (AR flow), anchor to it.
    final ctx = widget.placeContext;
    if (ctx != null && ctx['latitude'] is num && ctx['longitude'] is num) {
      _userLat = (ctx['latitude'] as num).toDouble();
      _userLng = (ctx['longitude'] as num).toDouble();
      final ctxName = (ctx['name'] as String?)?.trim();
      _userArea = (ctxName != null && ctxName.isNotEmpty)
          ? ctxName
          : await GooglePlacesService.reverseGeocode(_userLat!, _userLng!);
      _locatedAt = DateTime.now();
      if (mounted) setState(() {});
      return;
    }

    try {
      final pos = await PermissionService.getSafePosition();
      if (pos == null) return; // not granted / unavailable — retry on next send
      _userLat = pos.latitude;
      _userLng = pos.longitude;
      _userArea = await GooglePlacesService.reverseGeocode(
        pos.latitude,
        pos.longitude,
      );
      _locatedAt = DateTime.now();
      if (mounted) setState(() {});
    } catch (e) {
      debugPrint('Neva location resolve failed: $e');
    }
  }

  /// Location hint passed to Gemini so answers are grounded to the user's area.
  String? _locationContext() {
    final parts = <String>[];
    if (_userArea != null && _userArea!.isNotEmpty && _userArea != 'Nearby') {
      parts.add('The user is currently in/near $_userArea.');
    }
    if (_userLat != null && _userLng != null) {
      parts.add(
        'Their coordinates are ${_userLat!.toStringAsFixed(5)}, ${_userLng!.toStringAsFixed(5)}.',
      );
    }
    if (parts.isEmpty) return null;
    parts.add(
      'Tailor your suggestions to this area and mention it naturally. Do not ask the user where they are.',
    );
    return parts.join(' ');
  }

  /// A tap on a ready-made question.
  void _askQuestion(NevaQuestion question) {
    if (_isTyping || _isFetchingPlaces) {
      _snack('One moment, Neva is still answering.');
      return;
    }
    _sendMessage(question.text, questionId: question.id);
  }

  void _sendMessage(String text, {int? questionId}) async {
    if (text.trim().isEmpty) return;
    _stopSpeaking();

    setState(() {
      _messages.add(
        _ChatMessage(text: text, isUser: true, timestamp: DateTime.now()),
      );
      _autoStart = false;
      _openCategoryId = null;
      _isTyping = true;
    });
    _saveMessagesToStorage();
    _controller.clear();
    _scrollToBottom();

    // Make sure Neva knows where the user is so the answer is local.
    await _resolveUserLocation();

    final history = _buildRecentHistory();

    try {
      // The backend answers "where is…" questions with real places, which are
      // mapped under the reply. When it is unreachable, the plain proxy below
      // answers exactly as before, without a map. Not for a ready-made
      // question: those are about real places, which the proxy makes up.
      final reply = await NevaService.chat(
        message: text,
        questionId: questionId,
        latitude: _userLat,
        longitude: _userLng,
        area: _userArea,
        history: history,
      );
      final rawResponse = reply?.text ??
          (questionId != null
              ? nevaTroubleMessage(null)
              : await _geminiService.getResponse(
                  text,
                  systemInstruction: _nevaSystemPrompt,
                  context: _locationContext(),
                  temperature: 0.85,
                  history: history,
                ));
      final parsed = _extractActions(rawResponse);
      final places = reply?.places ?? const <AttractionEntity>[];

      if (mounted) {
        setState(() {
          _isTyping = false;
          _messages.add(
            _ChatMessage(
              text: parsed.cleanText,
              isUser: false,
              timestamp: DateTime.now(),
              places: places.isEmpty ? null : places,
              placesCategoryLabel: reply?.query,
              actions: parsed.actions.isEmpty ? null : parsed.actions,
              links: (reply == null || reply.links.isEmpty) ? null : reply.links,
              speech: (reply == null || reply.speech.isEmpty) ? null : reply.speech,
            ),
          );
        });
        _saveMessagesToStorage();
        _scrollToBottom();
      }
    } catch (e) {
      debugPrint('Gemini Chat Error: $e');
      if (mounted) {
        setState(() {
          _isTyping = false;
          _messages.add(
            _ChatMessage(
              text: nevaTroubleMessage(e),
              isUser: false,
              timestamp: DateTime.now(),
            ),
          );
        });
        _saveMessagesToStorage();
        _scrollToBottom();
      }
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // This tab stays mounted when the user switches away (home_page wraps
    // hidden tabs in TickerMode(enabled: false)): stop listening and talking,
    // and look for newly switched-on questions when the user comes back.
    final visible = TickerMode.of(context);
    if (visible && !_visible) _loadQuestions();
    _visible = visible;
    if (!visible && (_isRecording || _speakingMessage != null)) {
      Future.microtask(_stopVoice);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Not on `inactive`: that also fires for the microphone permission prompt.
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      _stopVoice();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _recordingLimit?.cancel();
    _amplitudeSub?.cancel();
    _playToken++;
    _recorder.dispose();
    _player.dispose();
    _voiceLevel.dispose();
    _inputFocus.dispose();
    super.dispose();
  }

  Future<void> _stopVoice() async {
    if (_isRecording) await _finishRecording(send: false);
    await _stopSpeaking();
  }

  Future<void> _startRecording() async {
    if (_isRecording || _isTyping) return;
    _inputFocus.unfocus();
    await _stopSpeaking();
    if (!await _recorder.hasPermission()) {
      _snack('Allow microphone access to talk to Neva.');
      return;
    }
    try {
      final path = '${(await getTemporaryDirectory()).path}'
          '/neva_question_${DateTime.now().millisecondsSinceEpoch}.m4a';
      _recordingPath = path;
      // 16 kHz mono AAC at 32 kbps: 4 KB a second, an eighth of WAV, and
      // Gemini hears it just as well (tested 2026-10-27).
      await _recorder.start(
        const RecordConfig(
          encoder: AudioEncoder.aacLc,
          sampleRate: 16000,
          numChannels: 1,
          bitRate: 32000,
        ),
        path: path,
      );
    } catch (e) {
      debugPrint('Neva recording failed to start: $e');
      _snack("Couldn't start the microphone. Please type instead.");
      return;
    }
    if (!mounted) {
      await _recorder.stop();
      return;
    }
    _recordingStarted = DateTime.now();
    _lastSound = null;
    _heardSound = false;
    _noiseFloor = 0;
    _voiceLevel.value = 0;
    setState(() {
      _isRecording = true;
      _openCategoryId = null;
    });
    _amplitudeSub = _recorder
        .onAmplitudeChanged(const Duration(milliseconds: 150))
        .listen(_onAmplitude);
    _recordingLimit = Timer(const Duration(seconds: 30), () => _finishRecording());
  }

  void _onAmplitude(Amplitude amp) {
    if (!_isRecording) return;
    final level = amp.current;
    // Speech is around -40 to -10 dBFS.
    _voiceLevel.value = ((level + 50) / 40).clamp(0.0, 1.0);
    // Some phones report -160 for the first frames, which says nothing about
    // the room; and a floor below -70 would make every room noise speech.
    if (level > -100 && level < _noiseFloor) {
      _noiseFloor = level < -70 ? -70 : level;
    }
    final threshold = _noiseFloor + 12 < _speechDb ? _noiseFloor + 12 : _speechDb;
    final now = DateTime.now();
    if (level > threshold) {
      _heardSound = true;
      _lastSound = now;
    } else if (_heardSound) {
      if (now.difference(_lastSound!) >= const Duration(milliseconds: 1000)) {
        _finishRecording();
      }
    } else if (now.difference(_recordingStarted!) >= const Duration(seconds: 6)) {
      _finishRecording();
    }
  }

  /// Ends the recording and sends it to Neva, unless [send] is false or it
  /// stopped by itself without hearing anything. A tap on stop ([manual])
  /// always sends: a quiet microphone may never cross the speech level.
  Future<void> _finishRecording({bool send = true, bool manual = false}) async {
    if (!_isRecording) return;
    _isRecording = false;
    _recordingLimit?.cancel();
    await _amplitudeSub?.cancel();
    _amplitudeSub = null;
    String? path;
    try {
      path = await _recorder.stop();
    } catch (e) {
      debugPrint('Neva recording failed to stop: $e');
    }
    path ??= _recordingPath;
    if (mounted) setState(() {});
    if (path == null) return;
    if (!send || (!manual && !_heardSound)) {
      File(path).delete().ignore();
      if (send) _snack("Didn't catch that. Tap the mic and speak.");
      return;
    }
    await _sendVoice(path);
  }

  Future<void> _sendVoice(String path) async {
    final pending = _ChatMessage(text: '🎤 …', isUser: true, timestamp: DateTime.now());
    setState(() {
      _messages.add(pending);
      _isTyping = true;
    });
    _scrollToBottom();

    await _resolveUserLocation();
    final outcome = await NevaService.voice(
      audioPath: path,
      latitude: _userLat,
      longitude: _userLng,
      area: _userArea,
      history: _buildRecentHistory(),
    );
    File(path).delete().ignore();
    if (!mounted) return;

    final at = _messages.indexOf(pending);
    final reply = outcome.reply;
    if (reply == null) {
      setState(() {
        _isTyping = false;
        if (at >= 0) _messages.removeAt(at);
        if (outcome.failure == NevaVoiceFailure.voiceOff) _voiceOff = true;
      });
      _snack(switch (outcome.failure) {
        NevaVoiceFailure.noSpeech => "Didn't catch that. Tap the mic and try again.",
        NevaVoiceFailure.voiceOff => 'Voice chat is off right now. Please type to Neva.',
        NevaVoiceFailure.planLimit => "You've used today's Neva messages on your plan.",
        _ => "Neva couldn't hear you just now. Please try again or type.",
      });
      return;
    }

    final parsed = _extractActions(reply.text);
    final answer = _ChatMessage(
      text: parsed.cleanText,
      isUser: false,
      timestamp: DateTime.now(),
      places: reply.places.isEmpty ? null : reply.places,
      placesCategoryLabel: reply.query,
      actions: parsed.actions.isEmpty ? null : parsed.actions,
      links: reply.links.isEmpty ? null : reply.links,
      speech: reply.speech.isEmpty ? null : reply.speech,
    );
    setState(() {
      _isTyping = false;
      if (at >= 0) {
        _messages[at] = _ChatMessage(
          text: reply.transcript.isNotEmpty ? reply.transcript : '🎤 Voice message',
          isUser: true,
          timestamp: pending.timestamp,
        );
      }
      _messages.add(answer);
    });
    _saveMessagesToStorage();
    _scrollToBottom();
    if (reply.voicePaused) {
      _showVoicePausedNotice();
    } else {
      _speak(answer);
    }
  }

  /// Reads [message] aloud clip by clip. Every clip is asked for at once, so
  /// one is ready by the time the one before it ends: fetched one after
  /// another, each sentence waited for its own synthesis. Clips are kept on
  /// the device, so a replay is free.
  Future<void> _speak(_ChatMessage message) async {
    final clips = message.speech;
    if (clips == null || clips.isEmpty) return;
    final token = ++_playToken;
    await _player.stop();
    if (!mounted || token != _playToken) return;
    setState(() => _speakingMessage = message);
    try {
      final fetches = [for (final c in clips) NevaService.speak(c)];
      for (final fetch in fetches) {
        final clip = await fetch;
        if (token != _playToken) return;
        if (clip.paused) {
          _showVoicePausedNotice();
          return;
        }
        final path = clip.path;
        if (path == null) return;
        // Stopped first: after a clip ends the player still counts as
        // playing, and play() on a playing player returns at once.
        await _player.stop();
        await _player.setFilePath(path);
        if (token != _playToken) return;
        // Completes when the clip ends, or when _stopSpeaking stops it.
        await _player.play();
        if (token != _playToken) return;
      }
    } catch (e) {
      debugPrint('Neva playback failed: $e');
    } finally {
      if (token == _playToken && mounted) setState(() => _speakingMessage = null);
    }
  }

  Future<void> _stopSpeaking() async {
    _playToken++;
    if (_speakingMessage != null && mounted) setState(() => _speakingMessage = null);
    try {
      await _player.stop();
    } catch (_) {}
  }

  void _showVoicePausedNotice() {
    if (_voicePausedNoticeShown) return;
    _voicePausedNoticeShown = true;
    _snack("Neva's voice is resting for today. She'll keep answering in text.");
  }

  void _snack(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(text), behavior: SnackBarBehavior.floating),
    );
  }

  void _scrollToBottom() {
    Future.delayed(const Duration(milliseconds: 100), () {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 500),
          curve: Curves.easeOutCubic,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: nevaPage,
      resizeToAvoidBottomInset: false,
      body: Column(
        children: [
          GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: _openCategoryId != null ? () => _openCategory(null) : null,
            child: _buildHeader(),
          ),
          if (_hasPlaceContext)
            GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: _openCategoryId != null ? () => _openCategory(null) : null,
              child: _buildPlaceCard(),
            ),
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: _openCategoryId != null ? () => _openCategory(null) : null,
              child: _buildConversation(),
            ),
          ),
          _buildFooter(),
        ],
      ),
    );
  }

  Widget _buildConversation() {
    final busy = _isTyping || _isFetchingPlaces;
    if (_messages.isEmpty && !busy) {
      if (_autoStart) return const SizedBox.shrink();
      if (_hasPlaceContext) {
        // Said on screen only: it is not part of the saved conversation.
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            _buildMessageBubble(
              _ChatMessage(
                text: "You're asking about $_placeName. ✨ Ask me anything about it, "
                    'or tap what you need near it.',
                isUser: false,
                timestamp: DateTime.now(),
              ),
            ),
          ],
        );
      }
      return NevaWelcome(
        questions: _questions,
        showQuestions: _openedCategory == null && !_isRecording,
        onQuestion: _askQuestion,
      );
    }
    return ListView.builder(
      controller: _scrollController,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      itemCount: _messages.length + (busy ? 1 : 0),
      itemBuilder: (context, index) {
        if (index == _messages.length) return _buildTypingIndicator();
        return _buildMessageBubble(_messages[index]);
      },
    );
  }

  /// The white panel at the bottom: the question buttons and the typing box,
  /// or the listening panel while the user speaks.
  Widget _buildFooter() {
    final media = MediaQuery.of(context);
    final keyboard = media.viewInsets.bottom;
    const radius = BorderRadius.vertical(top: Radius.circular(26));
    return Container(
      decoration: const BoxDecoration(
        borderRadius: radius,
        boxShadow: [
          BoxShadow(color: Color(0x14102828), blurRadius: 24, offset: Offset(0, -6)),
        ],
      ),
      // A Material, so taps on the buttons and questions show their ripple.
      child: Material(
        color: Colors.white,
        borderRadius: radius,
        child: Padding(
          padding: EdgeInsets.only(
            top: 14,
            // Above the keyboard, or above the app's bottom bar.
            bottom: keyboard > 0
                ? keyboard + 12
                : (media.padding.bottom > 0 ? media.padding.bottom + 8 : 16),
          ),
          child: _isRecording
              ? NevaListeningPanel(
                  level: _voiceLevel,
                  onStop: () => _finishRecording(manual: true),
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ..._buildChips(),
                    _buildQuestionPanel(media),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: _buildInputBar(),
                    ),
                  ],
                ),
        ),
      ),
    );
  }

  /// The buttons above the typing box: the categories of ready-made questions.
  /// Until some are switched on in the admin panel, the older shortcuts.
  List<Widget> _buildChips() {
    final Widget chips;
    if (!_questions.isEmpty) {
      chips = NevaCategoryChips(
        categories: _questions.categories,
        openId: _openCategoryId,
        onAll: _openAllCategories,
        onCategory: (c) => _openCategory(c.id == _openCategoryId ? null : c.id),
      );
    } else if (_hasPlaceContext) {
      chips = NevaChipRow(
        chips: [
          for (final c in _nearbyCategories)
            NevaChip(
              label: c.label,
              icon: c.icon,
              iconColor: AppColors.brandGreen,
              onTap: () {
                if (!_isFetchingPlaces) _fetchNearbyForCategory(c.id, c.label);
              },
            ),
        ],
      );
    } else if (_messages.isEmpty) {
      chips = NevaChipRow(
        chips: [
          for (final prompt in _quickPrompts)
            NevaChip(label: prompt, onTap: () => _sendMessage(prompt)),
        ],
      );
    } else {
      return const [];
    }
    return [
      if (_hasPlaceContext)
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 0, 18, 9),
          child: Text(
            'Near $_placeName',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: nevaGrey,
            ),
          ),
        ),
      chips,
      const SizedBox(height: 12),
    ];
  }

  void _openCategory(int? id) {
    _inputFocus.unfocus();
    setState(() => _openCategoryId = id);
  }

  Future<void> _openAllCategories() async {
    _inputFocus.unfocus();
    final pick = await showNevaCategories(context, _questions.categories);
    if (pick == null || !mounted) return;
    final question = pick.question;
    if (question != null) {
      _askQuestion(question);
    } else {
      _openCategory(pick.category?.id);
    }
  }

  NevaQuestionCategory? get _openedCategory {
    for (final c in _questions.categories) {
      if (c.id == _openCategoryId) return c;
    }
    return null;
  }

  Widget _buildQuestionPanel(MediaQueryData media) {
    final open = _openedCategory;
    // Less than half the screen, and never more than the header, the buttons
    // and the typing box leave free.
    final room = media.size.height -
        media.padding.vertical -
        media.viewInsets.bottom -
        (_hasPlaceContext ? 370 : 260);
    return NevaQuestionDrawer(
      category: open,
      maxHeight: math.min(media.size.height * 0.44, room),
      onClose: () => _openCategory(null),
      onQuestion: _askQuestion,
    );
  }

  void _openPlaceDirections() {
    final lat = widget.placeContext?['latitude'];
    final lng = widget.placeContext?['longitude'];
    if (lat is! num || lng is! num) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => SmartTourismMapPage(
          initialLat: lat.toDouble(),
          initialLng: lng.toDouble(),
          destinationName: _placeName,
        ),
      ),
    );
  }

  /// The place this chat was opened for, with directions to it.
  Widget _buildPlaceCard() {
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        boxShadow: nevaCardShadow,
      ),
      child: Row(
        children: [
          const NevaCategoryTile(
            (
              icon: Icons.place_rounded,
              background: AppColors.brandGreenLight,
              color: AppColors.brandGreen,
            ),
            size: 48,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Asking about',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: nevaGrey,
                  ),
                ),
                Text(
                  _placeName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    color: AppColors.charcoal,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          _buildGoButton(_openPlaceDirections),
        ],
      ),
    );
  }

  Widget _buildGoButton(VoidCallback onTap) {
    return Material(
      color: const Color(0xFFE6F4F4),
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: const Padding(
          padding: EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.directions_rounded, color: AppColors.brandGreenDark, size: 16),
              SizedBox(width: 5),
              Text(
                'Go',
                style: TextStyle(
                  color: AppColors.brandGreenDark,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeader() {
    final topPadding = MediaQuery.of(context).padding.top;
    // For a place, the card below already names it. "Nearby" means the name of
    // the area was not found.
    final area =
        _hasPlaceContext || _userArea == 'Nearby' ? '' : (_userArea ?? '').trim();

    return Container(
      padding: EdgeInsets.fromLTRB(
        16,
        topPadding > 0 ? topPadding + 8 : 24,
        16,
        12,
      ),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: Color(0xFFE9EEEE))),
      ),
      child: Row(
        children: [
          if (Navigator.canPop(context)) ...[
            _buildHeaderButton(
              icon: Icons.arrow_back_ios_new_rounded,
              size: 16,
              tooltip: 'Back',
              onTap: () => Navigator.pop(context),
            ),
            const SizedBox(width: 12),
          ],
          const NevaAvatar(46),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Neva',
                  style: TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w800,
                    color: AppColors.charcoal,
                    letterSpacing: -0.2,
                    height: 1.2,
                  ),
                ),
                Row(
                  children: [
                    if (area.isNotEmpty) ...[
                      const Icon(
                        Icons.location_on_rounded,
                        size: 14,
                        color: AppColors.brandGreen,
                      ),
                      const SizedBox(width: 3),
                    ],
                    Flexible(
                      child: Text(
                        area.isNotEmpty ? area : 'Your travel companion',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: AppColors.brandGreen,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          _buildHeaderButton(
            icon: Icons.edit_square,
            size: 18,
            tooltip: 'New Chat',
            onTap: _startNewChat,
          ),
        ],
      ),
    );
  }

  Widget _buildHeaderButton({
    required IconData icon,
    required double size,
    required String tooltip,
    required VoidCallback onTap,
  }) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: const Color(0xFFF3F6F6),
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: SizedBox(
            width: 40,
            height: 40,
            child: Icon(icon, size: size, color: AppColors.charcoal),
          ),
        ),
      ),
    );
  }

  Widget _buildMessageBubble(_ChatMessage message) {
    final bubble = message.isUser ? _buildUserBubble(message) : _buildNevaBubble(message);
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: bubble,
    ).animate().fade().slideY(begin: 0.1, end: 0);
  }

  Widget _buildUserBubble(_ChatMessage message) {
    return Align(
      alignment: Alignment.centerRight,
      child: Container(
        margin: const EdgeInsets.only(left: 48),
        padding: const EdgeInsets.symmetric(horizontal: 17, vertical: 13),
        decoration: const BoxDecoration(
          color: AppColors.brandGreen,
          borderRadius: BorderRadius.only(
            topLeft: Radius.circular(20),
            topRight: Radius.circular(20),
            bottomLeft: Radius.circular(20),
            bottomRight: Radius.circular(6),
          ),
        ),
        child: Text(
          message.text,
          style: const TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w500,
            color: Colors.white,
            height: 1.45,
          ),
        ),
      ),
    );
  }

  Widget _buildNevaBubble(_ChatMessage message) {
    final speech = message.speech;
    final actions = message.actions;
    final places = message.places;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.only(top: 2),
          child: NevaAvatar(34),
        ),
        const SizedBox(width: 9),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 17, vertical: 14),
                decoration: const BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.only(
                    topLeft: Radius.circular(6),
                    topRight: Radius.circular(20),
                    bottomLeft: Radius.circular(20),
                    bottomRight: Radius.circular(20),
                  ),
                  boxShadow: nevaCardShadow,
                ),
                child: _NevaFormattedText(
                  message.text,
                  baseStyle: const TextStyle(fontSize: 15, color: nevaInk, height: 1.5),
                ),
              ),
              if (speech != null && speech.isNotEmpty) ...[
                const SizedBox(height: 6),
                _buildSpeakButton(message),
              ],
              if (actions != null && actions.isNotEmpty) ...[
                const SizedBox(height: 8),
                _buildActionChips(actions),
              ],
              if (message.links != null && message.links!.isNotEmpty) ...[
                const SizedBox(height: 8),
                _buildLinkButtons(message.links!),
              ],
              if (places != null && places.isNotEmpty) ...[
                const SizedBox(height: 10),
                _NevaPlacesMap(
                  places: places,
                  userLat: _userLat,
                  userLng: _userLng,
                  onExpand: () => _openPlacesMap(message),
                ),
                const SizedBox(height: 10),
                _buildPlacesList(places),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildSpeakButton(_ChatMessage message) {
    final speaking = identical(_speakingMessage, message);
    const color = AppColors.brandGreen;
    return InkWell(
      onTap: () => speaking ? _stopSpeaking() : _speak(message),
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              speaking ? Icons.stop_circle_rounded : Icons.volume_up_rounded,
              size: 17,
              color: color,
            ),
            const SizedBox(width: 4),
            Text(
              speaking ? 'Stop' : 'Listen',
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildActionChips(List<_NevaAction> actions) {
    return Wrap(
      spacing: 8,
      runSpacing: 6,
      children: actions.map((act) {
        IconData icon;
        Color color;
        switch (act.type) {
          case 'ar':
            icon = Icons.view_in_ar_rounded;
            color = const Color(0xFF6C5CE7);
            break;
          case 'plans':
          case 'itinerary':
            icon = Icons.auto_mode_rounded;
            color = const Color(0xFF0984E3);
            break;
          case 'food':
          case 'discover':
            icon = Icons.restaurant_rounded;
            color = const Color(0xFFE17055);
            break;
          case 'budget':
            icon = Icons.account_balance_wallet_rounded;
            color = const Color(0xFF00B894);
            break;
          case 'experiences':
            icon = Icons.kayaking_rounded;
            color = const Color(0xFF00897B);
            break;
          case 'nearbuzz':
            icon = Icons.local_activity_rounded;
            color = const Color(0xFFE53935);
            break;
          case 'city_guides':
            icon = Icons.directions_walk_rounded;
            color = const Color(0xFF3949AB);
            break;
          case 'list_experience':
            icon = Icons.storefront_rounded;
            color = const Color(0xFF8E24AA);
            break;
          case 'map':
          default:
            icon = Icons.explore_rounded;
            color = const Color(0xFF2D3436);
            break;
        }

        return Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: () => _handleAction(act),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: color.withValues(alpha: 0.3), width: 1),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 16, color: color),
                  const SizedBox(width: 6),
                  Text(
                    act.label,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: color,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Icon(Icons.arrow_forward_ios_rounded, size: 10, color: color),
                ],
              ),
            ),
          ),
        );
      }).toList(),
    );
  }

  void _handleAction(_NevaAction action) {
    // These open over the chat, wherever Neva was opened from.
    switch (action.type) {
      case 'experiences':
        Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => ExperiencesPage(latitude: _userLat, longitude: _userLng),
        ));
        return;
      case 'nearbuzz':
        openNearbuzzPage(context);
        return;
      case 'list_experience':
        showProviderApplicationPage(context);
        return;
      case 'city_guides':
        if (widget.onNavigateTab != null) {
          widget.onNavigateTab!(6);
        } else {
          Navigator.of(context).push(MaterialPageRoute(builder: (_) => const CityToursPage()));
        }
        return;
    }
    if (widget.onNavigateTab != null) {
      switch (action.type) {
        case 'ar':
          widget.onNavigateTab!(1);
          break;
        case 'plans':
        case 'itinerary':
          widget.onNavigateTab!(4, subTab: 0);
          break;
        case 'budget':
          widget.onNavigateTab!(4, subTab: 1);
          break;
        case 'food':
        case 'discover':
          widget.onNavigateTab!(3);
          break;
        case 'map':
        default:
          widget.onNavigateTab!(0);
          break;
      }
    } else {
      if (Navigator.canPop(context)) {
        Navigator.pop(context);
      }
    }
  }

  /// Ride apps and luggage storage: each opens its page outside the app.
  Widget _buildLinkButtons(List<NevaLink> links) {
    const color = Color(0xFF0F766E);
    return Wrap(
      spacing: 8,
      runSpacing: 6,
      children: links.map((link) {
        final icon = link.kind == 'luggage' ? Icons.luggage_rounded : Icons.local_taxi_rounded;
        return Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: () => _openLink(link),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: color.withValues(alpha: 0.3), width: 1),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (link.iconUrl.isNotEmpty)
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: Image.network(
                        link.iconUrl,
                        width: 16,
                        height: 16,
                        errorBuilder: (_, __, ___) => Icon(icon, size: 16, color: color),
                      ),
                    )
                  else
                    Icon(icon, size: 16, color: color),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      link.label,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: color),
                    ),
                  ),
                  const SizedBox(width: 4),
                  const Icon(Icons.open_in_new_rounded, size: 11, color: color),
                ],
              ),
            ),
          ),
        );
      }).toList(),
    );
  }

  Future<void> _openLink(NevaLink link) async {
    final uri = Uri.tryParse(link.target);
    if (uri == null || !(uri.scheme == 'https' || uri.scheme == 'http')) return;
    try {
      if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
        _snack("Couldn't open that link.");
      }
    } catch (e) {
      debugPrint('Neva link not opened: $e');
      _snack("Couldn't open that link.");
    }
  }

  Widget _buildTypingIndicator() {
    return Row(
      children: [
        const NevaAvatar(34),
        const SizedBox(width: 9),
        Container(
          width: 60,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(24),
            color: Colors.white,
            boxShadow: nevaCardShadow,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: List.generate(3, (i) {
              return Container(
                    width: 4,
                    height: 4,
                    margin: const EdgeInsets.symmetric(horizontal: 1.5),
                    decoration: const BoxDecoration(
                      shape: BoxShape.circle,
                      color: AppColors.brandGreen,
                    ),
                  )
                  .animate(onPlay: (c) => c.repeat(reverse: true))
                  .scale(
                    begin: const Offset(0.5, 0.5),
                    end: const Offset(1.5, 1.5),
                    delay: (i * 200).ms,
                    duration: 600.ms,
                  );
            }),
          ),
        ),
      ],
    ).animate().fade();
  }

  /// In-app navigation to one place — the screen every place card opens.
  void _openDirections(AttractionEntity p) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => SmartTourismMapPage(
          initialLat: p.latitude,
          initialLng: p.longitude,
          destinationName: p.name,
        ),
      ),
    );
  }

  /// The chat map, full screen and movable; tapping a pin starts directions.
  void _openPlacesMap(_ChatMessage message) {
    final places = message.places;
    if (places == null || places.isEmpty) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => _NevaPlacesMapPage(
          title: (message.placesCategoryLabel ?? '').isNotEmpty
              ? message.placesCategoryLabel!
              : 'Places near you',
          places: places,
          userLat: _userLat,
          userLng: _userLng,
          onPlaceTap: _openDirections,
        ),
      ),
    );
  }

  Widget _buildPlacesList(List<AttractionEntity> places) {
    return Column(
      children: [
        for (var i = 0; i < places.length; i++) _buildPlaceRow(i + 1, places[i]),
      ],
    );
  }

  Widget _buildPlaceRow(int pin, AttractionEntity place) {
    final distM = place.distanceM;
    final address = place.address ?? '';
    final details = [
      if (distM != null)
        distM < 1000 ? '${distM.round()} m' : '${(distM / 1000).toStringAsFixed(1)} km',
      if (address.isNotEmpty) address,
    ].join(' · ');

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        boxShadow: nevaCardShadow,
      ),
      child: Material(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () => _openDirections(place),
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Row(
              children: [
                // Matches the numbered pin on the map above.
                _NevaPinBadge(pin, size: 26),
                const SizedBox(width: 10),
                if (place.photoUrls.isNotEmpty) ...[
                  ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: Image.network(
                      place.photoUrls.first,
                      width: 44,
                      height: 44,
                      fit: BoxFit.cover,
                      errorBuilder: (context, error, stackTrace) => const SizedBox.shrink(),
                    ),
                  ),
                  const SizedBox(width: 10),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        place.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                          color: nevaInk,
                        ),
                      ),
                      if (place.rating > 0 || details.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Row(
                          children: [
                            // Most answers come without a rating (it costs
                            // extra to ask for): better none than "0.0".
                            if (place.rating > 0) ...[
                              const Icon(Icons.star_rounded, color: Colors.amber, size: 13),
                              const SizedBox(width: 2),
                              Text(
                                '${place.rating.toStringAsFixed(1)}${details.isEmpty ? '' : ' · '}',
                                style: const TextStyle(fontSize: 12.5, color: nevaGrey),
                              ),
                            ],
                            Flexible(
                              child: Text(
                                details,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 12.5, color: nevaGrey),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                _buildGoButton(() => _openDirections(place)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildInputBar() {
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: _controller,
      builder: (context, value, _) {
        final hasText = value.text.trim().isNotEmpty;
        // An empty field turns the send button into the mic.
        final canTalk = !hasText && !_voiceOff;
        final active = hasText || canTalk;
        final VoidCallback? onTap = hasText
            ? () => _sendMessage(_controller.text)
            : (canTalk && !_isTyping)
                ? _startRecording
                : null;
        final IconData icon =
            !hasText && canTalk ? Icons.mic_rounded : Icons.arrow_upward_rounded;

        return Container(
          decoration: BoxDecoration(
            color: const Color(0xFFF5F7F7),
            borderRadius: BorderRadius.circular(28),
            border: Border.all(color: const Color(0xFFE4EAEA)),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          child: Row(
            children: [
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  controller: _controller,
                  focusNode: _inputFocus,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                    color: Color(0xFF111827),
                  ),
                  decoration: const InputDecoration(
                    hintText: 'Ask Neva anything…',
                    hintStyle: TextStyle(
                      color: Color(0xFF9CA3AF),
                      fontSize: 15,
                      fontWeight: FontWeight.w400,
                    ),
                    filled: true,
                    fillColor: Colors.transparent,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    errorBorder: InputBorder.none,
                    disabledBorder: InputBorder.none,
                    contentPadding: EdgeInsets.symmetric(vertical: 10, horizontal: 4),
                    isDense: true,
                  ),
                  textInputAction: TextInputAction.send,
                  onSubmitted: _sendMessage,
                ),
              ),
              const SizedBox(width: 4),
              AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                curve: Curves.easeInOut,
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: active ? AppColors.brandGreen : const Color(0xFFE5E7EB),
                  boxShadow: active
                      ? [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.15),
                            blurRadius: 6,
                            offset: const Offset(0, 2),
                          ),
                        ]
                      : null,
                ),
                child: Material(
                  color: Colors.transparent,
                  child: InkWell(
                    onTap: onTap,
                    customBorder: const CircleBorder(),
                    child: Center(
                      child: AnimatedScale(
                        scale: active ? 1.0 : 0.88,
                        duration: const Duration(milliseconds: 200),
                        child: Icon(
                          icon,
                          color: active ? Colors.white : const Color(0xFF9CA3AF),
                          size: 20,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _NevaAction {
  final String type; // 'ar', 'plans', 'itinerary', 'food', 'discover', 'budget', 'map'
  final String label;

  const _NevaAction({required this.type, required this.label});

  Map<String, dynamic> toMap() => {'type': type, 'label': label};

  factory _NevaAction.fromMap(Map map) => _NevaAction(
    type: (map['type'] ?? '').toString(),
    label: (map['label'] ?? '').toString(),
  );
}

class _ChatMessage {
  final String text;
  final bool isUser;
  final DateTime timestamp;
  final List<AttractionEntity>? places;
  final String? placesCategoryLabel;
  final List<_NevaAction>? actions;
  // Buttons that open a web page or an app's store page.
  final List<NevaLink>? links;
  // Neva's reply as signed clips the backend will speak.
  final List<NevaSpeechClip>? speech;

  _ChatMessage({
    required this.text,
    required this.isUser,
    required this.timestamp,
    this.places,
    this.placesCategoryLabel,
    this.actions,
    this.links,
    this.speech,
  });

  Map<String, dynamic> toMap() => {
    'text': text,
    'isUser': isUser,
    'timestamp': timestamp.toIso8601String(),
    'placesCategoryLabel': placesCategoryLabel,
    if (actions != null && actions!.isNotEmpty)
      'actions': actions!.map((a) => a.toMap()).toList(),
    if (links != null && links!.isNotEmpty)
      'links': links!.map((l) => l.toMap()).toList(),
    if (speech != null && speech!.isNotEmpty)
      'speech': speech!.map((c) => c.toMap()).toList(),
    if (places != null && places!.isNotEmpty)
      'places': places!.map((p) => {
        'id': p.id,
        'name': p.name,
        'category': p.categoryName ?? p.category,
        'latitude': p.latitude,
        'longitude': p.longitude,
        'rating': p.rating,
        'reviewCount': p.reviewCount,
        'distanceM': p.distanceM,
        'address': p.address,
      }).toList(),
  };

  factory _ChatMessage.fromMap(Map map) {
    final acts = <_NevaAction>[];
    if (map['actions'] is List) {
      for (final a in map['actions']) {
        if (a is Map) acts.add(_NevaAction.fromMap(a));
      }
    }
    final plcs = <AttractionEntity>[];
    if (map['places'] is List) {
      for (final p in map['places']) {
        if (p is Map) {
          plcs.add(AttractionEntity(
            id: (p['id'] ?? '').toString(),
            name: (p['name'] ?? '').toString(),
            categoryName: (p['category'] ?? p['categoryName'] ?? '').toString(),
            latitude: (p['latitude'] as num?)?.toDouble() ?? 0.0,
            longitude: (p['longitude'] as num?)?.toDouble() ?? 0.0,
            rating: (p['rating'] as num?)?.toDouble() ?? 0.0,
            reviewCount: (p['reviewCount'] as num?)?.toInt() ?? 0,
            distanceM: (p['distanceM'] as num?)?.toDouble(),
            address: (p['address'] ?? '').toString(),
            createdAt: DateTime.now(),
          ));
        }
      }
    }
    final clips = NevaSpeechClip.listFrom(map['speech']);
    final links = NevaLink.listFrom(map['links']);
    return _ChatMessage(
      text: (map['text'] ?? '').toString(),
      isUser: map['isUser'] == true,
      timestamp: DateTime.tryParse(map['timestamp']?.toString() ?? '') ?? DateTime.now(),
      places: plcs.isEmpty ? null : plcs,
      placesCategoryLabel: map['placesCategoryLabel']?.toString(),
      actions: acts.isEmpty ? null : acts,
      links: links.isEmpty ? null : links,
      speech: clips.isEmpty ? null : clips,
    );
  }
}

class _ParsedMessage {
  final String cleanText;
  final List<_NevaAction> actions;

  const _ParsedMessage({required this.cleanText, required this.actions});
}

_ParsedMessage _extractActions(String raw) {
  final actions = <_NevaAction>[];
  final reg = RegExp(r'\[action:([a-zA-Z0-9_\-]+)\|([^\]]+)\]');
  for (final m in reg.allMatches(raw)) {
    final type = m.group(1)?.toLowerCase().trim() ?? '';
    final label = m.group(2)?.trim() ?? '';
    if (type.isNotEmpty && label.isNotEmpty) {
      actions.add(_NevaAction(type: type, label: label));
    }
  }
  final clean = raw.replaceAll(reg, '').trim();
  return _ParsedMessage(cleanText: clean, actions: actions);
}

/// Renders Neva's replies with light Markdown so the chat looks polished
/// instead of showing raw `**` / `*` characters. Supports **bold**, *italic*,
/// `code`, bullet lists ("* ", "- ", "• "), numbered lists ("1. ") and strips
/// stray "#" headings — exactly the formatting Neva is prompted to produce.
class _NevaFormattedText extends StatelessWidget {
  final String text;
  final TextStyle baseStyle;

  const _NevaFormattedText(this.text, {required this.baseStyle});

  // Inline emphasis, longest markers first so **bold** wins over *italic*.
  static final RegExp _inlineRe = RegExp(
    r'(\*\*([^*]+)\*\*)|(__([^_]+)__)|(\*([^*]+)\*)|(`([^`]+)`)',
  );

  List<InlineSpan> _inline(String content) {
    final spans = <InlineSpan>[];
    var i = 0;
    for (final m in _inlineRe.allMatches(content)) {
      if (m.start > i) {
        spans.add(TextSpan(text: content.substring(i, m.start)));
      }
      if (m.group(2) != null || m.group(4) != null) {
        spans.add(
          TextSpan(
            text: m.group(2) ?? m.group(4),
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
        );
      } else if (m.group(6) != null) {
        spans.add(
          TextSpan(
            text: m.group(6),
            style: const TextStyle(fontStyle: FontStyle.italic),
          ),
        );
      } else {
        spans.add(
          TextSpan(
            text: m.group(8),
            style: TextStyle(
              fontFamily: 'monospace',
              fontSize: (baseStyle.fontSize ?? 15) - 1,
            ),
          ),
        );
      }
      i = m.end;
    }
    if (i < content.length) spans.add(TextSpan(text: content.substring(i)));
    return spans;
  }

  @override
  Widget build(BuildContext context) {
    final lines = text.replaceAll('\r\n', '\n').trim().split('\n');
    final bulletRe = RegExp(r'^\s*[-*•]\s+(.*)$');
    final numberRe = RegExp(r'^\s*(\d+)[.)]\s+(.*)$');
    final headingRe = RegExp(r'^\s*#{1,6}\s+(.*)$');
    final children = <Widget>[];

    for (final raw in lines) {
      final line = raw.trimRight();
      if (line.trim().isEmpty) {
        if (children.isNotEmpty) children.add(const SizedBox(height: 8));
        continue;
      }

      final heading = headingRe.firstMatch(line);
      if (heading != null) {
        children.add(
          Padding(
            padding: const EdgeInsets.only(bottom: 2),
            child: Text.rich(
              TextSpan(
                style: baseStyle.copyWith(
                  fontWeight: FontWeight.w800,
                  fontSize: (baseStyle.fontSize ?? 15) + 1,
                ),
                children: _inline(heading.group(1)!),
              ),
            ),
          ),
        );
        continue;
      }

      final bullet = bulletRe.firstMatch(line);
      if (bullet != null) {
        children.add(
          _row(
            marker: '•',
            markerStyle: baseStyle.copyWith(
              fontWeight: FontWeight.w900,
              color: AppColors.brandGreen,
            ),
            content: bullet.group(1)!,
          ),
        );
        continue;
      }

      final number = numberRe.firstMatch(line);
      if (number != null) {
        children.add(
          _row(
            marker: '${number.group(1)}.',
            markerStyle: baseStyle.copyWith(
              fontWeight: FontWeight.w800,
              color: AppColors.brandGreen,
            ),
            content: number.group(2)!,
          ),
        );
        continue;
      }

      children.add(
        Text.rich(TextSpan(style: baseStyle, children: _inline(line))),
      );
    }

    if (children.isEmpty) children.add(Text(text, style: baseStyle));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: children,
    );
  }

  Widget _row({
    required String marker,
    required TextStyle markerStyle,
    required String content,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1, left: 2, right: 8),
            child: Text(marker, style: markerStyle),
          ),
          Expanded(
            child: Text.rich(
              TextSpan(style: baseStyle, children: _inline(content)),
            ),
          ),
        ],
      ),
    );
  }
}

/// The numbered marker shared by a map pin and its place card below.
class _NevaPinBadge extends StatelessWidget {
  final int number;
  final double size;

  const _NevaPinBadge(this.number, {this.size = 24});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: AppColors.brandGreen,
        shape: BoxShape.circle,
        border: Border.all(color: Colors.white, width: 2),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.2),
            blurRadius: 4,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Text(
        '$number',
        style: TextStyle(
          color: Colors.white,
          fontSize: size * 0.45,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }
}

/// The places Neva found, pinned on a map under her reply, with the user's own
/// position as a blue dot (client request, 2026-10-01: "respond with map
/// integrated when asking help for location").
///
/// Inside the chat it does not pan or zoom, which would fight the list's
/// scrolling; a tap opens it full screen via [onExpand]. With [interactive]
/// it is that full-screen map, and tapping a pin calls [onPlaceTap].
class _NevaPlacesMap extends StatelessWidget {
  final List<AttractionEntity> places;
  final double? userLat;
  final double? userLng;
  final VoidCallback? onExpand;
  final void Function(AttractionEntity place)? onPlaceTap;
  final bool interactive;

  const _NevaPlacesMap({
    required this.places,
    this.userLat,
    this.userLng,
    this.onExpand,
    this.onPlaceTap,
    this.interactive = false,
  });

  /// Mapbox streets when the app has its token, else CARTO's free tiles: the
  /// same pair the manual-mode map uses.
  static String get _tileUrl {
    final token = ApiConstants.mapboxAccessToken;
    return token.isNotEmpty && token != 'YOUR_MAPBOX_ACCESS_TOKEN_HERE'
        ? ApiConstants.mapboxStreets
        : 'https://{s}.basemaps.cartocdn.com/rastertiles/voyager/{z}/{x}/{y}{r}.png';
  }

  @override
  Widget build(BuildContext context) {
    final pins = [for (final p in places) ll.LatLng(p.latitude, p.longitude)];
    final me = (userLat != null && userLng != null)
        ? ll.LatLng(userLat!, userLng!)
        : null;
    final everything = [...pins, if (me != null) me];

    final map = FlutterMap(
      options: MapOptions(
        initialCenter: everything.first,
        initialZoom: 15,
        // Every pin and the user in view, without zooming past street level
        // when they are all on one block.
        initialCameraFit: everything.length > 1
            ? CameraFit.coordinates(
                coordinates: everything,
                padding: const EdgeInsets.all(36),
                maxZoom: 17,
              )
            : null,
        interactionOptions: InteractionOptions(
          flags: interactive
              ? InteractiveFlag.all & ~InteractiveFlag.rotate
              : InteractiveFlag.none,
        ),
      ),
      children: [
        TileLayer(
          urlTemplate: _tileUrl,
          subdomains: const ['a', 'b', 'c', 'd'],
          maxZoom: 19,
          userAgentPackageName: 'com.nexaround.app',
        ),
        MarkerLayer(
          markers: [
            if (me != null)
              Marker(
                point: me,
                width: 20,
                height: 20,
                child: Container(
                  decoration: BoxDecoration(
                    color: Colors.blueAccent,
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white, width: 3),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.blueAccent.withValues(alpha: 0.35),
                        blurRadius: 8,
                        spreadRadius: 2,
                      ),
                    ],
                  ),
                ),
              ),
            // Last pin first, so pin 1 (the nearest) is drawn on top.
            for (var i = pins.length - 1; i >= 0; i--)
              Marker(
                point: pins[i],
                width: 30,
                height: 30,
                child: GestureDetector(
                  onTap: onPlaceTap == null ? null : () => onPlaceTap!(places[i]),
                  child: _NevaPinBadge(i + 1, size: 28),
                ),
              ),
          ],
        ),
      ],
    );

    if (interactive) return map;

    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: SizedBox(
        height: 180,
        width: double.infinity,
        child: Stack(
          children: [
            map,
            Positioned.fill(
              child: Material(
                color: Colors.transparent,
                child: InkWell(onTap: onExpand),
              ),
            ),
            Positioned(
              right: 8,
              bottom: 8,
              child: IgnorePointer(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(20),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.12),
                        blurRadius: 6,
                      ),
                    ],
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.open_in_full_rounded, size: 12, color: Colors.black87),
                      SizedBox(width: 4),
                      Text(
                        'Open map',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: Colors.black87,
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
    );
  }
}

/// [_NevaPlacesMap] full screen: pan and zoom, tap a pin for directions.
class _NevaPlacesMapPage extends StatelessWidget {
  final String title;
  final List<AttractionEntity> places;
  final double? userLat;
  final double? userLng;
  final void Function(AttractionEntity place) onPlaceTap;

  const _NevaPlacesMapPage({
    required this.title,
    required this.places,
    required this.onPlaceTap,
    this.userLat,
    this.userLng,
  });

  @override
  Widget build(BuildContext context) {
    final heading = title.isEmpty
        ? title
        : '${title[0].toUpperCase()}${title.substring(1)}';
    return Scaffold(
      appBar: AppBar(
        title: Text(heading),
        backgroundColor: Colors.white,
        foregroundColor: Colors.black87,
        elevation: 0,
      ),
      body: _NevaPlacesMap(
        places: places,
        userLat: userLat,
        userLng: userLng,
        onPlaceTap: onPlaceTap,
        interactive: true,
      ),
    );
  }
}
