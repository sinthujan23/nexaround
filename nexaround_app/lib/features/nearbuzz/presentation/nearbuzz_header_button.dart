import 'dart:async';

import 'package:flutter/material.dart';
import 'package:nexaround_app/features/nearbuzz/data/nearbuzz_service.dart';
import 'package:nexaround_app/features/nearbuzz/presentation/nearbuzz_page.dart';

/// NearBuzz's round button in Home's top row, right after the EXPLORING
/// badge.
///
/// History: the red sticker that hung under EXPLORING crowded the top of Home
/// (TL, 2026-12-03), so NearBuzz moved into the top row. The dark neon sign
/// tried next was hard to read. The TL asked for the earlier red with bold
/// white letters, active only when something is near:
///  * something near: a red circle with bold white "Near Buzz", a white
///    bubble with the number in red, and a soft shine every 6 s; a tap opens
///    NearBuzz;
///  * nothing near: disabled, a light grey circle with grey "Near Buzz"
///    (still readable), no number, no motion, and a tap does nothing.
/// Hidden only where NearBuzz is switched off for the account, and before the
/// first answer.
///
/// It follows the place picked in EXPLORING (Home reloads NearBuzz then). A
/// place nobody has looked at before takes a few minutes to read, so while
/// the answer is "preparing" it asks again every [_recheck].
class NearbuzzHeaderButton extends StatefulWidget {
  const NearbuzzHeaderButton({super.key});

  @override
  State<NearbuzzHeaderButton> createState() => _NearbuzzHeaderButtonState();
}

class _NearbuzzHeaderButtonState extends State<NearbuzzHeaderButton>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  static const _period = Duration(seconds: 6);
  static const _shineMs = 900.0;
  static const _recheck = Duration(minutes: 2);
  static const _recheckMax = 6;

  late final AnimationController _loop = AnimationController(vsync: this, duration: _period);
  NearbuzzResult? _result;

  /// NearBuzz has been asked at least once (an answer, or none: no location).
  bool _asked = false;

  Timer? _again;
  int _rechecks = 0;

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
    _again?.cancel();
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
    _recheckIfPreparing();
  }

  /// This area's pages are still being found and read: ask again soon.
  void _recheckIfPreparing() {
    _again?.cancel();
    if (_result?.preparing != true) {
      _rechecks = 0;
      return;
    }
    if (_rechecks >= _recheckMax) return;
    _again = Timer(_recheck, () {
      _rechecks++;
      NearbuzzService.load(force: true);
    });
  }

  void _syncLoop() {
    if (_count > 0) {
      if (!_loop.isAnimating) _loop.repeat();
    } else {
      _loop
        ..stop()
        ..value = 0.5; // a quiet moment of the loop: no shine
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = _result;
    if (r?.off == true || (r == null && !_asked)) return const SizedBox.shrink();
    final count = _count;
    final active = count > 0;
    return Padding(
      padding: const EdgeInsets.only(left: 8),
      child: Semantics(
        button: true,
        enabled: active,
        label: active ? 'NearBuzz, $count near you' : 'NearBuzz, nothing near you right now',
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: active ? () => openNearbuzzPage(context) : null,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              active
                  ? AnimatedBuilder(
                      animation: _loop,
                      builder: (_, __) {
                        final ms = _loop.value * _period.inMilliseconds;
                        // The shine crosses from left (-2) to right (+2), then rests off the button.
                        return _Circle(active: true, shine: ms < _shineMs ? -2 + 4 * (ms / _shineMs) : null);
                      },
                    )
                  : const _Circle(active: false, shine: null),
              if (active)
                Positioned(
                  right: -4,
                  top: -4,
                  child: Container(
                    constraints: const BoxConstraints(minWidth: 19),
                    height: 19,
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFFFFE4E6), width: 1.5),
                      boxShadow: const [BoxShadow(color: Color(0x40000000), blurRadius: 4, offset: Offset(0, 1))],
                    ),
                    child: Text(
                      count > 99 ? '99+' : '$count',
                      textScaler: TextScaler.noScaling,
                      style: const TextStyle(
                        color: Color(0xFFE11D48),
                        fontSize: 10,
                        fontWeight: FontWeight.w900,
                        height: 1,
                      ),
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

/// The round button itself. [shine]: where the shine's centre is, in
/// Alignment units across the button; null for none.
class _Circle extends StatelessWidget {
  const _Circle({required this.active, required this.shine});

  final bool active;
  final double? shine;

  @override
  Widget build(BuildContext context) {
    final s = shine;
    return Container(
      width: 46,
      height: 46,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: active
            ? const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFFFF6B6B), Color(0xFFE11D48)],
              )
            : null,
        color: active ? null : const Color(0xFFEEF1F2),
        border: Border.all(color: active ? Colors.white : const Color(0xFFD5DBDD), width: active ? 1.5 : 1),
        boxShadow: active
            ? const [BoxShadow(color: Color(0x479F1239), blurRadius: 8, offset: Offset(0, 3))]
            : null,
      ),
      child: ClipOval(
        child: Stack(
          fit: StackFit.expand,
          children: [
            Center(
              child: Text(
                'Near\nBuzz',
                textAlign: TextAlign.center,
                textScaler: TextScaler.noScaling,
                style: TextStyle(
                  color: active ? Colors.white : const Color(0xFF8A969B),
                  fontSize: 10.5,
                  fontWeight: FontWeight.w900,
                  height: 1.02,
                  letterSpacing: 0.1,
                ),
              ),
            ),
            if (s != null)
              IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment(s - 0.6, -0.3),
                      end: Alignment(s + 0.6, 0.3),
                      colors: [
                        Colors.white.withValues(alpha: 0),
                        Colors.white.withValues(alpha: 0.5),
                        Colors.white.withValues(alpha: 0),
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
