import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:nexaround_app/core/services/home_popups.dart';
import 'package:nexaround_app/features/nearbuzz/data/nearbuzz_service.dart';
import 'package:nexaround_app/features/nearbuzz/presentation/nearbuzz_details_page.dart';
import 'package:nexaround_app/features/nearbuzz/presentation/nearbuzz_format.dart';
import 'package:nexaround_app/features/nearbuzz/presentation/nearbuzz_page.dart';
import 'package:nexaround_app/features/nearbuzz/presentation/nearbuzz_widgets.dart';

/// The NearBuzz pop-up on Home: up to three new events and food offers near
/// the explorer as one big photo card to swipe through over a dimmed Home,
/// with Later / See all (client, 2026-12-01: "pop ups when user comes back to
/// the app"; "Magazine" look, idea B, picked 2026-12-02). Home places it
/// with Positioned.fill; while nothing shows it is an empty box that lets
/// every tap through.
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
  final _pages = PageController();
  int _page = 0;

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
    _pages.dispose();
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
        _page = 0;
      });
      if (_pages.hasClients) _pages.jumpToPage(0);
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
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _close();
      },
      child: Stack(children: [
        Positioned.fill(
          child: GestureDetector(
            onTap: _close,
            child: ColoredBox(color: Colors.black.withValues(alpha: 0.6)),
          ).animate().fadeIn(duration: 200.ms),
        ),
        Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 26),
            child: LayoutBuilder(builder: (context, c) {
              // 420 tall on most phones, less on short ones.
              final cardH = (c.maxHeight - 150).clamp(260.0, 420.0);
              return Column(mainAxisSize: MainAxisSize.min, children: [
                SizedBox(
                  height: cardH + 14,
                  child: Stack(clipBehavior: Clip.none, children: [
                    if (_items.length > 2) _behind(18, 0, 0.55),
                    if (_items.length > 1) _behind(9, 7, 0.8),
                    Positioned.fill(
                      top: 14,
                      child: PageView.builder(
                        controller: _pages,
                        itemCount: _items.length,
                        onPageChanged: (n) => setState(() => _page = n),
                        itemBuilder: (_, n) => _card(_items[n]),
                      ),
                    ),
                  ]),
                ),
                if (_items.length > 1)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: List.generate(_items.length, (n) => AnimatedContainer(
                            duration: const Duration(milliseconds: 200),
                            margin: const EdgeInsets.symmetric(horizontal: 2.5),
                            width: n == _page ? 20 : 7,
                            height: 7,
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: n == _page ? 1 : 0.5),
                              borderRadius: BorderRadius.circular(4),
                            ),
                          )),
                    ),
                  ),
                const SizedBox(height: 14),
                Row(children: [
                  Expanded(
                    flex: 5,
                    child: SizedBox(
                      height: 52,
                      child: FilledButton(
                        onPressed: _close,
                        style: FilledButton.styleFrom(
                          backgroundColor: Colors.white.withValues(alpha: 0.95),
                          foregroundColor: NB.teal,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                          textStyle: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5),
                        ),
                        child: const Text('Later'),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 7,
                    child: SizedBox(
                      height: 52,
                      child: FilledButton(
                        onPressed: _seeAll,
                        style: FilledButton.styleFrom(
                          backgroundColor: NB.teal,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                          textStyle: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5),
                        ),
                        child: Text(total > 1 ? 'See all $total' : 'See all'),
                      ),
                    ),
                  ),
                ]),
              ]);
            }),
          ),
        ).animate().fadeIn(duration: 250.ms).scale(begin: const Offset(0.94, 0.94), curve: Curves.easeOutCubic),
      ]),
    );
  }

  /// The edge of the next card peeking above the current one.
  Widget _behind(double inset, double top, double alpha) => Positioned(
        left: inset,
        right: inset,
        top: top,
        height: 60,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: alpha),
            borderRadius: BorderRadius.circular(26),
          ),
        ),
      );

  Widget _card(NearbuzzItem i) {
    final km = NearbuzzFormat.km(i);
    final chip = i.isEvent
        ? [NearbuzzFormat.when(i), if (i.times != null) i.times!].where((s) => s.isNotEmpty).join(' · ')
        : [if (i.discountPercent != null) '${i.discountPercent}% off', NearbuzzFormat.when(i)]
            .where((s) => s.isNotEmpty)
            .join(' · ');
    final title = i.isEvent ? i.title : (i.venue ?? i.title);
    final sub = i.isEvent
        ? [i.venue ?? i.town, km, NearbuzzFormat.price(i)].whereType<String>().join(' · ')
        : [if (i.venue != null) i.title, km].whereType<String>().join(' · ');
    return GestureDetector(
      onTap: () {
        _close();
        openNearbuzzDetails(context, i);
      },
      child: ClipRRect(
        borderRadius: BorderRadius.circular(28),
        child: Stack(fit: StackFit.expand, children: [
          NearbuzzPhoto(item: i, iconSize: 64),
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                stops: [0, 0.3, 1],
                colors: [Color(0x40000000), Colors.transparent, Color(0xD9000000)],
              ),
            ),
          ),
          Positioned(
            top: 16,
            left: 16,
            right: 10,
            child: Row(children: [
              const Icon(Icons.bolt_rounded, size: 18, color: Colors.white),
              const SizedBox(width: 4),
              const Expanded(
                child: Text('NearBuzz · New near you',
                    style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 13)),
              ),
              Material(
                color: Colors.black.withValues(alpha: 0.35),
                shape: const CircleBorder(),
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTap: _close,
                  child: const SizedBox(width: 32, height: 32, child: Icon(Icons.close_rounded, size: 18, color: Colors.white)),
                ),
              ),
            ]),
          ),
          Positioned(
            left: 18,
            right: 18,
            bottom: 18,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (chip.isNotEmpty)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                  decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(20)),
                  child: Text(chip,
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: NB.ink)),
                ),
              const SizedBox(height: 8),
              Text(title,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.w800, height: 1.15)),
              if (sub.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(sub,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: Colors.white.withValues(alpha: 0.9), fontSize: 13)),
                ),
            ]),
          ),
        ]),
      ),
    );
  }
}
