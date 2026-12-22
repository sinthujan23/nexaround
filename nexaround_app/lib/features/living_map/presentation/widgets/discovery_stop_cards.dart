import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:nexaround_app/app/theme/app_colors.dart';
import 'package:nexaround_app/features/attractions/presentation/pages/attraction_detail_page.dart';

/// "Where Should I Go" plan, stop cards (design E3, client 2026-12-22).
///
/// The server sends the plan as Markdown with a fixed block per stop:
///   ### **Stop 1: Name**
///   * **Arrival:** 2:55 PM
///   * **Time to Spend:** 45 min
///   * **Travel from Start:** about 23 min by car (11.9 km)
///   ...
/// [parseDiscoveryPlan] cuts the plan into the text before the stops, the
/// stops and the text after them. Plans in any other shape return null and
/// are shown as plain Markdown, as before.

class DiscoveryStop {
  DiscoveryStop(this.number, this.name, this.fields, {required this.quickFood});

  final int number;
  final String name;
  final bool quickFood;

  /// Field label (lower case, e.g. "arrival") → value as written.
  final Map<String, String> fields;

  String? field(String key) {
    final v = fields[key]?.trim();
    return (v == null || v.isEmpty) ? null : v;
  }

  String? fieldStartingWith(String prefix) {
    for (final e in fields.entries) {
      if (e.key.startsWith(prefix) && e.value.trim().isNotEmpty) return e.value.trim();
    }
    return null;
  }
}

class DiscoveryPlanParts {
  DiscoveryPlanParts(this.before, this.stops, this.after);

  final String before;
  final List<DiscoveryStop> stops;
  final String after;
}

final _stopHeading = RegExp(r'^#{2,4}\s*\*\*Stop\s+(\d+)\s*:\s*(.+?)\*\*\s*$', multiLine: true);
final _bullet = RegExp(r'^\s*[*•-]\s*\*\*(.+?):\*\*\s*(.*)$');
final _journeyHeading = RegExp(r'\n?#{1,3}\s*Your Journey\s*$', caseSensitive: false);
final _mdLink = RegExp(r'\[([^\]]+)\]\(([^)\s]+)\)');

DiscoveryPlanParts? parseDiscoveryPlan(String markdown) {
  final heads = _stopHeading.allMatches(markdown).toList();
  if (heads.isEmpty) return null;

  final before = markdown.substring(0, heads.first.start).trimRight().replaceFirst(_journeyHeading, '').trim();
  final stops = <DiscoveryStop>[];
  var after = '';
  for (var i = 0; i < heads.length; i++) {
    final h = heads[i];
    var end = i + 1 < heads.length ? heads[i + 1].start : markdown.length;
    var body = markdown.substring(h.end, end);
    if (i == heads.length - 1) {
      // The last stop ends where the next "## " section starts.
      final next = RegExp(r'^#{1,2}\s', multiLine: true).firstMatch(body);
      if (next != null) {
        after = body.substring(next.start).trim();
        body = body.substring(0, next.start);
      }
    }
    final fields = <String, String>{};
    for (final line in body.split('\n')) {
      final m = _bullet.firstMatch(line);
      if (m != null) fields[m.group(1)!.trim().toLowerCase()] = m.group(2)!.trim();
    }
    if (fields['arrival'] == null && fields['experience category'] == null) return null;
    var name = h.group(2)!.trim();
    final quick = name.startsWith('🍽');
    name = name.replaceFirst(RegExp(r'^🍽️?\s*'), '').replaceAllMapped(_mdLink, (m) => m.group(1)!).trim();
    stops.add(DiscoveryStop(int.tryParse(h.group(1)!) ?? i + 1, name, fields, quickFood: quick));
  }
  return DiscoveryPlanParts(before, stops, after);
}

// ── Small text helpers ───────────────────────────────────────────────────────

/// "2:55 PM" → minutes after midnight.
int? _clockMinutes(String? text) {
  if (text == null) return null;
  final m = RegExp(r'(\d{1,2}):(\d{2})\s*([AaPp][Mm])?').firstMatch(text);
  if (m == null) return null;
  var h = int.parse(m.group(1)!);
  final min = int.parse(m.group(2)!);
  final ap = m.group(3)?.toLowerCase();
  if (ap == 'pm' && h != 12) h += 12;
  if (ap == 'am' && h == 12) h = 0;
  return h * 60 + min;
}

