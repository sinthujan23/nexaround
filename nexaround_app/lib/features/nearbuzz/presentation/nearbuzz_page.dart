import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:nexaround_app/core/services/feature_tracker.dart';
import 'package:nexaround_app/core/utils/contact_launcher.dart';
import 'package:nexaround_app/features/nearbuzz/data/nearbuzz_service.dart';
import 'package:nexaround_app/features/nearbuzz/presentation/nearbuzz_format.dart';

const _teal = Color(0xFF00797B);
const _ink = Color(0xFF0F172A);
const _muted = Color(0xFF64748B);
const _amber = Color(0xFFF59E0B);
const _bg = Color(0xFFF6F8FA);

Future<void> openNearbuzzPage(BuildContext context) => Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const NearbuzzPage()),
    );

/// NearBuzz: events and food offers within 20 km, today and the next four
/// days, in exactly two sections (client's brief). Every listing was read
/// from a public web page that still said it when "Checked … ago".
class NearbuzzPage extends StatefulWidget {
  const NearbuzzPage({super.key});

  @override
  State<NearbuzzPage> createState() => _NearbuzzPageState();
}

class _NearbuzzPageState extends State<NearbuzzPage> with TracksFeature<NearbuzzPage> {
  @override
  String get trackedFeature => AppFeature.nearbuzz;

  NearbuzzResult? _result;
  bool _loading = true;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _showSaved();
    _load();
  }

  Future<void> _showSaved() async {
    final s = await NearbuzzService.saved();
    if (mounted && _result == null && s != null) setState(() => _result = s);
  }

  Future<void> _load({bool force = false}) async {
    final r = await NearbuzzService.load(force: force);
    if (!mounted) return;
    setState(() {
      _loading = false;
      _failed = r == null && _result == null;
      if (r != null) _result = r;
    });
    if (r != null) NearbuzzService.markShown(r);
  }

  @override
  Widget build(BuildContext context) {
    final r = _result;
    return Scaffold(
      backgroundColor: _bg,
      appBar: AppBar(
        backgroundColor: _bg,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        foregroundColor: _ink,
        titleSpacing: 0,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('NearBuzz', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 20, color: _ink)),
            Text(
              r?.place != null ? 'Within 20 km of ${r!.place} · next 5 days' : 'Within 20 km · next 5 days',
              style: const TextStyle(fontSize: 12.5, color: _muted, fontWeight: FontWeight.w500),
            ),
          ],
        ),
      ),
      body: RefreshIndicator(
        color: _teal,
        onRefresh: () => _load(force: true),
        child: _body(r),
      ),
    );
  }

  Widget _body(NearbuzzResult? r) {
    if (r == null) {
      if (_loading) return const Center(child: CircularProgressIndicator(color: _teal));
      return _message(
        Icons.location_off_rounded,
        _failed ? "We couldn't load NearBuzz" : 'Turn on location',
        'NearBuzz needs your location and an internet connection. Pull down to try again.',
      );
    }
    if (r.off) {
      return _message(Icons.hourglass_top_rounded, 'Coming soon', 'NearBuzz is not available on your account yet.');
    }
    if (r.preparing && r.isEmpty) {
      return _message(
        Icons.travel_explore_rounded,
        'Looking around you…',
        'This is the first time we check this area. Finding and checking events and offers '
            'takes a few minutes — pull down to refresh soon.',
      );
    }
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
      children: [
        _section('Events & Festivals', Icons.celebration_rounded, r.events,
            'No verified events found within 20 km for the next 5 days.'),
        const SizedBox(height: 22),
        _section('Restaurants & Food Offers', Icons.restaurant_rounded, r.offers,
            'No verified food offers found within 20 km for the next 5 days.'),
        const SizedBox(height: 18),
        const Text(
          'Read from public web pages and checked against them. Details can change — '
          'always confirm with the venue before you go.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 11.5, color: _muted, height: 1.4),
        ),
      ],
    );
  }

  Widget _section(String title, IconData icon, List<NearbuzzItem> items, String empty) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(children: [
          Icon(icon, color: _teal, size: 20),
          const SizedBox(width: 8),
          Expanded(child: Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: _ink))),
          if (items.isNotEmpty)
            Text('${items.length}', style: const TextStyle(fontWeight: FontWeight.w700, color: _muted)),
        ]),
        const SizedBox(height: 10),
        if (items.isEmpty)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16)),
            child: Text(empty, style: const TextStyle(color: _muted, fontSize: 13.5)),
          )
        else
          ...items.map((i) => Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: NearbuzzCard(item: i, onTap: () => showNearbuzzDetails(context, i)),
              )),
      ],
    );
  }

  Widget _message(IconData icon, String title, String body) => ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(32, 120, 32, 32),
        children: [
          Icon(icon, size: 48, color: _teal),
          const SizedBox(height: 14),
          Text(title, textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: _ink)),
          const SizedBox(height: 8),
          Text(body, textAlign: TextAlign.center, style: const TextStyle(fontSize: 14, color: _muted, height: 1.45)),
        ],
      );
}

