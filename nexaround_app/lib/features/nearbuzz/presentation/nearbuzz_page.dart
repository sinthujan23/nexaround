import 'package:flutter/material.dart';
import 'package:nexaround_app/core/services/feature_tracker.dart';
import 'package:nexaround_app/features/nearbuzz/data/nearbuzz_service.dart';
import 'package:nexaround_app/features/nearbuzz/presentation/nearbuzz_details_page.dart';
import 'package:nexaround_app/features/nearbuzz/presentation/nearbuzz_format.dart';
import 'package:nexaround_app/features/nearbuzz/presentation/nearbuzz_widgets.dart';

Future<void> openNearbuzzPage(BuildContext context) => Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const NearbuzzPage()),
    );

/// NearBuzz, "less text" (2026-12-02, the user's mix of ideas 2 and 3):
/// day chips instead of reading dates; events with the next one big and two
/// smaller after; food offers as a row of photo tiles when there are 3 or
/// more, else as 1–2 small coupons. Cards say only the date/deal and the
/// name — the rest, and the "read from public web pages" note, are on the
/// details screen. Still the client's two sections: events and food offers
/// near the explorer (events 30 km, offers 20 km) for the next five days.
class NearbuzzPage extends StatefulWidget {
  const NearbuzzPage({super.key});

  @override
  State<NearbuzzPage> createState() => _NearbuzzPageState();
}

enum _Day { all, today, tomorrow, weekend }

class _NearbuzzPageState extends State<NearbuzzPage> with TracksFeature<NearbuzzPage> {
  @override
  String get trackedFeature => AppFeature.nearbuzz;

  /// From this many offers on they show as a row of photo tiles (idea 2).
  static const _tilesFrom = 3;

  NearbuzzResult? _result;
  bool _loading = true;
  _Day _day = _Day.all;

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

  // ── Day chips ─────────────────────────────────────────────────────────────

  static DateTime _today() {
    final n = DateTime.now();
    return DateTime(n.year, n.month, n.day);
  }

  /// Saturdays and Sundays inside the five days NearBuzz covers.
  static List<DateTime> _weekend() => List.generate(5, (n) => _today().add(Duration(days: n)))
      .where((d) => d.weekday == DateTime.saturday || d.weekday == DateTime.sunday)
      .toList();

  List<NearbuzzItem> _pick(List<NearbuzzItem> list) {
    final days = switch (_day) {
      _Day.all => const <DateTime>[],
      _Day.today => [_today()],
      _Day.tomorrow => [_today().add(const Duration(days: 1))],
      _Day.weekend => _weekend(),
    };
    if (_day == _Day.all) return list;
    return list.where((i) => days.any((d) => NearbuzzFormat.isOn(i, d))).toList();
  }

  String get _dayWords => switch (_day) {
        _Day.all => 'nearby',
        _Day.today => 'today',
        _Day.tomorrow => 'tomorrow',
        _Day.weekend => 'this weekend',
      };