/// "1 h 30 min", "2 hours", "45 min" → minutes.
int? _durationMinutes(String? text) {
  if (text == null) return null;
  final h = RegExp(r'(\d+)\s*(?:h\b|hour)').firstMatch(text);
  final m = RegExp(r'(\d+)\s*min').firstMatch(text);
  if (h == null && m == null) return null;
  return (h != null ? int.parse(h.group(1)!) * 60 : 0) + (m != null ? int.parse(m.group(1)!) : 0);
}

class _Travel {
  _Travel(this.minutes, this.distance, this.walk);
  final String? minutes; // "23 min"
  final String? distance; // "11.9 km"
  final bool walk;
}

_Travel _travel(String? text) {
  if (text == null) return _Travel(null, null, false);
  final min = RegExp(r'(\d+)\s*min').firstMatch(text);
  final dist = RegExp(r'\(([\d.,]+\s*k?m)\)').firstMatch(text);
  return _Travel(min != null ? '${min.group(1)} min' : null, dist?.group(1), text.contains('walk'));
}

String _plain(String text) => text.replaceAllMapped(_mdLink, (m) => m.group(1)!);

final _mapPosition = RegExp(r'[?&]query=(-?\d+(?:\.\d+)?),(-?\d+(?:\.\d+)?)');
final _mapPlaceId = RegExp(r'[?&]query_place_id=([^&\s)]+)');

class _Rating {
  _Rating(this.value, this.count);
  final double value;
  final int? count;
}

/// "4.5 (1,259 reviews)" → 4.5 and 1259.
_Rating? _rating(DiscoveryStop s) {
  final text = s.field('google rating');
  if (text == null) return null;
  final v = RegExp(r'(\d+(?:\.\d+)?)').firstMatch(text);
  if (v == null) return null;
  final c = RegExp(r'\(([\d,]+)\s+review').firstMatch(text);
  return _Rating(double.parse(v.group(1)!), c == null ? null : int.tryParse(c.group(1)!.replaceAll(',', '')));
}

String? _linkUrl(String? text) => text == null ? null : _mdLink.firstMatch(text)?.group(2);

// ── Category look ────────────────────────────────────────────────────────────

class _Look {
  const _Look(this.icon, this.color);
  final IconData icon;
  final Color color;
}

const _looks = <String, _Look>{
  'nature': _Look(Icons.park_rounded, Color(0xFF16A34A)),
  'museum': _Look(Icons.museum_rounded, Color(0xFF6D4AE0)),
  'art': _Look(Icons.palette_rounded, Color(0xFFDB2777)),
  'book': _Look(Icons.menu_book_rounded, Color(0xFF92400E)),
  'cinema': _Look(Icons.theaters_rounded, Color(0xFFDC2626)),
  'community': _Look(Icons.groups_rounded, Color(0xFF2563EB)),
  'food': _Look(Icons.restaurant_rounded, Color(0xFFEA580C)),
  'gaming': _Look(Icons.sports_esports_rounded, Color(0xFF7C3AED)),
  'histor': _Look(Icons.account_balance_rounded, Color(0xFFB45309)),
  'scenic': _Look(Icons.landscape_rounded, Color(0xFF0284C7)),
  'shopping': _Look(Icons.shopping_bag_rounded, Color(0xFFE11D48)),
  'sights': _Look(Icons.location_city_rounded, AppColors.brandGreen),
  'wellness': _Look(Icons.spa_rounded, Color(0xFF059669)),
  'adventure': _Look(Icons.hiking_rounded, Color(0xFF65A30D)),
  'animal': _Look(Icons.pets_rounded, Color(0xFF0891B2)),
  'workshop': _Look(Icons.brush_rounded, Color(0xFFC026D3)),
};

_Look _lookFor(String? category, bool quickFood) {
  if (quickFood) return _looks['food']!;
  final c = (category ?? '').toLowerCase();
  for (final e in _looks.entries) {
    if (c.startsWith(e.key)) return e.value;
  }
  return const _Look(Icons.place_rounded, AppColors.brandGreen);
}

// ── Opening status ───────────────────────────────────────────────────────────

enum _OpenState { open, closingSoon, unknown }

class _Opening {
  _Opening(this.value, this.label, this.state);
  final String value;
  final String label;
  final _OpenState state;
}