/// One listing: picture, title, when, where, price or discount.
class NearbuzzCard extends StatelessWidget {
  const NearbuzzCard({super.key, required this.item, this.onTap, this.compact = false});

  final NearbuzzItem item;
  final VoidCallback? onTap;

  /// The Home pop-up's smaller rows.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final i = item;
    final size = compact ? 52.0 : 84.0;
    final price = NearbuzzFormat.price(i);
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(compact ? 14 : 16),
      child: InkWell(
        borderRadius: BorderRadius.circular(compact ? 14 : 16),
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.all(compact ? 8 : 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(compact ? 10 : 12),
                child: SizedBox(width: size, height: size, child: _image(i)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (!compact && (i.discountPercent != null || i.couponCode != null))
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Wrap(spacing: 6, children: [
                          if (i.discountPercent != null) _chip('${i.discountPercent}% off', _amber),
                          if (i.couponCode != null) _chip('Code ${i.couponCode}', _teal),
                        ]),
                      ),
                    Text(
                      compact && i.discountPercent != null ? '${i.discountPercent}% off · ${i.title}' : i.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: compact ? 13.5 : 15, fontWeight: FontWeight.w700, color: _ink, height: 1.25),
                    ),
                    const SizedBox(height: 3),
                    _line(Icons.event_rounded, [NearbuzzFormat.when(i), if (i.times != null && !compact) i.times!]
                        .where((s) => s.isNotEmpty)
                        .join(' · ')),
                    _line(i.chainOffer ? Icons.storefront_rounded : Icons.place_rounded,
                        (i.chainOffer ? 'Nearest: ' : '') + NearbuzzFormat.where(i)),
                    if (!compact && price != null) _line(Icons.sell_rounded, price),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _image(NearbuzzItem i) {
    final fallback = Container(
      color: const Color(0xFFE9F6F5),
      child: Icon(i.isEvent ? Icons.celebration_rounded : Icons.restaurant_rounded, color: _teal),
    );
    final url = i.imageUrl;
    if (url == null) return fallback;
    return CachedNetworkImage(
      imageUrl: url,
      fit: BoxFit.cover,
      placeholder: (_, __) => fallback,
      errorWidget: (_, __, ___) => fallback,
    );
  }

  Widget _line(IconData icon, String text) {
    if (text.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Row(children: [
        Icon(icon, size: 13, color: _muted),
        const SizedBox(width: 4),
        Expanded(
          child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: compact ? 12 : 12.5, color: _muted, fontWeight: FontWeight.w500)),
        ),
      ]),
    );
  }

  static Widget _chip(String text, Color c) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(color: c.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(20)),
        child: Text(text, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: c)),
      );
}

