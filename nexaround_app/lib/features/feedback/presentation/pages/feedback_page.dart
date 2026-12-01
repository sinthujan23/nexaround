import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:nexaround_app/features/feedback/data/feedback_service.dart';
import 'package:nexaround_app/features/feedback/feedback_constants.dart';
import 'package:nexaround_app/features/feedback/presentation/widgets/feedback_ui.dart';
import 'package:nexaround_app/features/travel_stories/presentation/widgets/official_story_widgets.dart';

/// Opens the chat with the NexARound team ("Tell us what you want"). The
/// chat keeps the explorer's earlier messages and the team's replies, so it is
/// also where a reply notification lands.
///
/// [source] says where it was opened from (tell_us, profile, my_feedback,
/// odyssey, city_guides, walking_challenge). [type] picks what the next
/// message is about; [feature], [refId] and [refLabel] are set when it follows
/// a "Not great" rating.
Future<void> openFeedbackPage(
  BuildContext context, {
  String? type,
  required String source,
  String? feature,
  String? refId,
  String? refLabel,
}) {
  return Navigator.of(context).push(MaterialPageRoute(
    builder: (_) => FeedbackPage(
      initialType: type,
      source: source,
      feature: feature,
      refId: refId,
      refLabel: refLabel,
    ),
  ));
}

/// The chat with the NexARound team (2026-11-30 redesign, replacing the form
/// and the separate My feedback page).
class FeedbackPage extends StatefulWidget {
  const FeedbackPage({
    super.key,
    this.initialType,
    required this.source,
    this.feature,
    this.refId,
    this.refLabel,
  });

  final String? initialType;
  final String source;
  final String? feature;
  final String? refId;
  final String? refLabel;

  @override
  State<FeedbackPage> createState() => _FeedbackPageState();
}

class _Shot {
  _Shot(this.path);
  final String path;
  String? name; // set once uploaded
  bool failed = false;
}

class _FeedbackPageState extends State<FeedbackPage> {
  static const _maxShots = 3;
  static const _maxLength = 5000;

  /// The four quick choices under the greeting; typing without one is "other".
  static const _quickTypes = ['suggestion', 'improvement', 'problem', 'love'];

  final _service = FeedbackService();
  final _text = TextEditingController();
  final _focus = FocusNode();
  final _scroll = ScrollController();
  final List<_Shot> _shots = [];

  /// Earlier messages, oldest first.
  List<MyFeedbackItem>? _history;
  bool _historyFailed = false;

  /// What the next message is about (null: not picked yet).
  late String? _type = widget.initialType;

