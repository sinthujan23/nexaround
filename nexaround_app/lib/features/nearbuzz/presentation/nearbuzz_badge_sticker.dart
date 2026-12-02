import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:nexaround_app/features/nearbuzz/data/nearbuzz_service.dart';
import 'package:nexaround_app/features/nearbuzz/presentation/nearbuzz_page.dart';

/// The red "NearBuzz" sticker on the corner of Home's EXPLORING badge
/// ("R1", picked 2026-12-02): a coral-to-rose label with white text, tilted,
/// with a white count bubble (red number) of the events and food offers near
/// the explorer. While something is near it wiggles and a shine runs across
/// it every 6 s; with nothing near it stays, still, saying just "NearBuzz".
/// A tap opens NearBuzz; a tap on the badge itself still changes location.
///
/// Wraps the badge. Home's header is a 64-high app bar that clips anything
/// outside it, so the sticker sits inside that height, and the badge gets a
/// little room around it so the part of the sticker past the badge's edge can
/// still be tapped (Flutter only delivers taps inside a widget's own box).
class NearbuzzBadgeSticker extends StatefulWidget {
  const NearbuzzBadgeSticker({super.key, required this.child});

  /// The EXPLORING badge.
  final Widget child;

  @override
  State<NearbuzzBadgeSticker> createState() => _NearbuzzBadgeStickerState();
}

class _NearbuzzBadgeStickerState extends State<NearbuzzBadgeSticker>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  static const _period = Duration(seconds: 6);
  static const _wiggleMs = 600.0;
  static const _shineMs = 900.0;
  static const _restTilt = -7.0; // degrees
  static const _swing = 11.0; // -7° → +4° → -7°

  late final AnimationController _loop = AnimationController(vsync: this, duration: _period);
  NearbuzzResult? _result;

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
    // Not shown until NearBuzz has answered, nor where it is switched off.
    if (r == null || r.off) return widget.child;
    return Stack(clipBehavior: Clip.none, children: [
      Padding(padding: const EdgeInsets.fromLTRB(0, 8, 40, 8), child: widget.child),
      Positioned(
        top: 0,
        right: 0,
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
      ),
    ]);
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
        boxShadow: const [BoxShadow(color: Color(0x479F1239), blurRadius: 10, offset: Offset(0, 4))],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: Stack(children: [
          Padding(
            padding: EdgeInsets.fromLTRB(9, 3, count > 0 ? 4 : 9, 3),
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
