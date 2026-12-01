import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:nexaround_app/core/services/home_popups.dart';
import 'package:nexaround_app/features/nearbuzz/data/nearbuzz_service.dart';
import 'package:nexaround_app/features/nearbuzz/presentation/nearbuzz_page.dart';

/// The NearBuzz pop-up on Home: up to three new events and food offers near
/// the explorer, with "See all" (client, 2026-12-01: "pop ups when user comes
/// back to the app").
///
/// It comes up a few seconds after the app opens, and again when the explorer
/// comes back after [awayBefore] or more — only while Home is what they see,
/// only when something is new since the last pop-up, at most
/// NearbuzzService.popUpsPerDay times a day, and never on top of (or right
/// after) the survey pop-up (HomePopups).
class NearbuzzHomeCard extends StatefulWidget {
  const NearbuzzHomeCard({super.key});

  /// True while the card is up, so the Tell us button can step aside.
  static final visible = ValueNotifier<bool>(false);

  static const awayBefore = Duration(hours: 2);

  @override
  State<NearbuzzHomeCard> createState() => _NearbuzzHomeCardState();
}

class _NearbuzzHomeCardState extends State<NearbuzzHomeCard> with WidgetsBindingObserver {
  static const _afterOpen = Duration(seconds: 4);
  static const _retry = Duration(seconds: 15);
  static const _maxTries = 8;

  /// One launch check per app run, whichever Home widget does it.
  static bool _launchChecked = false;

  Timer? _timer;
  DateTime? _awayAt;
  int _tries = 0;
  bool _checking = false;
  NearbuzzResult? _result;
  List<NearbuzzItem> _items = const [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (!_launchChecked) {
      _launchChecked = true;
      _schedule(_afterOpen, force: false);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    // Not set here: changing it while the tree is being torn down would
    // rebuild the Tell us button mid-dispose.
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      _awayAt ??= DateTime.now();
    } else if (state == AppLifecycleState.resumed) {
      final away = _awayAt;
      _awayAt = null;
      if (away != null && DateTime.now().difference(away) >= NearbuzzHomeCard.awayBefore) {
        _tries = 0;
        _schedule(const Duration(seconds: 3), force: true);
      }
    }
  }

  void _schedule(Duration after, {required bool force}) {
    _timer?.cancel();
    _timer = Timer(after, () => _check(force: force));
  }

  /// Home is really what the explorer sees: its tab is on (TickerMode), no
  /// page is open on top of it, and the app is in front.
  bool get _onScreen =>
      mounted &&
      TickerMode.of(context) &&
      (ModalRoute.of(context)?.isCurrent ?? false) &&
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;

  Future<void> _check({required bool force}) async {
    if (!mounted || _checking || _items.isNotEmpty) return;
    if (!_onScreen || HomePopups.busy) {
      if (++_tries < _maxTries) _schedule(_retry, force: force);
      return;
    }
    _checking = true;
    try {
      if (!await NearbuzzService.mayPopUp()) return;
      final r = await NearbuzzService.load(force: force);
      if (r == null || r.off || r.isEmpty || !mounted) return;
      final fresh = await NearbuzzService.unseen(r);
      if (fresh.isEmpty || !mounted) return;
      if (!_onScreen || HomePopups.busy) {
        if (++_tries < _maxTries) _schedule(_retry, force: false);
        return;
      }
      HomePopups.note();
      await NearbuzzService.notePopUp();
      await NearbuzzService.markShown(r);
      if (!mounted) return;
      setState(() {
        _result = r;
        _items = fresh.take(3).toList();
      });
      NearbuzzHomeCard.visible.value = true;
    } finally {
      _checking = false;
    }
  }

  void _close() {
    setState(() => _items = const []);
    NearbuzzHomeCard.visible.value = false;
  }

  Future<void> _seeAll() async {
    _close();
    await openNearbuzzPage(context);
  }

  @override
  Widget build(BuildContext context) {
    if (_items.isEmpty) return const SizedBox.shrink();
    final r = _result;
    final total = (r?.events.length ?? 0) + (r?.offers.length ?? 0);
    return Material(
      color: Colors.transparent,
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
        decoration: BoxDecoration(
          color: const Color(0xFFF1F7F7),
          borderRadius: BorderRadius.circular(22),
          boxShadow: const [BoxShadow(color: Color(0x33000000), blurRadius: 24, offset: Offset(0, 10))],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(color: const Color(0xFF00797B), borderRadius: BorderRadius.circular(10)),
                child: const Icon(Icons.bolt_rounded, color: Colors.white, size: 18),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Text('NearBuzz', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15, color: Color(0xFF0F172A))),
                  Text(
                    r?.place != null ? 'Happening near ${r!.place} this week' : 'Happening near you this week',
                    style: const TextStyle(fontSize: 12, color: Color(0xFF64748B), fontWeight: FontWeight.w500),
                  ),
                ]),
              ),
              IconButton(
                onPressed: _close,
                icon: const Icon(Icons.close_rounded, color: Color(0xFF64748B)),
                visualDensity: VisualDensity.compact,
                tooltip: 'Close',
              ),
            ]),
            const SizedBox(height: 6),
            ..._items.map((i) => Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: NearbuzzCard(
                    item: i,
                    compact: true,
                    onTap: () {
                      _close();
                      showNearbuzzDetails(context, i);
                    },
                  ),
                )),
            const SizedBox(height: 2),
            SizedBox(
              height: 42,
              child: FilledButton(
                onPressed: _seeAll,
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF00797B),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  textStyle: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                ),
                child: Text(total > _items.length ? 'See all $total' : 'See all'),
              ),
            ),
          ],
        ),
      ),
    ).animate().fadeIn(duration: 250.ms).slideY(begin: 0.25, end: 0, curve: Curves.easeOutCubic);
  }
}
