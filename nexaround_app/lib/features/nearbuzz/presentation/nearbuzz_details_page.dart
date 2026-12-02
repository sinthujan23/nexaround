import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:nexaround_app/core/utils/contact_launcher.dart';
import 'package:nexaround_app/features/nearbuzz/data/nearbuzz_service.dart';
import 'package:nexaround_app/features/nearbuzz/presentation/nearbuzz_format.dart';
import 'package:nexaround_app/features/nearbuzz/presentation/nearbuzz_widgets.dart';
import 'package:share_plus/share_plus.dart';

Future<void> openNearbuzzDetails(BuildContext context, NearbuzzItem item) => Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => NearbuzzDetailsPage(item: item)),
    );

/// One listing, "Poster" layout (D1, picked 2026-12-02): a big photo with
/// the category, title and date on it; under it a white sheet with the
/// venue + Directions, the price or offer, the coupon code, and one quiet
/// "Checked … on <site>" line; one full-width Book / Get this offer button
/// fixed at the bottom.
class NearbuzzDetailsPage extends StatelessWidget {
  const NearbuzzDetailsPage({super.key, required this.item});

  final NearbuzzItem item;

  void _directions() {
    final i = item;
    if (i.lat == null || i.lng == null) return;
    ContactLauncher.website('https://www.google.com/maps/dir/?api=1&destination=${i.lat},${i.lng}');
  }

  Future<void> _share(BuildContext buttonContext) async {
    final i = item;
    final box = buttonContext.findRenderObject() as RenderBox?;
    final when = NearbuzzFormat.when(i);
    final where = i.venue ?? i.town;
    final text = [
      i.title,
      [if (when.isNotEmpty) when, if (where != null) where].join(' · '),
      i.bookingUrl ?? i.sourceUrl,
      'Found on NexARound · NearBuzz',
    ].where((s) => s.isNotEmpty).join('\n');
    try {
      await SharePlus.instance.share(ShareParams(
        text: text,
        subject: i.title,
        sharePositionOrigin: box == null ? null : box.localToGlobal(Offset.zero) & box.size,
      ));
    } catch (e) {
      debugPrint('NearBuzz share failed: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final i = item;
    final mq = MediaQuery.of(context);
    final heroH = (mq.size.height * 0.56).clamp(320.0, 500.0);
    final bottomPad = mq.padding.bottom;
    final when = NearbuzzFormat.when(i);
    final whenLine = [if (when.isNotEmpty) when, if (i.isEvent && i.times != null) i.times!].join(' · ');
    final price = NearbuzzFormat.price(i);
    final place = i.venue ?? i.town;
    final km = NearbuzzFormat.km(i);
    final placeSub = km != null
        ? '$km away'
        : (i.townOnly && i.town != null ? 'In ${i.town}' : (i.distanceKm != null ? 'Very close' : null));
    final bookingSite = _host(i.bookingUrl);
    final sourceSite = i.sourceSite ?? _host(i.sourceUrl);
    final name = NearbuzzFormat.offerName(i);
    final offerLine = [if (i.discountPercent != null) '${i.discountPercent}% off', if (price != null) price].join(' · ');

    return Scaffold(
      backgroundColor: Colors.white,
      // StackFit.expand: the Stack fills the screen. Without it the Stack took
      // the photo's height, which put the Book bar under the photo and cut
      // the title and details off (client screenshot, 2026-12-02).
      body: Stack(fit: StackFit.expand, children: [
        SingleChildScrollView(
          padding: EdgeInsets.only(bottom: 96 + bottomPad),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            // The poster: photo, then title and date on a dark fade.
            SizedBox(
              height: heroH,
              child: Stack(fit: StackFit.expand, children: [
                NearbuzzPhoto(item: i, iconSize: 72),
                const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      stops: [0, 0.22, 0.5, 1],
                      colors: [Color(0x59000000), Colors.transparent, Colors.transparent, Color(0xD9000000)],
                    ),
                  ),
                ),
                Positioned(
                  left: 20,
                  right: 20,
                  bottom: 44,
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.2),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(i.category ?? (i.isEvent ? 'Event' : 'Food offer'),
                          style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700)),
                    ),
                    const SizedBox(height: 8),
                    Text(i.isEvent ? i.title : name,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            color: Colors.white, fontSize: 30, fontWeight: FontWeight.w800, height: 1.08)),
                    if (!i.isEvent && name != i.title)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(i.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: Colors.white.withValues(alpha: 0.92), fontSize: 15)),
                      ),
                    if (whenLine.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(whenLine,
                            style: TextStyle(color: Colors.white.withValues(alpha: 0.92), fontSize: 15)),
                      ),
                  ]),
                ),
              ]),
            ),
            // The white sheet, overlapping the photo's bottom edge.
            Transform.translate(
              offset: const Offset(0, -24),
              child: Container(
                decoration: const BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
                ),
                padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  if (place != null)
                    _Row(
                      icon: Icons.place_outlined,
                      title: [if (i.chainOffer) 'Nearest:', place].join(' '),
                      sub: [placeSub, if (i.address != null && i.address != place) i.address]
                          .whereType<String>()
                          .join(' · '),
                      action: (i.lat != null && i.lng != null) ? 'Directions' : null,
                      onAction: _directions,
                    ),
                  if (i.isEvent)
                    _Row(
                      icon: Icons.confirmation_number_outlined,
                      title: price ?? 'Tickets',
                      sub: bookingSite != null && bookingSite != sourceSite
                          ? 'Tickets on $bookingSite'
                          : 'See the page for tickets',
                    )
                  else
                    _Row(
                      icon: Icons.local_offer_outlined,
                      title: offerLine.isEmpty ? i.title : offerLine,
                      sub: [if (when.isNotEmpty) when, if (i.validDays != null) i.validDays!].join(' · '),
                    ),
                  if (!i.isEvent && i.couponCode != null) ...[
                    const SizedBox(height: 12),
                    _CopyCode(code: i.couponCode!),
                  ],
                  if (i.description != null && i.description!.trim() != i.title) ...[
                    const SizedBox(height: 14),
                    Text(i.description!, style: const TextStyle(fontSize: 14.5, color: NB.muted, height: 1.5)),
                  ],
                  if (i.conditions != null) ...[
                    const SizedBox(height: 12),
                    Text('Conditions: ${i.conditions!}',
                        style: const TextStyle(fontSize: 13, color: NB.muted, height: 1.45)),
                  ],
                  const SizedBox(height: 14),
                  GestureDetector(
                    onTap: () => ContactLauncher.website(i.sourceUrl),
                    child: Row(children: [
                      const Icon(Icons.verified_outlined, size: 16, color: NB.teal),
                      const SizedBox(width: 7),
                      Flexible(
                        child: Text.rich(
                          TextSpan(children: [
                            TextSpan(text: '${NearbuzzFormat.checked(i.checkedAt)} on '),
                            TextSpan(
                              text: sourceSite ?? 'the source page',
                              style: const TextStyle(
                                  color: NB.teal, fontWeight: FontWeight.w600, decoration: TextDecoration.underline),
                            ),
                          ]),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12.5, color: NB.muted),
                        ),
                      ),
                    ]),
                  ),
                  const SizedBox(height: 8),
                  const Text('Details can change — confirm with the venue before you go.',
                      style: TextStyle(fontSize: 11.5, color: Color(0xFF94A3B8))),
                ]),
              ),
            ),
          ]),
        ),
        // Back and share stay put while the page scrolls.
        Positioned(
          top: mq.padding.top + 8,
          left: 16,
          child: _circle(Icons.arrow_back_ios_new_rounded, () => Navigator.of(context).maybePop()),
        ),
        Positioned(
          top: mq.padding.top + 8,
          right: 16,
          child: Builder(builder: (b) => _circle(Icons.ios_share_rounded, () => _share(b))),
        ),
        // One full-width button.
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: Container(
            padding: EdgeInsets.fromLTRB(18, 12, 18, 12 + bottomPad),
            decoration: const BoxDecoration(color: Colors.white, border: Border(top: BorderSide(color: NB.line))),
            child: SizedBox(
              height: 54,
              child: FilledButton.icon(
                onPressed: () => ContactLauncher.website(i.bookingUrl ?? i.sourceUrl),
                icon: Icon(i.isEvent ? Icons.confirmation_number_outlined : Icons.local_offer_outlined, size: 20),
                label: Text(i.isEvent ? 'Book tickets' : 'Get this offer'),
                style: FilledButton.styleFrom(
                  backgroundColor: NB.teal,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                  textStyle: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                ),
              ),
            ),
          ),
        ),
      ]),
    );
  }

  static String? _host(String? url) {
    if (url == null) return null;
    final h = Uri.tryParse(url)?.host;
    if (h == null || h.isEmpty) return null;
    return h.startsWith('www.') ? h.substring(4) : h;
  }

  static Widget _circle(IconData icon, VoidCallback onTap) => Material(
        color: Colors.white.withValues(alpha: 0.92),
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: SizedBox(width: 40, height: 40, child: Icon(icon, size: 18, color: NB.ink)),
        ),
      );
}

