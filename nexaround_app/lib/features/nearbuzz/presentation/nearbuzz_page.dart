import 'package:flutter/material.dart';
import 'package:nexaround_app/core/services/feature_tracker.dart';
import 'package:nexaround_app/features/nearbuzz/data/nearbuzz_service.dart';
import 'package:nexaround_app/features/nearbuzz/presentation/nearbuzz_details_page.dart';
import 'package:nexaround_app/features/nearbuzz/presentation/nearbuzz_widgets.dart';

Future<void> openNearbuzzPage(BuildContext context) => Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const NearbuzzPage()),
    );

/// NearBuzz, "Magazine" layout (idea B, picked 2026-12-02): events within
/// 20 km for the next five days as big swipeable photo cards, then food
/// offers as coupon cards — still exactly the client's two sections. Every
/// listing was read from a public web page that still said it when
/// "Checked … ago".
class NearbuzzPage extends StatefulWidget {
  const NearbuzzPage({super.key});

  @override
  State<NearbuzzPage> createState() => _NearbuzzPageState();
}

class _NearbuzzPageState extends State<NearbuzzPage> with TracksFeature<NearbuzzPage> {
  @override
  String get trackedFeature => AppFeature.nearbuzz;

  static const _offersShown = 5;

  NearbuzzResult? _result;
  bool _loading = true;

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
      if (r != null) _result = r;
    });
    if (r != null) NearbuzzService.markShown(r);
  }

  void _seeAll(String title, List<NearbuzzItem> items) => Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => NearbuzzListPage(title: title, items: items)),
      );

  @override
  Widget build(BuildContext context) {
    final r = _result;
    return Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          color: NB.teal,
          onRefresh: () => _load(force: true),
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.only(bottom: 32),
            children: [
              _header(r),
              ..._body(r),
            ],
          ),
        ),
      ),
    );
  }

  Widget _header(NearbuzzResult? r) {
    final place = r?.place;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 4, 20, 0),
      child: Row(children: [
        IconButton(
          onPressed: () => Navigator.of(context).maybePop(),
          icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 20, color: NB.ink),
        ),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('NearBuzz',
                style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800, color: NB.ink, letterSpacing: -0.5)),
            Text(
              '${place != null ? '$place · ' : ''}within 20 km · next 5 days',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13, color: NB.muted, fontWeight: FontWeight.w500),
            ),
          ]),
        ),
        if (place != null)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(color: const Color(0xFFF1F5F5), borderRadius: BorderRadius.circular(20)),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.place_outlined, size: 14, color: NB.teal),
              const SizedBox(width: 4),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 110),
                child: Text(place,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: NB.ink)),
              ),
            ]),
          ),
      ]),
    );
  }

  List<Widget> _body(NearbuzzResult? r) {
    if (r == null) {
      if (_loading) {
        return const [Padding(padding: EdgeInsets.only(top: 160), child: Center(child: CircularProgressIndicator(color: NB.teal)))];
      }
      return [_message(Icons.location_off_rounded, "We couldn't load NearBuzz",
          'NearBuzz needs your location and an internet connection. Pull down to try again.')];
    }
    if (r.off) {
      return [_message(Icons.hourglass_top_rounded, 'Coming soon', 'NearBuzz is not available on your account yet.')];
    }
    if (r.preparing && r.isEmpty) {
      return [_message(Icons.travel_explore_rounded, 'Looking around you…',
          'This is the first time we check this area. Finding and checking events and offers '
              'takes a few minutes — pull down to refresh soon.')];
    }
    final offers = r.offers.take(_offersShown).toList();
    return [
      NearbuzzSectionTitle(
        title: 'Events & Festivals',
        count: r.events.length,
        onSeeAll: r.events.length > 1 ? () => _seeAll('Events & Festivals', r.events) : null,
      ),
      if (r.events.isEmpty)
        _empty('No verified events found within 20 km for the next 5 days.')
      else
        SizedBox(
          height: 268,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 20),
            itemCount: r.events.length,
            separatorBuilder: (_, __) => const SizedBox(width: 12),
            itemBuilder: (_, n) => NearbuzzEventCard(
              item: r.events[n],
              onTap: () => openNearbuzzDetails(context, r.events[n]),
            ),
          ),
        ),
      NearbuzzSectionTitle(
        title: 'Restaurants & Food Offers',
        count: r.offers.length,
        onSeeAll: r.offers.length > _offersShown ? () => _seeAll('Restaurants & Food Offers', r.offers) : null,
      ),
      if (offers.isEmpty)
        _empty('No verified food offers found within 20 km for the next 5 days.')
      else
        ...offers.map((o) => Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
              child: NearbuzzCouponCard(item: o, onTap: () => openNearbuzzDetails(context, o)),
            )),
      const Padding(
        padding: EdgeInsets.fromLTRB(32, 14, 32, 0),
        child: Text(
          'Read from public web pages and checked against them. Details can change — '
          'always confirm with the venue before you go.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 11.5, color: NB.muted, height: 1.4),
        ),
      ),
    ];
  }

  Widget _empty(String text) => Container(
        margin: const EdgeInsets.symmetric(horizontal: 20),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(color: const Color(0xFFF6F8F9), borderRadius: BorderRadius.circular(16)),
        child: Text(text, style: const TextStyle(color: NB.muted, fontSize: 13.5)),
      );

  Widget _message(IconData icon, String title, String body) => Padding(
        padding: const EdgeInsets.fromLTRB(32, 110, 32, 32),
        child: Column(children: [
          Icon(icon, size: 48, color: NB.teal),
          const SizedBox(height: 14),
          Text(title,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: NB.ink)),
          const SizedBox(height: 8),
          Text(body, textAlign: TextAlign.center, style: const TextStyle(fontSize: 14, color: NB.muted, height: 1.45)),
        ]),
      );
}

/// "See all": every event (as photo cards) or every offer (as coupons).
class NearbuzzListPage extends StatelessWidget {
  const NearbuzzListPage({super.key, required this.title, required this.items});

  final String title;
  final List<NearbuzzItem> items;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        foregroundColor: NB.ink,
        elevation: 0,
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
      ),
      body: ListView.separated(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
        itemCount: items.length,
        separatorBuilder: (_, __) => const SizedBox(height: 12),
        itemBuilder: (_, n) {
          final i = items[n];
          return i.isEvent
              ? NearbuzzEventCard(item: i, width: null, height: 200, onTap: () => openNearbuzzDetails(context, i))
              : NearbuzzCouponCard(item: i, onTap: () => openNearbuzzDetails(context, i));
        },
      ),
    );
  }
}