  void _seeAll(String title, List<NearbuzzItem> items) => Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => NearbuzzListPage(title: title, items: items)),
      );

  // ── Build ─────────────────────────────────────────────────────────────────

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
            children: [_header(r), ..._body(r)],
          ),
        ),
      ),
    );
  }

  Widget _header(NearbuzzResult? r) => Padding(
        padding: const EdgeInsets.fromLTRB(8, 4, 20, 0),
        child: Row(children: [
          IconButton(
            onPressed: () => Navigator.of(context).maybePop(),
            icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 20, color: NB.ink),
          ),
          const Expanded(
            child: Text('NearBuzz',
                style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800, color: NB.ink, letterSpacing: -0.5)),
          ),
          if (r?.place != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(color: const Color(0xFFF1F5F5), borderRadius: BorderRadius.circular(20)),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.place_outlined, size: 14, color: NB.teal),
                const SizedBox(width: 4),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 120),
                  child: Text(r!.place!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: NB.ink)),
                ),
              ]),
            ),
        ]),
      );

  Widget _chips() {
    final chips = <(_Day, String)>[
      (_Day.all, 'All'),
      (_Day.today, 'Today'),
      (_Day.tomorrow, 'Tomorrow'),
      if (_weekend().isNotEmpty) (_Day.weekend, 'Weekend'),
    ];
    return SizedBox(
      height: 38,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        itemCount: chips.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (_, n) {
          final (day, label) = chips[n];
          final on = day == _day;
          return GestureDetector(
            onTap: () => setState(() => _day = day),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              padding: const EdgeInsets.symmetric(horizontal: 15),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: on ? NB.ink : const Color(0xFFF1F5F5),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Text(label,
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: on ? Colors.white : NB.ink)),
            ),
          );
        },
      ),
    );
  }

  List<Widget> _body(NearbuzzResult? r) {
    if (r == null) {
      if (_loading) {
        return const [
          Padding(padding: EdgeInsets.only(top: 160), child: Center(child: CircularProgressIndicator(color: NB.teal))),
        ];
      }
      return [_message(Icons.location_off_rounded, "We couldn't load NearBuzz",
          'NearBuzz needs your location and an internet connection. Pull down to try again.')];
    }
    if (r.off) {
      return [_message(Icons.hourglass_top_rounded, 'Coming soon', 'NearBuzz is not available on your account yet.')];
    }
    if (r.isEmpty) {
      // Nothing here (yet): the two sections as empty boxes, one short line each.
      final looking = r.preparing;
      return [
        const SizedBox(height: 4),
        const NearbuzzSectionTitle(title: 'Events', count: 0),
        NearbuzzEmptyBox(
          icon: Icons.celebration_outlined,
          text: looking ? 'Looking for events…' : 'No events nearby',
        ),
        const NearbuzzSectionTitle(title: 'Food offers', count: 0),
        NearbuzzEmptyBox(
          icon: Icons.local_offer_outlined,
          text: looking ? 'Looking for promotions…' : 'No promotions nearby',
        ),
      ];
    }
    final events = _pick(r.events);
    final offers = _pick(r.offers);
    return [
      const SizedBox(height: 10),
      _chips(),
      NearbuzzSectionTitle(
        title: 'Events',
        count: events.length,
        onSeeAll: events.length > 3 ? () => _seeAll('Events', events) : null,
      ),
      ..._events(events),
      NearbuzzSectionTitle(
        title: 'Food offers',
        count: offers.length,
        onSeeAll: offers.length >= _tilesFrom ? () => _seeAll('Food offers', offers) : null,
      ),
      _offers(offers),
    ];
  }

  /// The next event big, the two after it smaller (idea 3).
  List<Widget> _events(List<NearbuzzItem> events) {
    if (events.isEmpty) {
      return [NearbuzzEmptyBox(icon: Icons.celebration_outlined, text: 'No events $_dayWords')];
    }
    final more = events.skip(1).take(2).toList();
    return [
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: NearbuzzEventCard(item: events.first, onTap: () => openNearbuzzDetails(context, events.first)),
      ),
      if (more.isNotEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
          child: Row(children: [
            for (var n = 0; n < more.length; n++) ...[
              if (n > 0) const SizedBox(width: 10),
              Expanded(
                child: NearbuzzEventCard(
                  item: more[n],
                  big: false,
                  height: 150,
                  onTap: () => openNearbuzzDetails(context, more[n]),
                ),
              ),
            ],
          ]),
        ),
    ];
  }

  /// 3 or more: a row of photo tiles (idea 2). 1–2: small coupons (idea 3).
  Widget _offers(List<NearbuzzItem> offers) {
    if (offers.isEmpty) {
      return NearbuzzEmptyBox(icon: Icons.local_offer_outlined, text: 'No promotions $_dayWords');
    }
    if (offers.length >= _tilesFrom) {
      return SizedBox(
        height: 204,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 20),
          itemCount: offers.length,
          separatorBuilder: (_, __) => const SizedBox(width: 12),
          itemBuilder: (_, n) => NearbuzzOfferTile(
            item: offers[n],
            onTap: () => openNearbuzzDetails(context, offers[n]),
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        for (var n = 0; n < offers.length; n++) ...[
          if (n > 0) const SizedBox(width: 10),
          Expanded(
            child: NearbuzzOfferMini(item: offers[n], onTap: () => openNearbuzzDetails(context, offers[n])),
          ),
        ],
      ]),
    );
  }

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

/// "See all": every event as a big photo card, or every offer as a photo
/// tile in two columns.
class NearbuzzListPage extends StatelessWidget {
  const NearbuzzListPage({super.key, required this.title, required this.items});

  final String title;
  final List<NearbuzzItem> items;

  @override
  Widget build(BuildContext context) {
    final events = items.isNotEmpty && items.first.isEvent;
    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        foregroundColor: NB.ink,
        elevation: 0,
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
      ),
      body: events
          ? ListView.separated(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
              itemCount: items.length,
              separatorBuilder: (_, __) => const SizedBox(height: 12),
              itemBuilder: (_, n) => NearbuzzEventCard(
                item: items[n],
                height: 220,
                onTap: () => openNearbuzzDetails(context, items[n]),
              ),
            )
          : GridView.builder(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                mainAxisSpacing: 18,
                crossAxisSpacing: 12,
                childAspectRatio: 0.74,
              ),
              itemCount: items.length,
              itemBuilder: (_, n) => NearbuzzOfferTile(
                item: items[n],
                size: null,
                onTap: () => openNearbuzzDetails(context, items[n]),
              ),
            ),
    );
  }
}