_Opening _opening(DiscoveryStop s) {
  final text = s.field('opening status') ?? '';
  if (text.toLowerCase().contains('24 hours')) return _Opening('24 hours', 'Open', _OpenState.open);
  final until = RegExp(r'until\s+(\d{1,2}:\d{2}\s*[AaPp][Mm])').firstMatch(text);
  if (until != null) {
    final close = _clockMinutes(until.group(1));
    final arrive = _clockMinutes(s.field('arrival'));
    final stay = _durationMinutes(s.field('time to spend')) ?? 0;
    var soon = false;
    if (close != null && arrive != null) {
      final closeAt = close <= arrive ? close + 1440 : close; // closes after midnight
      soon = closeAt - (arrive + stay) < 30;
    }
    return soon
        ? _Opening(until.group(1)!, 'Closes', _OpenState.closingSoon)
        : _Opening(until.group(1)!, 'Open until', _OpenState.open);
  }
  return _Opening('Check', 'Hours', _OpenState.unknown);
}

// ── Widgets ──────────────────────────────────────────────────────────────────

/// Pill between stops: "🚗 15 min · 7.2 km from stop 1".
class DiscoveryTravelPill extends StatelessWidget {
  const DiscoveryTravelPill({super.key, required this.stop});

  final DiscoveryStop stop;

