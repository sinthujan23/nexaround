import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:nexaround_app/features/nearbuzz/data/nearbuzz_service.dart';
import 'package:nexaround_app/features/nearbuzz/presentation/nearbuzz_page.dart';

/// The red "NearBuzz" sticker on the bottom-right corner of Home's EXPLORING
/// badge ("R1", picked 2026-12-02; moved from the top corner the same day
/// because it hid "EXPLORING"): a coral-to-rose label with white text,
/// tilted, with a white count bubble (red number) of the events and food
/// offers near the explorer. While something is near it wiggles and a shine
/// runs across it every 6 s; with nothing near it stays, still, saying just
/// "NearBuzz" — it is always there for anyone who has NearBuzz. A tap opens
/// NearBuzz; a tap on the badge itself still changes location.
///
/// Home's header is an app bar that clips anything outside it, so the
/// sticker is not inside the header: Home draws it on the page and it
/// follows the badge through [link] (the badge is a CompositedTransformTarget
/// with the same link). It only overlaps the badge's empty corner, never its
/// letters, and stays fully tappable.
class NearbuzzBadgeSticker extends StatefulWidget {
  const NearbuzzBadgeSticker({super.key, required this.link});

  final LayerLink link;

  @override
  State<NearbuzzBadgeSticker> createState() => _NearbuzzBadgeStickerState();
}

class _NearbuzzBadgeStickerState extends State<NearbuzzBadgeSticker>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  static const _period = Duration(seconds: 6);
  static const _wiggleMs = 600.0;
  static const _shineMs = 900.0;
  static const _restTilt = -6.0; // degrees
  static const _swing = 10.0; // -6° → +4° → -6°

  late final AnimationController _loop = AnimationController(vsync: this, duration: _period);
  NearbuzzResult? _result;

  /// NearBuzz has been asked at least once (an answer, or none: no location).
  bool _asked = false;

  int get _count => (_result?.events.length ?? 0) + (_result?.offers.length ?? 0);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    NearbuzzService.latest.addListener(_onLatest);
    _result = NearbuzzService.latest.value;
    _syncLoop();
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    NearbuzzService.latest.removeListener(_onLatest);
    _loop.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Back in the app: the saved answer if still fresh, else a new one.
    if (state == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _refresh() async {
    if (_result == null) await NearbuzzService.saved();
    await NearbuzzService.load();
    if (mounted && !_asked) setState(() => _asked = true);
  }

  void _onLatest() {
    if (!mounted) return;
    setState(() => _result = NearbuzzService.latest.value);
    _syncLoop();
  }

  void _syncLoop() {
    if (_count > 0) {
      if (!_loop.isAnimating) _loop.repeat();
    } else {
      _loop
        ..stop()
        ..value = 0.9; // a quiet moment of the loop: no wiggle, no shine
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = _result;
    // Hidden only where NearBuzz is switched off for this account, and for
    // the moment before the first answer (so it never flashes in and out).
    if (r?.off == true || (r == null && !_asked)) return const SizedBox.shrink();
    return CompositedTransformFollower(
      link: widget.link,
      showWhenUnlinked: false,
      // The sticker's top-left sits 16 px inside the badge's right edge and
      // 9 px above its bottom: only the badge's empty corner (its padding)
      // is covered.
      targetAnchor: Alignment.bottomRight,
      followerAnchor: Alignment.topLeft,
      offset: const Offset(-16, -9),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => openNearbuzzPage(context),
        child: AnimatedBuilder(
          animation: _loop,
          builder: (_, __) {
            final ms = _loop.value * _period.inMilliseconds;
            final tilt = ms < _wiggleMs ? _restTilt + _swing * math.sin(math.pi * ms / _wiggleMs) : _restTilt;
            // The shine crosses from left (-2) to right (+2), then rests off-label.
            final shine = ms < _shineMs ? -2 + 4 * (ms / _shineMs) : -4.0;
            return Transform.rotate(
              angle: tilt * math.pi / 180,
              child: _Label(count: _count, shine: shine),
            );
          },
        ),
      ),
    );
  }
}

class _Label extends StatelessWidget {
  const _Label({required this.count, required this.shine});

  final int count;

  /// Where the shine's centre is, in Alignment units across the label.
  final double shine;

  static const _red = Color(0xFFE11D48);

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFFFF6B6B), _red],
        ),
        border: Border.all(color: Colors.white, width: 1.5),
        boxShadow: const [BoxShadow(color: Color(0x479F1239), blurRadius: 10, offset: Offset(0, 4))],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(9),
        child: Stack(children: [
          Padding(
            padding: EdgeInsets.fromLTRB(8, 2.5, count > 0 ? 3 : 8, 2.5),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              const Text(
                'NearBuzz',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.2,
                  height: 1.2,
                ),
              ),
              if (count > 0) ...[
                const SizedBox(width: 5),
                Container(
                  constraints: const BoxConstraints(minWidth: 17),
                  height: 17,
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(9)),
                  child: Text(
                    count > 99 ? '99+' : '$count',
                    style: const TextStyle(color: _red, fontSize: 10, fontWeight: FontWeight.w900, height: 1),
                  ),
                ),
              ],
            ]),
          ),
          // The shine: a soft white band sliding across.
          if (shine > -3)
            Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment(shine - 0.6, -0.3),
                      end: Alignment(shine + 0.6, 0.3),
                      colors: [
                        Colors.white.withValues(alpha: 0),
                        Colors.white.withValues(alpha: 0.55),
                        Colors.white.withValues(alpha: 0),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ]),
      ),
    );
  }
}
