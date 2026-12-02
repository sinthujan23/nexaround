import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:nexaround_app/core/services/home_popups.dart';
import 'package:nexaround_app/features/nearbuzz/data/nearbuzz_service.dart';
import 'package:nexaround_app/features/nearbuzz/presentation/nearbuzz_details_page.dart';
import 'package:nexaround_app/features/nearbuzz/presentation/nearbuzz_format.dart';
import 'package:nexaround_app/features/nearbuzz/presentation/nearbuzz_page.dart';
import 'package:nexaround_app/features/nearbuzz/presentation/nearbuzz_widgets.dart';

/// The NearBuzz pop-up on Home, "Bottom sheet" (P1, picked 2026-12-02): a
/// sheet slides up with a pulsing dot, "Happening near you · <place>", a row
/// of small photo cards and See all. Swipe down, tap outside or × closes it;
/// Home stays visible above it. (Client, 2026-12-01: "pop ups when user
/// comes back to the app".)
///
/// It comes up a few seconds after the app opens, and again when the explorer
/// comes back after [awayBefore] or more — only while Home is what they see,
/// only when something is new since the last pop-up, at most
/// NearbuzzService.popUpsPerDay times a day, and never on top of (or right
/// after) the survey pop-up (HomePopups). The widget itself draws nothing:
/// Home keeps it mounted for its timers, and the sheet is a modal route.
class NearbuzzHomeCard extends StatefulWidget {
  const NearbuzzHomeCard({super.key});

  /// True while the sheet is up, so the Tell us button can step aside.
  static final visible = ValueNotifier<bool>(false);

  static const awayBefore = Duration(hours: 2);

  @override
  State<NearbuzzHomeCard> createState() => _NearbuzzHomeCardState();
}

class _NearbuzzHomeCardState extends State<NearbuzzHomeCard> with WidgetsBindingObserver {
  static const _afterOpen = Duration(seconds: 4);
  static const _retry = Duration(seconds: 15);
  static const _maxTries = 8;
  static const _maxCards = 6;

  /// One launch check per app run, whichever Home widget does it.
  static bool _launchChecked = false;

  Timer? _timer;
  DateTime? _awayAt;
  int _tries = 0;
  bool _checking = false;
  bool _showing = false;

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
      // Testers: every time they come back, however short the time away.
      final tester = NearbuzzService.latest.value?.tester ?? false;
      if (away != null && (tester || DateTime.now().difference(away) >= NearbuzzHomeCard.awayBefore)) {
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
    if (!mounted || _checking || _showing) return;
    if (!_onScreen || HomePopups.busy) {
      if (++_tries < _maxTries) _schedule(_retry, force: force);
      return;
    }
    _checking = true;
    try {
      var r = await NearbuzzService.load(force: force);
      // Testers: always the server's newest answer (the admin may have just
      // changed the test city), and no daily limit or "only new" rule.
      if (r != null && r.tester && !force) r = await NearbuzzService.load(force: true) ?? r;
      if (r == null || r.off || r.isEmpty || !mounted) return;
      if (!r.tester && !await NearbuzzService.mayPopUp()) return;
      final fresh = await NearbuzzService.unseen(r, all: r.tester);
      if (fresh.isEmpty || !mounted) return;
      if (!_onScreen || HomePopups.busy) {
        if (++_tries < _maxTries) _schedule(_retry, force: false);
        return;
      }
      HomePopups.note();
      await NearbuzzService.notePopUp();
      await NearbuzzService.markShown(r);
      if (!mounted) return;
      unawaited(_showSheet(r, fresh.take(_maxCards).toList()));
    } finally {
      _checking = false;
    }
  }

  Future<void> _showSheet(NearbuzzResult r, List<NearbuzzItem> items) async {
    _showing = true;
    NearbuzzHomeCard.visible.value = true;
    // What the explorer tapped inside the sheet, opened once it has closed.
    NearbuzzItem? picked;
    var seeAll = false;
    await showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      // The sheet draws its own handle; the theme's would make two.
      showDragHandle: false,
      backgroundColor: Colors.white,
      barrierColor: Colors.black.withValues(alpha: 0.3),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      builder: (sheet) => _NearbuzzSheet(
        result: r,
        items: items,
        onOpen: (i) {
          picked = i;
          Navigator.of(sheet).pop();
        },
        onSeeAll: () {
          seeAll = true;
          Navigator.of(sheet).pop();
        },
      ),
    );
    _showing = false;
    NearbuzzHomeCard.visible.value = false;
    if (!mounted) return;
    if (picked != null) {
      unawaited(openNearbuzzDetails(context, picked!));
    } else if (seeAll) {
      unawaited(openNearbuzzPage(context));
    }
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

class _NearbuzzSheet extends StatelessWidget {
  const _NearbuzzSheet({required this.result, required this.items, required this.onOpen, required this.onSeeAll});