/// Everything known about one listing, with Book / Get offer and the source.
Future<void> showNearbuzzDetails(BuildContext context, NearbuzzItem i) {
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    showDragHandle: false,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
    builder: (ctx) {
      final price = NearbuzzFormat.price(i);
      Widget row(IconData icon, String label, String? value) {
        if (value == null || value.trim().isEmpty) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(icon, size: 18, color: _teal),
            const SizedBox(width: 10),
            Expanded(
              child: Text.rich(TextSpan(children: [
                TextSpan(text: '$label  ', style: const TextStyle(fontWeight: FontWeight.w700, color: _ink)),
                TextSpan(text: value, style: const TextStyle(color: _ink)),
              ]), style: const TextStyle(fontSize: 14, height: 1.35)),
            ),
          ]),
        );
      }

      return DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.72,
        maxChildSize: 0.92,
        minChildSize: 0.4,
        builder: (_, scroll) => ListView(
          controller: scroll,
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 28),
          children: [
            Center(
              child: Container(width: 40, height: 4,
                  decoration: BoxDecoration(color: const Color(0xFFCBD5E1), borderRadius: BorderRadius.circular(2))),
            ),
            const SizedBox(height: 14),
            if (i.imageUrl != null)
              ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: AspectRatio(
                  aspectRatio: 16 / 9,
                  child: CachedNetworkImage(imageUrl: i.imageUrl!, fit: BoxFit.cover,
                      errorWidget: (_, __, ___) => const ColoredBox(color: Color(0xFFE9F6F5))),
                ),
              ),
            const SizedBox(height: 14),
            Text(i.isEvent ? (i.category ?? 'Event') : (i.category ?? 'Food offer'),
                style: const TextStyle(color: _teal, fontWeight: FontWeight.w800, fontSize: 12.5)),
            const SizedBox(height: 4),
            Text(i.title, style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w800, color: _ink, height: 1.25)),
            if (i.description != null) ...[
              const SizedBox(height: 8),
              Text(i.description!, style: const TextStyle(fontSize: 14, color: _muted, height: 1.45)),
            ],
            const SizedBox(height: 16),
            row(Icons.event_rounded, i.isEvent ? 'When' : 'Valid', NearbuzzFormat.when(i)),
            row(Icons.schedule_rounded, 'Time', i.times),
            row(Icons.date_range_rounded, 'Days', i.validDays),
            row(Icons.place_rounded, 'Where',
                [if (i.chainOffer) 'Nearest outlet:', NearbuzzFormat.where(i)].join(' ')),
            row(Icons.map_rounded, 'Address', i.address),
            row(Icons.sell_rounded, i.isEvent ? 'Price' : 'Offer',
                [if (i.discountPercent != null) '${i.discountPercent}% off', if (price != null) price].join(' · ')),
            row(Icons.info_outline_rounded, 'Conditions', i.conditions),
            if (i.couponCode != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: OutlinedButton.icon(
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: i.couponCode!));
                    ScaffoldMessenger.of(ctx).showSnackBar(const SnackBar(content: Text('Code copied')));
                  },
                  icon: const Icon(Icons.copy_rounded, size: 18),
                  label: Text('Copy code ${i.couponCode}'),
                  style: OutlinedButton.styleFrom(foregroundColor: _teal, side: const BorderSide(color: _teal)),
                ),
              ),
            const SizedBox(height: 4),
            SizedBox(
              height: 50,
              child: FilledButton.icon(
                onPressed: () => ContactLauncher.website(i.bookingUrl ?? i.sourceUrl),
                icon: Icon(i.isEvent ? Icons.confirmation_number_rounded : Icons.local_offer_rounded),
                label: Text(i.isEvent ? 'Book / more details' : 'Get this offer'),
                style: FilledButton.styleFrom(
                  backgroundColor: _teal,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  textStyle: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Row(children: [
              const Icon(Icons.verified_rounded, size: 16, color: _teal),
              const SizedBox(width: 6),
              Expanded(
                child: GestureDetector(
                  onTap: () => ContactLauncher.website(i.sourceUrl),
                  child: Text.rich(TextSpan(children: [
                    TextSpan(text: '${NearbuzzFormat.checked(i.checkedAt)} on '),
                    TextSpan(
                      text: i.sourceSite ?? 'the source page',
                      style: const TextStyle(color: _teal, decoration: TextDecoration.underline),
                    ),
                  ]), style: const TextStyle(fontSize: 12.5, color: _muted)),
                ),
              ),
            ]),
          ],
        ),
      );
    },
  );
}
