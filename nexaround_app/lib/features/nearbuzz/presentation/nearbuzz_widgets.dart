import 'dart:ui' show PathMetric;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:nexaround_app/features/nearbuzz/data/nearbuzz_service.dart';
import 'package:nexaround_app/features/nearbuzz/presentation/nearbuzz_format.dart';

/// NearBuzz look. "Magazine" (idea B, 2026-12-02), then "less text"
/// (2026-12-02): events as photo cards that say only the date and title —
/// the next one big, two smaller after (idea 3); food offers as photo tiles
/// with a deal sticker when there are 3 or more (idea 2), else as small
/// dashed coupons (idea 3). Everything else is on the details screen.
class NB {
  NB._();
  static const teal = Color(0xFF007A7C);
  static const tealTint = Color(0xFFE6F2F2);
  static const ink = Color(0xFF0F172A);
  static const muted = Color(0xFF64748B);
  static const line = Color(0xFFEEF1F3);
  static const amber = Color(0xFFB45309);
  static const amberDark = Color(0xFF92400E);
  static const amberTint = Color(0xFFFFF1DB);
  static const amberSoft = Color(0xFFFFF6E6);
  static const amberLine = Color(0xFFF5C985);
  static const sticker = Color(0xFFF59E0B);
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
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: item.isEvent
              ? const [Color(0xFF0E8C8E), Color(0xFF0B3B3C)]
              : const [Color(0xFFF4B04B), Color(0xFFB45309)],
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
  const NearbuzzDateBadge({super.key, required this.date, this.small = false});

  final DateTime? date;
  final bool small;

  @override
  Widget build(BuildContext context) {
    final d = date ?? DateTime.now();
    return Container(
      padding: EdgeInsets.fromLTRB(small ? 7 : 9, small ? 4 : 5, small ? 7 : 9, small ? 5 : 6),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(small ? 11 : 13)),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Text(NearbuzzFormat.weekdayShort(d).toUpperCase(),
            style: TextStyle(fontSize: small ? 9 : 10, fontWeight: FontWeight.w800, color: NB.badgeRed, height: 1.1)),
        Text('${d.day}',
            style: TextStyle(fontSize: small ? 15 : 18, fontWeight: FontWeight.w800, color: NB.ink, height: 1.05)),
      ]),
    );
  }
}

/// A small pill on a photo ("1.2 km").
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

/// An event as a photo card that says only its date (badge) and title.
/// [big]: the first one on the page, with its distance too.
class NearbuzzEventCard extends StatelessWidget {
  const NearbuzzEventCard({super.key, required this.item, this.onTap, this.height = 300, this.big = true});

  final NearbuzzItem item;
  final VoidCallback? onTap;
  final double height;
  final bool big;

  @override
  Widget build(BuildContext context) {
    final i = item;
    // Its distance; or, when only its town is known and that's close by,
    // the town ("Sydney") rather than a made-up "0 m".
    final km = big ? (NearbuzzFormat.km(i) ?? (i.townOnly ? i.town : null)) : null;
    return SizedBox(
      height: height,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(big ? 24 : 20),
        child: Material(
          color: Colors.black,
          child: InkWell(
            onTap: onTap,
            child: Stack(fit: StackFit.expand, children: [
              NearbuzzPhoto(item: i, iconSize: big ? 48 : 32),
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: [0.45, 1],
                    colors: [Colors.transparent, Color(0xC0000000)],
                  ),
                ),
              ),
              Positioned(
                top: big ? 12 : 10,
                left: big ? 12 : 10,
                child: NearbuzzDateBadge(date: i.nextDate ?? i.startDate, small: !big),
              ),
              if (km != null) Positioned(top: 14, right: 12, child: NearbuzzGlassPill(text: km)),
              Positioned(
                left: big ? 16 : 12,
                right: big ? 16 : 12,
                bottom: big ? 16 : 12,
                child: Text(i.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        color: Colors.white, fontSize: big ? 21 : 15, fontWeight: FontWeight.w800, height: 1.15)),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// A food offer as a photo tile with a deal sticker (idea 2), for a row of
/// 3 or more: the place's name and until when under it, nothing else.
class NearbuzzOfferTile extends StatelessWidget {
  const NearbuzzOfferTile({super.key, required this.item, this.onTap, this.size = 150});

  final NearbuzzItem item;
  final VoidCallback? onTap;
  final double? size;

  @override
  Widget build(BuildContext context) {
    final i = item;
    final (big, small) = NearbuzzFormat.couponWords(i);
    final until = NearbuzzFormat.when(i);
    return SizedBox(
      width: size,
      child: GestureDetector(
        onTap: onTap,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          AspectRatio(
            aspectRatio: 1,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(20),
              child: Stack(fit: StackFit.expand, children: [
                NearbuzzPhoto(item: i, iconSize: 36),
                Positioned(
                  top: 10,
                  left: 10,
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(9, 6, 9, 5),
                    decoration: BoxDecoration(
                      color: NB.sticker,
                      borderRadius: BorderRadius.circular(12),
                      boxShadow: const [BoxShadow(color: Color(0x33000000), blurRadius: 10, offset: Offset(0, 4))],
                    ),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      Text(big,
                          style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w800, height: 1)),
                      if (small.isNotEmpty)
                        Text(small,
                            style: const TextStyle(color: Colors.white, fontSize: 9.5, fontWeight: FontWeight.w800)),
                    ]),
                  ),
                ),
              ]),
            ),
          ),
          const SizedBox(height: 7),
          Text(NearbuzzFormat.offerName(i),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: NB.ink)),
          if (until.isNotEmpty)
            Text(until, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11.5, color: NB.muted)),
        ]),
      ),
    );
  }
}