  final NearbuzzResult result;
  final List<NearbuzzItem> items;
  final ValueChanged<NearbuzzItem> onOpen;
  final VoidCallback onSeeAll;

  @override
  Widget build(BuildContext context) {
    final total = result.events.length + result.offers.length;
    final place = result.place;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.only(top: 10, bottom: 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Center(
            child: Container(
              width: 40,
              height: 5,
              decoration: BoxDecoration(color: const Color(0xFFCBD5E1), borderRadius: BorderRadius.circular(3)),
            ),
          ),
          const SizedBox(height: 12),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 8, 0),
            child: Row(children: [
              const _LiveDot(),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Text('Happening near you',
                      style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: NB.ink)),
                  Text(place != null ? '$place · this week' : 'This week',
                      style: const TextStyle(fontSize: 12.5, color: NB.muted)),
                ]),
              ),
              IconButton(
                onPressed: () => Navigator.of(context).maybePop(),
                icon: const Icon(Icons.close_rounded, color: Color(0xFF94A3B8)),
                tooltip: 'Close',
              ),
            ]),
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 172,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 20),
              itemCount: items.length,
              separatorBuilder: (_, __) => const SizedBox(width: 10),
              itemBuilder: (_, n) => _MiniCard(item: items[n], onTap: () => onOpen(items[n]))
                  .animate()
                  .fadeIn(delay: (80 * n).ms, duration: 260.ms)
                  .slideX(begin: 0.15, end: 0, curve: Curves.easeOutCubic),
            ),
          ),
          const SizedBox(height: 16),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: SizedBox(
              height: 52,
              child: FilledButton(
                onPressed: onSeeAll,
                style: FilledButton.styleFrom(
                  backgroundColor: NB.teal,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                  textStyle: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                ),
                child: Text(total > 1 ? 'See all $total' : 'See all'),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}

/// A small photo card: date badge (events) or deal sticker (offers), the
/// name under it.
class _MiniCard extends StatelessWidget {
  const _MiniCard({required this.item, required this.onTap});

  final NearbuzzItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final i = item;
    final (big, small) = NearbuzzFormat.couponWords(i);
    return GestureDetector(
      onTap: onTap,
      child: SizedBox(
        width: 118,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(
            height: 140,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: Stack(fit: StackFit.expand, children: [
                NearbuzzPhoto(item: i, iconSize: 30),
                Positioned(
                  top: 8,
                  left: 8,
                  child: i.isEvent
                      ? NearbuzzDateBadge(date: i.nextDate ?? i.startDate, small: true)
                      : Container(
                          padding: const EdgeInsets.fromLTRB(7, 4, 7, 4),
                          decoration: BoxDecoration(color: NB.sticker, borderRadius: BorderRadius.circular(10)),
                          child: Text(small.isEmpty ? big : '$big $small',
                              style: const TextStyle(
                                  color: Colors.white, fontSize: 11, fontWeight: FontWeight.w800)),
                        ),
                ),
              ]),
            ),
          ),
          const SizedBox(height: 6),
          Text(i.isEvent ? i.title : NearbuzzFormat.offerName(i),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: NB.ink)),
        ]),
      ),
    );
  }
}

/// The teal "live" dot with a ring that keeps pulsing out.
class _LiveDot extends StatelessWidget {
  const _LiveDot();

  @override
  Widget build(BuildContext context) => SizedBox(
        width: 22,
        height: 22,
        child: Stack(alignment: Alignment.center, children: [
          Container(
            width: 10,
            height: 10,
            decoration: const BoxDecoration(color: NB.teal, shape: BoxShape.circle),
          )
              .animate(onPlay: (c) => c.repeat())
              .custom(
                duration: 1400.ms,
                builder: (_, v, child) => Stack(alignment: Alignment.center, children: [
                  Container(
                    width: 10 + 12 * v,
                    height: 10 + 12 * v,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: NB.teal.withValues(alpha: 0.35 * (1 - v)),
                    ),
                  ),
                  child,
                ]),
              ),
        ]),
      );
}