  /// A message went out in this visit: thank the explorer, then offer more.
  bool _justSent = false;
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    _text.addListener(() => setState(() {}));
    _focus.addListener(() => setState(() {}));
    _showSaved();
    _loadHistory();
  }

  /// The messages saved on the phone last time, shown at once while the
  /// fresh list loads (no spinner: the greeting is already there).
  Future<void> _showSaved() async {
    final saved = await FeedbackService.cachedMine();
    if (!mounted || saved == null || _history != null) return;
    setState(() => _history = saved.reversed.toList());
    _toBottom();
  }

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _loadHistory() async {
    try {
      final items = await _service.mine();
      if (!mounted) return;
      setState(() {
        _history = items.reversed.toList();
        _historyFailed = false;
      });
      // The team's replies are now seen: the Tell us menu drops its "1 new".
      FeedbackService.markRepliesSeen();
      _toBottom();
    } catch (_) {
      if (mounted) setState(() => _historyFailed = true);
    }
  }

  void _toBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(_scroll.position.maxScrollExtent,
            duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
      }
    });
  }

  bool get _uploading => _shots.any((s) => s.name == null && !s.failed);
  bool get _canSend => _text.text.trim().length >= 2 && !_sending && !_uploading;

  void _pickType(String key) {
    setState(() {
      _type = key;
      _justSent = false;
    });
    _focus.requestFocus();
    _toBottom();
  }

  Future<void> _addShot() async {
    if (_shots.length >= _maxShots) return;
    XFile? picked;
    try {
      picked = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 1800, maxHeight: 1800, imageQuality: 85);
    } catch (_) {
      _say('Could not open your photos.');
      return;
    }
    if (picked == null || !mounted) return;
    final shot = _Shot(picked.path);
    setState(() => _shots.add(shot));
    try {
      shot.name = await _service.uploadScreenshot(picked.path);
    } catch (e) {
      shot.failed = true;
      _say(FeedbackService.errorText(e, 'That picture could not be added.'));
    }
    if (mounted) setState(() {});
  }

  Future<void> _send() async {
    if (!_canSend) return;
    setState(() => _sending = true);
    try {
      await _service.send(
        type: _type ?? 'other',
        text: _text.text.trim(),
        screenshots: [for (final s in _shots) if (s.name != null) s.name!],
        // In a chat the team can always answer: in the app, by push and by email.
        canReply: true,
        sourceScreen: widget.source,
        feature: widget.feature,
        refId: widget.refId,
        refLabel: widget.refLabel,
      );
      if (!mounted) return;
      _text.clear();
      setState(() {
        _shots.clear();
        _type = null;
        _justSent = true;
      });
      await _loadHistory();
    } catch (e) {
      _say(FeedbackService.errorText(e, 'Your message could not be sent. Please try again.'));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  void _say(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            _header(),
            Expanded(
              child: GestureDetector(
                onTap: () => FocusScope.of(context).unfocus(),
                child: ListView(
                  controller: _scroll,
                  keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: const EdgeInsets.fromLTRB(14, 6, 14, 16),
                  children: [..._historyWidgets(), ..._conversationEnd()],
                ),
              ),
            ),
            _composer(),
          ],
        ),
      ),
    );
  }

  // ── Header: our logo, "NexARound team" and the blue verified tick ───────

  Widget _header() {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 6, 16, 10),
      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: Color(0xFFEEF2F1)))),
      child: Row(children: [
        FeedbackCircleButton(icon: Icons.arrow_back_ios_new_rounded, label: 'Back', onTap: () => Navigator.pop(context)),
        const SizedBox(width: 10),
        Container(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: const Color(0xFFE6ECEB)),
          ),
          child: const OfficialAvatar(radius: 20),
        ),
        const SizedBox(width: 10),
        const Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              OfficialName(
                name: 'NexARound team',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: FeedbackUi.ink),
              ),
              SizedBox(height: 1),
              Text('We read every message',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12.5, color: FeedbackUi.sub)),
            ],
          ),
        ),
      ]),
    );
  }

  // ── Earlier messages and the team's replies ──────────────────────────────

  static String _day(DateTime d) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(d.year, d.month, d.day);
    final diff = today.difference(day).inDays;
    if (diff == 0) return 'Today';
    if (diff == 1) return 'Yesterday';
    return DateFormat(d.year == now.year ? 'd MMM' : 'd MMM yyyy').format(d);
  }

  static (String, IconData?, Color) _status(String s) => switch (s) {
        'seen' => ('Seen', Icons.done_all_rounded, FeedbackVocab.teal),
        'planned' => ('Planned', Icons.event_available_rounded, const Color(0xFF2563EB)),
        'done' => ('Done', Icons.check_circle_rounded, FeedbackVocab.teal),
        'replied' => ('Replied', Icons.done_all_rounded, FeedbackVocab.teal),
        'closed' => ('Closed', null, FeedbackUi.mute),
        _ => ('Sent', Icons.done_rounded, FeedbackUi.mute),
      };

  List<Widget> _historyWidgets() {
    if (_historyFailed && _history == null) {
      return [
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Center(
            child: TextButton.icon(
              onPressed: _loadHistory,
              icon: const Icon(Icons.refresh_rounded, size: 18, color: FeedbackVocab.teal),
              label: const Text('Couldn\'t load earlier messages. Try again',
                  style: TextStyle(color: FeedbackVocab.teal, fontWeight: FontWeight.w600)),
            ),
          ),
        ),
      ];
    }
    // Still loading: show nothing here; the greeting below is already usable.
    if (_history == null) return const [];
    final out = <Widget>[];
    String? lastDay;
    for (final m in _history!) {
      final at = m.createdAt?.toLocal();
      final day = at == null ? null : _day(at);
      if (day != null && day != lastDay) {
        out.add(_Separator(day));
        lastDay = day;
      }
      out.add(_MyMessage(item: m, time: at, status: _status(m.status)));
      for (final (i, r) in m.replies.indexed) {
        out.add(_TeamBubble(text: r.text, showName: i == 0, time: r.at?.toLocal()));
      }
    }
    return out;
  }

  // ── The end of the conversation: greeting, choices, thanks ──────────────

  String _prompt(String type) => switch (type) {
        'suggestion' => 'Nice! What would you like to see in NexARound?',
        'improvement' => 'What could work better, and where in the app?',
        'problem' => 'Sorry about that! What went wrong, and where in the app? A screenshot helps a lot.',
        'love' => 'Love to hear it! What do you enjoy most?',
        _ => 'Go ahead, we\'re listening.',
      };

  List<Widget> _conversationEnd() {
    final today = _history != null && _history!.isNotEmpty && _history!.last.createdAt != null &&
        _day(_history!.last.createdAt!.toLocal()) == 'Today';
    final out = <Widget>[if (!today) const _Separator('Today')];

    if (_justSent) {
      out.add(const _TeamBubble(text: 'Got it, thank you! It went straight to our team. We\'ll reply here.', faint: true));
    }
    if (widget.refLabel != null && !_justSent) {
      // Came from a "Not great" rating.
      out.add(_TeamBubble(text: 'Sorry it wasn\'t great. What went wrong with “${widget.refLabel}”?'));
      return out;
    }
    final type = _type;
    if (type == null) {
      out.add(_TeamBubble(
        text: _justSent ? 'Anything else? Pick one, or just type.' : 'Hi there! What\'s on your mind? Pick one, or just type.',
        showName: !_justSent,
      ));
      out.add(Padding(
        padding: const EdgeInsets.only(top: 4, bottom: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final k in _quickTypes)
              Padding(padding: const EdgeInsets.only(top: 7), child: _QuickChoice(kind: FeedbackVocab.type(k), onTap: () => _pickType(k))),
          ],
        ),
      ));
      return out;
    }
    // A type picked: it shows as the explorer's choice (tap to change), then
    // the team's question for it.
    out.add(Align(
      alignment: Alignment.centerRight,
      child: Padding(
        padding: const EdgeInsets.only(top: 6),
        child: _TypePill(kind: FeedbackVocab.type(type), onTap: () => setState(() => _type = null), big: true),
      ),
    ));
    out.add(_TeamBubble(text: _prompt(type)));
    return out;
  }

  // ── Composer: screenshots, the message box and Send ──────────────────────

  Widget _composer() {
    final focused = _focus.hasFocus;
    return Container(
      padding: EdgeInsets.fromLTRB(12, 8, 12, 8 + MediaQuery.paddingOf(context).bottom),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: Color(0xFFEEF2F1))),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.refLabel != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8, left: 2),
              child: Row(children: [
                const Icon(Icons.link_rounded, size: 16, color: FeedbackVocab.teal),
                const SizedBox(width: 6),
                Expanded(
                  child: Text('About: ${widget.refLabel}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: FeedbackVocab.tealDark)),
                ),
              ]),
            ),
          if (_shots.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 6, 4, 10),
              child: Row(children: [for (final s in _shots) ...[_thumb(s), const SizedBox(width: 12)]]),
            ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              _RoundButton(
                icon: Icons.add_photo_alternate_rounded,
                label: 'Add a screenshot',
                background: FeedbackUi.bg,
                color: _shots.length < _maxShots ? FeedbackVocab.teal : FeedbackUi.mute,
                onTap: _shots.length < _maxShots ? _addShot : null,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: GestureDetector(
                  onTap: _focus.requestFocus,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(22),
                      border: Border.all(color: focused ? FeedbackVocab.teal : FeedbackUi.line, width: 1.5),
                    ),
                    child: TextField(
                      controller: _text,
                      focusNode: _focus,
                      minLines: 1,
                      maxLines: 5,
                      maxLength: _maxLength,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: FeedbackUi.plainInput('Type a message…'),
                      style: const TextStyle(fontSize: 15, height: 1.35, color: FeedbackUi.ink),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              _sending
                  ? const SizedBox(
                      width: 46,
                      height: 46,
                      child: Padding(
                        padding: EdgeInsets.all(12),
                        child: CircularProgressIndicator(strokeWidth: 2.4, color: FeedbackVocab.teal),
                      ),
                    )
                  : _RoundButton(
                      icon: Icons.send_rounded,
                      label: 'Send',
                      gradient: _canSend ? FeedbackUi.gradient : null,
                      background: const Color(0xFFE3EAE9),
                      color: Colors.white,
                      onTap: _canSend ? _send : null,
                    ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _thumb(_Shot s) {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: SizedBox(
            width: 54,
            height: 54,
            child: Stack(fit: StackFit.expand, children: [
              Image.file(File(s.path), fit: BoxFit.cover),
              if (s.name == null && !s.failed)
                Container(
                  color: Colors.black38,
                  child: const Center(
                    child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)),
                  ),
                ),
              if (s.failed) Container(color: Colors.black45, child: const Icon(Icons.error_outline_rounded, color: Colors.white)),
            ]),
          ),
        ),
        Positioned(
          top: -6,
          right: -6,
          child: Semantics(
            button: true,
            label: 'Remove picture',
            child: GestureDetector(
              onTap: () => setState(() => _shots.remove(s)),
              child: Container(
                width: 22,
                height: 22,
                decoration: BoxDecoration(
                  color: FeedbackUi.ink,
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white, width: 2),
                ),
                child: const Icon(Icons.close_rounded, size: 13, color: Colors.white),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

// ── Pieces of the chat ─────────────────────────────────────────────────────

class _Separator extends StatelessWidget {
  const _Separator(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 14, bottom: 8),
      child: Center(child: Text(text, style: const TextStyle(fontSize: 12, color: FeedbackUi.mute))),
    );
  }
}

/// The team's bubble on the left; [showName] puts "NexARound team ✓" over it.
class _TeamBubble extends StatelessWidget {
  const _TeamBubble({required this.text, this.showName = false, this.time, this.faint = false});
  final String text;
  final bool showName;
  final DateTime? time;
  final bool faint;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 8, right: 56),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (showName)
            const Padding(
              padding: EdgeInsets.only(left: 4, bottom: 4),
              child: OfficialName(
                name: 'NexARound team',
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: FeedbackUi.ink),
              ),
            ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: const BoxDecoration(
              color: FeedbackUi.bg,
              borderRadius: BorderRadius.only(
                topLeft: Radius.circular(18),
                topRight: Radius.circular(18),
                bottomRight: Radius.circular(18),
                bottomLeft: Radius.circular(6),
              ),
            ),
            child: Text(text,
                style: TextStyle(fontSize: faint ? 13.8 : 14.8, height: 1.4, color: faint ? FeedbackUi.sub : FeedbackUi.ink)),
          ),
          if (time != null)
            Padding(
              padding: const EdgeInsets.only(left: 4, top: 3),
              child: Text(DateFormat('d MMM · HH:mm').format(time!),
                  style: const TextStyle(fontSize: 11.5, color: FeedbackUi.mute)),
            ),
        ],
      ),
    );
  }
}

