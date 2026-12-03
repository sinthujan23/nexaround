import 'package:flutter/material.dart';
import 'package:nexaround_app/features/nearbuzz/data/nearbuzz_service.dart';
import 'package:nexaround_app/features/nearbuzz/presentation/nearbuzz_page.dart';

/// NearBuzz's button in Home's top row, right after the EXPLORING badge
/// ("Idea I, Neon sign", picked 2026-12-03 after the TL found the red sticker
/// hanging under EXPLORING crowded the top of Home): a small dark round sign
/// with "Near Buzz" glowing in pink neon, and a red bubble with the number of
/// events and food offers near the explorer.
///
/// While something is near, the neon flickers now and then. With nothing
/// near, the neon is switched off (grey, no glow, no bubble), but the sign
/// stays: it is always there for anyone who has NearBuzz. A tap opens
/// NearBuzz.
class NearbuzzNeonButton extends StatefulWidget {
  const NearbuzzNeonButton({super.key});

  @override
  State<NearbuzzNeonButton> createState() => _NearbuzzNeonButtonState();
}

class _NearbuzzNeonButtonState extends State<NearbuzzNeonButton>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  /// One flicker every 7 s; the rest of the time the neon glows steadily.
  static const _period = Duration(seconds: 7);

  /// The flicker, as (ms into the loop, brightness 0–1): off, on, a dip, on.
  static const _flicker = <(double, double)>[
    (0, 1),
    (60, 0.2),
    (130, 1),
    (240, 1),
    (290, 0.35),
    (360, 1),
  ];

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
        ..value = 0.5; // a steady moment of the loop
    }
  }

  /// How bright the neon is at [ms] into the loop.
  static double _glowAt(double ms) {
    for (var i = 1; i < _flicker.length; i++) {
      final (t1, v1) = _flicker[i];
      if (ms <= t1) {
        final (t0, v0) = _flicker[i - 1];
        return v0 + (v1 - v0) * ((ms - t0) / (t1 - t0));
      }
    }
    return 1;
  }

  @override
  Widget build(BuildContext context) {
    final r = _result;
    // Hidden only where NearBuzz is switched off for this account, and for
    // the moment before the first answer (so it never flashes in and out).
    if (r?.off == true || (r == null && !_asked)) return const SizedBox.shrink();
    final count = _count;
    final on = count > 0;
    return Padding(
      padding: const EdgeInsets.only(left: 8),
      child: Semantics(
        button: true,
        label: on ? 'NearBuzz, $count near you' : 'NearBuzz',
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => openNearbuzzPage(context),
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              on
                  ? AnimatedBuilder(
                      animation: _loop,
                      builder: (_, __) => _Sign(glow: _glowAt(_loop.value * _period.inMilliseconds)),
                    )
                  : const _Sign(glow: null),
              if (on)
                Positioned(
                  right: -4,
                  top: -4,
                  child: Container(
                    constraints: const BoxConstraints(minWidth: 19),
                    height: 19,
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: const Color(0xFFE11D48),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: Colors.white, width: 1.5),
                    ),
                    child: Text(
                      count > 99 ? '99+' : '$count',
                      textScaler: TextScaler.noScaling,
                      style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w900, height: 1),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The round sign. [glow] is how bright the neon is (0–1); null: switched off.
class _Sign extends StatelessWidget {
  const _Sign({required this.glow});

  final double? glow;

  static const _pink = Color(0xFFFF2D6F);
  static const _softPink = Color(0xFFFF4D8D);

  @override
  Widget build(BuildContext context) {
    final g = glow;
    final on = g != null;
    return Container(
      width: 46,
      height: 46,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: const RadialGradient(
          center: Alignment(0, -0.2),
          radius: 0.8,
          colors: [Color(0xFF2A1830), Color(0xFF120C16)],
        ),
        border: Border.all(
          color: on ? _softPink.withValues(alpha: 0.55) : const Color(0xFF3A3340),
          width: 1.5,
        ),
        boxShadow: on ? [BoxShadow(color: _pink.withValues(alpha: 0.35 * g), blurRadius: 8)] : null,
      ),
      child: Text(
        'Near\nBuzz',
        textAlign: TextAlign.center,
        textScaler: TextScaler.noScaling,
        style: TextStyle(
          color: on ? Color.lerp(const Color(0xFFC98AA3), const Color(0xFFFFE1EC), g) : const Color(0xFF6D6472),
          fontSize: 10.5,
          fontWeight: FontWeight.w800,
          height: 1.02,
          shadows: on
              ? [
                  Shadow(color: _softPink.withValues(alpha: g), blurRadius: 3),
                  Shadow(color: _pink.withValues(alpha: g), blurRadius: 7),
                  Shadow(color: _pink.withValues(alpha: 0.8 * g), blurRadius: 12),
                ]
              : null,
        ),
      ),
    );
  }
}