  @override
  Widget build(BuildContext context) {
    final raw = stop.fieldStartingWith('travel from');
    if (raw == null) return const SizedBox(height: 12);
    final t = _travel(raw);
    final from = stop.number == 1 ? 'from start' : 'from stop ${stop.number - 1}';
    final text = (t.minutes != null && t.distance != null) ? '${t.minutes} · ${t.distance} $from' : raw;
    return Padding(
      padding: const EdgeInsets.only(left: 18, top: 2, bottom: 2),
      child: Row(
        children: [
          CustomPaint(size: const Size(2, 36), painter: _DashPainter()),
          const SizedBox(width: 10),
          Flexible(
            child: Container(
              padding: const EdgeInsets.fromLTRB(8, 5, 11, 5),
              decoration: BoxDecoration(
                color: AppColors.background,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: const Color(0xFFE3E8E9)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(t.walk ? Icons.directions_walk_rounded : Icons.directions_car_rounded,
                      size: 17, color: AppColors.brandGreen),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(text,
                        style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500, color: Color(0xFF3A4146))),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DashPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = const Color(0xFFB8C4C6)
      ..strokeWidth = size.width
      ..strokeCap = StrokeCap.round;
    for (double y = 1; y < size.height; y += 8) {
      canvas.drawLine(Offset(size.width / 2, y), Offset(size.width / 2, (y + 3).clamp(0, size.height)), p);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class DiscoveryStopCard extends StatefulWidget {
  const DiscoveryStopCard({super.key, required this.stop, required this.onOpenLink});

  final DiscoveryStop stop;

  /// Opens a link: map links on our own map (with the place name), websites
  /// in the browser.
  final void Function(String url, String? name) onOpenLink;

  @override
  State<DiscoveryStopCard> createState() => _DiscoveryStopCardState();
}

class _DiscoveryStopCardState extends State<DiscoveryStopCard> {
  // Every section starts open (client, 2026-12-22); these were folded by the user.
  final Set<String> _closed = {};
  bool _busy = false;

  DiscoveryStop get s => widget.stop;

  /// The stop's own details page (photos, rating, reviews, hours, directions),
  /// inside the app, from the place id and position in its Google Maps link
  /// (client, 2026-12-22: "make the name clickable and open the map details").
  void _openDetails(String mapsUrl, String? category) {
    final url = Uri.decodeFull(mapsUrl);
    final pos = _mapPosition.firstMatch(url);
    final id = _mapPlaceId.firstMatch(url)?.group(1);
    if (pos == null && id == null) {
      widget.onOpenLink(mapsUrl, s.name); // an older plan: find it by name on our map
      return;
    }
    if (_busy) return;
    _busy = true;
    final r = _rating(s);
    Navigator.of(context)
        .push(MaterialPageRoute(
          builder: (_) => AttractionDetailPage(
            id: id,
            name: s.name,
            category: category ?? (s.quickFood ? 'Restaurant' : 'Attraction'),
            rating: r?.value ?? 0,
            reviewCount: r?.count,
            distance: _travel(s.fieldStartingWith('travel from')).distance ?? '',
            emoji: '📍',
            latitude: pos == null ? null : double.tryParse(pos.group(1)!),
            longitude: pos == null ? null : double.tryParse(pos.group(2)!),
          ),
        ))
        .whenComplete(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final category = s.field('experience category');
    final look = _lookFor(category, s.quickFood);
    final specialty = s.field('food specialty')?.replaceFirst(RegExp(r'\s*\(Google Maps category\)'), '');
    // An evening plan ends with dinner, longer than a quick stop (server, 2026-12-22).
    final dinner = s.quickFood && (_durationMinutes(s.field('time to spend')) ?? 0) > 40;
    final subtitle = s.quickFood
        ? [dinner ? 'Dinner' : 'Quick food stop', if (specialty != null) specialty].join(' · ')
        : [if (category != null) category, if (specialty != null) specialty].join(' · ');
    final unique = s.field('unique experience') ?? s.field('experience');

    final sections = <(String, IconData, String)>[
      if (s.field('mood connection') != null || s.fieldStartingWith('why this') != null)
        ('Why go here', Icons.lightbulb_rounded,
            [s.field('mood connection'), s.fieldStartingWith('why this')].whereType<String>().join('\n\n')),
      if (s.field('experience') != null && unique != s.field('experience'))
        ('What to do', Icons.directions_walk_rounded, s.field('experience')!),
      if (s.field("don't miss") != null) ("Don't miss", Icons.star_rounded, s.field("don't miss")!),
      if (s.field('location') != null || s.field('research sources') != null)
        ('Address', Icons.place_rounded,
            [
              if (s.field('location') != null) s.field('location')!,
              if (s.field('research sources') != null) '*Checked on: ${s.field('research sources')}*',
            ].join('\n\n')),
    ];

    final mapsUrl = _linkUrl(s.field('google maps')) ??
        'https://www.google.com/maps/search/?api=1&query=${Uri.encodeComponent([s.name, s.field('location') ?? ''].join(' '))}';
    final siteField = s.field('official website');
    String? siteUrl = _linkUrl(siteField);
    if (siteUrl == null && siteField != null && RegExp(r'^[\w.-]+\.[a-z]{2,}(/\S*)?$').hasMatch(siteField)) {
      siteUrl = 'https://$siteField';
    }

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: AppColors.border.withValues(alpha: 0.7)),
        boxShadow: [
          BoxShadow(color: Colors.black.withValues(alpha: 0.05), blurRadius: 16, offset: const Offset(0, 4)),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _header(look, subtitle, onTap: () => _openDetails(mapsUrl, category)),
          const SizedBox(height: 12),
          _facts(onMap: () => widget.onOpenLink(mapsUrl, s.name)),
          if (unique != null) ...[
            const SizedBox(height: 12),
            Text(_plain(unique),
                style: const TextStyle(fontSize: 14, height: 1.45, color: Color(0xFF2B3237), fontWeight: FontWeight.w500)),
          ],
          const SizedBox(height: 6),
          for (final sec in sections) _section(sec.$1, sec.$2, sec.$3),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: _button(Icons.map_rounded, 'View on map', filled: true, onTap: () => widget.onOpenLink(mapsUrl, s.name)),
              ),
              if (siteUrl != null) ...[
                const SizedBox(width: 8),
                Expanded(
                  child: _button(Icons.language_rounded, 'Website', filled: false,
                      onTap: () => widget.onOpenLink(siteUrl!, null)),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _header(_Look look, String subtitle, {required VoidCallback onTap}) {
    final r = _rating(s);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Row(
        children: [
          SizedBox(
            width: 58,
            height: 58,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned(
                  left: 4,
                  top: 4,
                  child: Container(
                    width: 52,
                    height: 52,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(16),
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [look.color.withValues(alpha: 0.08), look.color.withValues(alpha: 0.18)],
                      ),
                    ),
                    child: Icon(look.icon, size: 28, color: look.color),
                  ),
                ),
                Positioned(
                  left: -2,
                  top: -2,
                  child: Container(
                    width: 23,
                    height: 23,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: look.color,
                      shape: BoxShape.circle,
                      border: Border.all(color: AppColors.background, width: 2),
                    ),
                    child: Text('${s.number}',
                        style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Colors.white)),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(s.name,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 17.5, height: 1.2, fontWeight: FontWeight.w700, color: AppColors.textPrimary)),
                if (subtitle.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(subtitle, style: const TextStyle(fontSize: 13, color: Color(0xFF6B7378))),
                ],
                if (r != null) ...[
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      const Icon(Icons.star_rounded, size: 16, color: AppColors.ratingGold),
                      const SizedBox(width: 3),
                      Text(r.value.toStringAsFixed(1),
                          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.textPrimary)),
                      if (r.count != null)
                        Text(' · ${_thousands(r.count!)} review${r.count == 1 ? '' : 's'}',
                            style: const TextStyle(fontSize: 12.5, color: Color(0xFF6B7378))),
                    ],
                  ),
                ],
              ],
            ),
          ),
          const Icon(Icons.chevron_right_rounded, size: 24, color: Color(0xFFA2AAAF)),
        ],
      ),
    );
  }

  static String _thousands(int n) =>
      n.toString().replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+$)'), (m) => '${m.group(1)},');

  Widget _facts({required VoidCallback onMap}) {
    final t = _travel(s.fieldStartingWith('travel from'));
    final o = _opening(s);
    final openColor = switch (o.state) {
      _OpenState.open => const Color(0xFF15803D),
      _OpenState.closingSoon => const Color(0xFFB45309),
      _OpenState.unknown => const Color(0xFF6B7378),
    };
    final openIcon = switch (o.state) {
      _OpenState.open => Icons.check_circle_rounded,
      _OpenState.closingSoon => Icons.error_outline_rounded,
      _OpenState.unknown => Icons.help_outline_rounded,
    };
    final cells = <Widget>[
      // The client asked for the map here instead of the arrival time (2026-12-22);
      // the times are in "Your Timetable" under the stops.
      _fact(Icons.map_rounded, 'Open', 'Map', onTap: onMap),
      _fact(Icons.hourglass_empty_rounded, s.field('time to spend') ?? '–', 'Stay'),
      _fact(t.walk ? Icons.directions_walk_rounded : Icons.directions_car_rounded, t.distance ?? t.minutes ?? '–',
          t.distance != null && t.minutes != null ? (t.walk ? '${t.minutes} walk' : t.minutes!) : 'Travel'),
      _fact(openIcon, o.value, o.label, color: openColor),
    ];
    return Container(
      decoration: BoxDecoration(color: const Color(0xFFF5F7F7), borderRadius: BorderRadius.circular(16)),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < cells.length; i++) ...[
              if (i > 0) const VerticalDivider(width: 1, thickness: 1, color: Color(0xFFE6EBEC)),
              Expanded(child: cells[i]),
            ],
          ],
        ),
      ),
    );
  }

  Widget _fact(IconData icon, String value, String label, {Color? color, VoidCallback? onTap}) {
    final cell = Padding(
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 3),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 19, color: color ?? AppColors.brandGreen),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(value,
                maxLines: 1,
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: color ?? AppColors.textPrimary)),
          ),
          const SizedBox(height: 1),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(label, maxLines: 1, style: const TextStyle(fontSize: 10.5, color: Color(0xFF80888D))),
          ),
        ],
      ),
    );
    if (onTap == null) return cell;
    return InkWell(onTap: onTap, borderRadius: BorderRadius.circular(16), child: cell);
  }

  Widget _section(String title, IconData icon, String body) {
    final open = !_closed.contains(title);
    return Container(
      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: Color(0xFFEEF1F2)))),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: () => setState(() => open ? _closed.add(title) : _closed.remove(title)),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 2),
              child: Row(
                children: [
                  Icon(icon, size: 20, color: AppColors.brandGreen),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(title,
                        style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: AppColors.textPrimary)),
                  ),
                  AnimatedRotation(
                    turns: open ? 0.5 : 0,
                    duration: const Duration(milliseconds: 200),
                    child: const Icon(Icons.expand_more_rounded, size: 22, color: Color(0xFFA2AAAF)),
                  ),
                ],
              ),
            ),
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOut,
            alignment: Alignment.topCenter,
            child: open
                ? Padding(
                    padding: const EdgeInsets.fromLTRB(32, 0, 4, 12),
                    child: MarkdownBody(
                      data: body,
                      styleSheet: MarkdownStyleSheet(
                        p: const TextStyle(fontSize: 14, height: 1.45, color: Color(0xFF2B3237)),
                        em: const TextStyle(fontSize: 12.5, color: Color(0xFF80888D), fontStyle: FontStyle.normal),
                        a: const TextStyle(color: AppColors.brandGreen, fontWeight: FontWeight.w700),
                      ),
                      onTapLink: (text, href, title) {
                        if (href != null && (href.startsWith('https://') || href.startsWith('http://'))) {
                          widget.onOpenLink(href, text);
                        }
                      },
                    ),
                  )
                : const SizedBox(width: double.infinity),
          ),
        ],
      ),
    );
  }

  Widget _button(IconData icon, String label, {required bool filled, required VoidCallback onTap}) {
    return Material(
      color: filled ? AppColors.brandGreen : AppColors.brandGreen.withValues(alpha: 0.08),
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 19, color: filled ? Colors.white : AppColors.brandGreen),
              const SizedBox(width: 6),
              Text(label,
                  style: TextStyle(
                      fontSize: 14, fontWeight: FontWeight.w600, color: filled ? Colors.white : AppColors.brandGreen)),
            ],
          ),
        ),
      ),
    );
  }
}