/// One of the explorer's earlier messages, on the right, with its type above
/// and its time and status ("Seen", "Planned"…) below.
class _MyMessage extends StatelessWidget {
  const _MyMessage({required this.item, required this.time, required this.status});
  final MyFeedbackItem item;
  final DateTime? time;
  final (String, IconData?, Color) status;

  @override
  Widget build(BuildContext context) {
    final (label, icon, color) = status;
    return Padding(
      padding: const EdgeInsets.only(top: 8, left: 56),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          _TypePill(kind: FeedbackVocab.type(item.type)),
          const SizedBox(height: 4),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: const BoxDecoration(
              gradient: LinearGradient(colors: [FeedbackVocab.tealDark, FeedbackVocab.teal]),
              borderRadius: BorderRadius.only(
                topLeft: Radius.circular(18),
                topRight: Radius.circular(18),
                bottomLeft: Radius.circular(18),
                bottomRight: Radius.circular(6),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(item.text, style: const TextStyle(fontSize: 14.8, height: 1.4, color: Colors.white)),
                if (item.screenshots > 0) ...[
                  const SizedBox(height: 6),
                  Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(Icons.image_rounded, size: 15, color: Colors.white.withValues(alpha: 0.85)),
                    const SizedBox(width: 4),
                    Text('${item.screenshots} screenshot${item.screenshots == 1 ? '' : 's'}',
                        style: TextStyle(fontSize: 12.5, color: Colors.white.withValues(alpha: 0.85))),
                  ]),
                ],
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 4, top: 3),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (time != null)
                Text('${DateFormat('HH:mm').format(time!)} · ', style: const TextStyle(fontSize: 11.5, color: FeedbackUi.mute)),
              Text(label, style: TextStyle(fontSize: 11.5, color: color, fontWeight: FontWeight.w600)),
              if (icon != null) ...[const SizedBox(width: 3), Icon(icon, size: 14, color: color)],
            ]),
          ),
        ],
      ),
    );
  }
}

