import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:nexaround_app/features/nearbuzz/data/nearbuzz_service.dart';
import 'package:nexaround_app/features/nearbuzz/presentation/nearbuzz_format.dart';

/// NearBuzz look, "Magazine" (idea B, picked 2026-12-02): big photo cards
/// for events with a calendar badge, coupon cards for food offers.
class NB {
  NB._();
  static const teal = Color(0xFF007A7C);
  static const tealTint = Color(0xFFE6F2F2);
  static const ink = Color(0xFF0F172A);
  static const muted = Color(0xFF64748B);
  static const line = Color(0xFFEEF1F3);
  static const amber = Color(0xFFB45309);
  static const amberTint = Color(0xFFFFF1DB);
  static const amberLine = Color(0xFFF5C985);
  static const badgeRed = Color(0xFFE11D48);
}

/// The listing's photo, or a teal gradient with its kind's icon.
class NearbuzzPhoto extends StatelessWidget {
  const NearbuzzPhoto({super.key, required this.item, this.iconSize = 40});

  final NearbuzzItem item;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    final fallback = DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF0E8C8E), Color(0xFF0B3B3C)],
        ),
      ),
      child: Center(
        child: Icon(item.isEvent ? Icons.celebration_rounded : Icons.restaurant_rounded,
            size: iconSize, color: Colors.white.withValues(alpha: 0.55)),
      ),
    );
    final url = item.imageUrl;
    if (url == null) return fallback;
    return CachedNetworkImage(
      imageUrl: url,
      fit: BoxFit.cover,
      placeholder: (_, __) => fallback,
      errorWidget: (_, __, ___) => fallback,
    );
  }
}

/// "FRI / 4" in a small white calendar tile.
class NearbuzzDateBadge extends StatelessWidget {
  const NearbuzzDateBadge({super.key, required this.date});

  final DateTime? date;

  @override
  Widget build(BuildContext context) {
    final d = date ?? DateTime.now();
    return Container(
      padding: const EdgeInsets.fromLTRB(9, 5, 9, 6),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(13)),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Text(NearbuzzFormat.weekdayShort(d).toUpperCase(),
            style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: NB.badgeRed, height: 1.1)),
        Text('${d.day}',
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: NB.ink, height: 1.05)),
      ]),
    );
  }
}

/// A small pill on a photo ("1.7 km").
class NearbuzzGlassPill extends StatelessWidget {
  const NearbuzzGlassPill({super.key, required this.text});

  final String text;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.45), borderRadius: BorderRadius.circular(20)),
        child: Text(text, style: const TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w700)),
      );
}

/// An event as a big photo card: date badge, distance, title and venue on
/// a dark fade at the bottom.
class NearbuzzEventCard extends StatelessWidget {
  const NearbuzzEventCard({super.key, required this.item, this.onTap, this.width = 232, this.height = 268});

  final NearbuzzItem item;
  final VoidCallback? onTap;
  final double? width;
  final double height;

  @override
  Widget build(BuildContext context) {
    final i = item;
    final km = NearbuzzFormat.km(i);
    final sub = [i.venue ?? i.town, i.times].whereType<String>().where((s) => s.isNotEmpty).join(' · ');
    return SizedBox(
      width: width,
      height: height,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(24),
        child: Material(
          color: Colors.black,
          child: InkWell(
            onTap: onTap,
            child: Stack(fit: StackFit.expand, children: [
              NearbuzzPhoto(item: i),
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: [0.35, 1],
                    colors: [Colors.transparent, Color(0xC7000000)],
                  ),
                ),
              ),
              Positioned(top: 12, left: 12, child: NearbuzzDateBadge(date: i.nextDate ?? i.startDate)),
              if (km != null) Positioned(top: 14, right: 12, child: NearbuzzGlassPill(text: km)),
              Positioned(
                left: 14,
                right: 14,
                bottom: 14,
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(i.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w800, height: 1.2)),
                  if (sub.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: Text(sub,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: Colors.white.withValues(alpha: 0.85), fontSize: 12)),
                    ),
                ]),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// A food offer as a coupon: the deal big on the left ("25% / OFF"), a
/// dashed tear line, then the place, the offer and until when / how far.
class NearbuzzCouponCard extends StatelessWidget {
  const NearbuzzCouponCard({super.key, required this.item, this.onTap});

  final NearbuzzItem item;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final i = item;
    final (big, small) = NearbuzzFormat.couponWords(i);
    final place = i.venue ?? i.town;
    final heading = place ?? i.title;
    final line = place != null ? i.title : (NearbuzzFormat.price(i) ?? i.description ?? '');
    final km = NearbuzzFormat.km(i);
    final until = NearbuzzFormat.when(i);
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        boxShadow: const [BoxShadow(color: Color(0x140F172A), blurRadius: 12, offset: Offset(0, 3))],
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(18),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: IntrinsicHeight(
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Container(
                width: 86,
                color: NB.amberTint,
                padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
                child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(big,
                        style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: NB.amber, height: 1)),
                  ),
                  if (small.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(small,
                          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: NB.amber)),
                    ),
                ]),
              ),
              const _DashedLine(),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 11, 12, 11),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(heading,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: NB.ink)),
                    if (line.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(line,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12, color: NB.muted, height: 1.3)),
                      ),
                    const SizedBox(height: 5),
                    Wrap(spacing: 10, runSpacing: 2, children: [
                      if (until.isNotEmpty) _meta(Icons.schedule_rounded, until),
                      if (km != null) _meta(Icons.place_outlined, i.chainOffer ? 'Nearest $km' : km),
                    ]),
                  ]),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  static Widget _meta(IconData icon, String text) => Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 12.5, color: NB.ink),
        const SizedBox(width: 3),
        Text(text, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: NB.ink)),
      ]);
}

class _DashedLine extends StatelessWidget {
  const _DashedLine();

  @override
  Widget build(BuildContext context) => const SizedBox(width: 2, child: CustomPaint(painter: _DashPainter()));
}

class _DashPainter extends CustomPainter {
  const _DashPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = NB.amberLine
      ..strokeWidth = size.width;
    for (double y = 2; y < size.height - 2; y += 7) {
      canvas.drawLine(Offset(size.width / 2, y), Offset(size.width / 2, y + 4), paint);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// "Events & Festivals ............ See all 14"
class NearbuzzSectionTitle extends StatelessWidget {
  const NearbuzzSectionTitle({super.key, required this.title, this.count, this.onSeeAll});

  final String title;
  final int? count;
  final VoidCallback? onSeeAll;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 10),
        child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Expanded(
            child: Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: NB.ink)),
          ),
          if (onSeeAll != null && (count ?? 0) > 0)
            GestureDetector(
              onTap: onSeeAll,
              child: Text('See all $count',
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: NB.teal)),
            ),
        ]),
      );
}