/// A food offer as a small dashed coupon (idea 3), when there are only 1–2:
/// the deal big, the place's name, until when.
class NearbuzzOfferMini extends StatelessWidget {
  const NearbuzzOfferMini({super.key, required this.item, this.onTap});

  final NearbuzzItem item;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final i = item;
    final (big, small) = NearbuzzFormat.couponWords(i);
    final until = NearbuzzFormat.when(i);
    return GestureDetector(
      onTap: onTap,
      child: CustomPaint(
        painter: const _DashedBorder(),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          decoration: BoxDecoration(color: NB.amberSoft, borderRadius: BorderRadius.circular(18)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text.rich(
              TextSpan(children: [
                TextSpan(text: big, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: NB.amber)),
                if (small.isNotEmpty)
                  TextSpan(text: ' $small', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: NB.amber)),
              ]),
              maxLines: 1,
            ),
            const SizedBox(height: 6),
            Text(NearbuzzFormat.offerName(i),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: NB.ink)),
            if (until.isNotEmpty)
              Text(until,
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11.5, color: NB.amberDark)),
          ]),
        ),
      ),
    );
  }
}

class _DashedBorder extends CustomPainter {
  const _DashedBorder({this.color = NB.amberLine, this.radius = 18});

  final Color color;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    final path = Path()
      ..addRRect(RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(radius)));
    for (final PathMetric m in path.computeMetrics()) {
      for (double d = 0; d < m.length; d += 9) {
        canvas.drawPath(m.extractPath(d, d + 5), paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// An empty section: a dashed box with one short line ("No events nearby").
class NearbuzzEmptyBox extends StatelessWidget {
  const NearbuzzEmptyBox({super.key, required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: CustomPaint(
          painter: const _DashedBorder(color: Color(0xFFCBD5E1), radius: 20),
          child: Container(
            height: 104,
            width: double.infinity,
            decoration: BoxDecoration(color: const Color(0xFFF8FAFA), borderRadius: BorderRadius.circular(20)),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Icon(icon, size: 28, color: const Color(0xFF94A3B8)),
              const SizedBox(height: 6),
              Text(text, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: NB.muted)),
            ]),
          ),
        ),
      );
}

/// "Events  [14]  ............  See all ›"
class NearbuzzSectionTitle extends StatelessWidget {
  const NearbuzzSectionTitle({super.key, required this.title, required this.count, this.onSeeAll});

  final String title;
  final int count;
  final VoidCallback? onSeeAll;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 18, 14, 10),
        child: Row(children: [
          Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: NB.ink)),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
            decoration: BoxDecoration(color: NB.tealTint, borderRadius: BorderRadius.circular(10)),
            child: Text('$count', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: NB.teal)),
          ),
          const Spacer(),
          if (onSeeAll != null)
            InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: onSeeAll,
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Text('See all', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: NB.teal)),
                  Icon(Icons.chevron_right_rounded, size: 18, color: NB.teal),
                ]),
              ),
            ),
        ]),
      );
}