/// A message type as a small coloured pill; [big] for the explorer's pick in
/// the conversation (tap to change it).
class _TypePill extends StatelessWidget {
  const _TypePill({required this.kind, this.onTap, this.big = false});
  final FeedbackKind kind;
  final VoidCallback? onTap;
  final bool big;

  @override
  Widget build(BuildContext context) {
    final dark = Color.lerp(kind.color, Colors.black, 0.35);
    final pill = Container(
      padding: EdgeInsets.fromLTRB(big ? 5 : 3, big ? 5 : 2, big ? 12 : 8, big ? 5 : 2),
      decoration: BoxDecoration(color: kind.color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(99)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Container(
          width: big ? 26 : 16,
          height: big ? 26 : 16,
          decoration: BoxDecoration(color: kind.color, shape: BoxShape.circle),
          child: Icon(kind.icon, size: big ? 15 : 10, color: Colors.white),
        ),
        SizedBox(width: big ? 7 : 4),
        Text(kind.label, style: TextStyle(fontSize: big ? 14.5 : 11.5, fontWeight: FontWeight.w700, color: dark)),
        if (onTap != null) ...[
          const SizedBox(width: 4),
          Icon(Icons.edit_rounded, size: 14, color: dark),
        ],
      ]),
    );
    if (onTap == null) return pill;
    return Semantics(button: true, label: '${kind.label}. Change', child: GestureDetector(onTap: onTap, child: pill));
  }
}

/// A quick-reply bubble under the greeting.
class _QuickChoice extends StatelessWidget {
  const _QuickChoice({required this.kind, required this.onTap});
  final FeedbackKind kind;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.fromLTRB(5, 5, 14, 5),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(99),
            border: Border.all(color: FeedbackUi.line, width: 1.5),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Container(
              width: 28,
              height: 28,
              decoration: BoxDecoration(color: kind.color, shape: BoxShape.circle),
              child: Icon(kind.icon, size: 16, color: Colors.white),
            ),
            const SizedBox(width: 8),
            Text(kind.label, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: FeedbackUi.ink)),
          ]),
        ),
      ),
    );
  }
}

/// The round screenshot and Send buttons beside the message box.
class _RoundButton extends StatelessWidget {
  const _RoundButton({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
    this.background,
    this.gradient,
  });

  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback? onTap;
  final Color? background;
  final Gradient? gradient;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      enabled: onTap != null,
      label: label,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          width: 46,
          height: 46,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: gradient == null ? background : null,
            gradient: gradient,
          ),
          child: Icon(icon, size: 22, color: color),
        ),
      ),
    );
  }
}