/// One line of the sheet: teal icon, bold line, grey line, optional action.
class _Row extends StatelessWidget {
  const _Row({required this.icon, required this.title, this.sub, this.action, this.onAction});

  final IconData icon;
  final String title;
  final String? sub;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: Color(0xFFF1F5F9)))),
        child: Row(children: [
          Icon(icon, size: 22, color: NB.teal),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: NB.ink)),
              if (sub != null && sub!.isNotEmpty)
                Text(sub!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12.5, color: NB.muted)),
            ]),
          ),
          if (action != null)
            Material(
              color: NB.tealTint,
              borderRadius: BorderRadius.circular(20),
              child: InkWell(
                borderRadius: BorderRadius.circular(20),
                onTap: onAction,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    const Icon(Icons.directions_outlined, size: 15, color: NB.teal),
                    const SizedBox(width: 4),
                    Text(action!, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: NB.teal)),
                  ]),
                ),
              ),
            ),
        ]),
      );
}

class _CopyCode extends StatelessWidget {
  const _CopyCode({required this.code});

  final String code;

  @override
  Widget build(BuildContext context) => InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () {
          Clipboard.setData(ClipboardData(text: code));
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Code copied')));
        },
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: NB.amberTint,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: NB.amberLine),
          ),
          child: Row(children: [
            const Icon(Icons.local_offer_rounded, size: 18, color: NB.amber),
            const SizedBox(width: 8),
            Expanded(
              child: Text('Code  $code',
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: NB.amber, letterSpacing: 0.5)),
            ),
            const Text('Copy', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: NB.amber)),
          ]),
        ),
      );
}
