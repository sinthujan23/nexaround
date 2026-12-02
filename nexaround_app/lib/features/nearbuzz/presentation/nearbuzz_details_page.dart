import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:nexaround_app/core/utils/contact_launcher.dart';
import 'package:nexaround_app/features/nearbuzz/data/nearbuzz_service.dart';
import 'package:nexaround_app/features/nearbuzz/presentation/nearbuzz_format.dart';
import 'package:nexaround_app/features/nearbuzz/presentation/nearbuzz_widgets.dart';

Future<void> openNearbuzzDetails(BuildContext context, NearbuzzItem item) => Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => NearbuzzDetailsPage(item: item)),
    );

/// One listing, full screen (idea B): the photo on top, a white sheet over
/// it with when / distance / where, and the price with Book (events) or
/// Get this offer (offers) fixed at the bottom.
class NearbuzzDetailsPage extends StatelessWidget {
  const NearbuzzDetailsPage({super.key, required this.item});

  final NearbuzzItem item;

  void _directions() {
    final i = item;
    if (i.lat == null || i.lng == null) return;
    ContactLauncher.website('https://www.google.com/maps/dir/?api=1&destination=${i.lat},${i.lng}');
  }

  @override
  Widget build(BuildContext context) {
    final i = item;
    final h = MediaQuery.of(context).size.height;
    final heroH = (h * 0.44).clamp(280.0, 420.0);
    final (whenTop, whenSub) = NearbuzzFormat.whenLines(i);
    final distance = NearbuzzFormat.distanceLine(i);
    final price = NearbuzzFormat.price(i);
    final bottomPad = MediaQuery.of(context).padding.bottom;

    String priceLabel;
    String priceValue;
    if (i.isEvent) {
      priceLabel = 'Tickets';
      priceValue = price ?? 'See page';
    } else {
      priceLabel = 'Offer';
      priceValue = i.discountPercent != null ? '${i.discountPercent}% off' : (price ?? 'See page');
    }

    return Scaffold(
      backgroundColor: Colors.white,
      body: Stack(children: [
        SizedBox(height: heroH + 40, width: double.infinity, child: NearbuzzPhoto(item: i, iconSize: 64)),
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          height: 120,
          child: const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0x55000000), Colors.transparent],
              ),
            ),
          ),
        ),
        Positioned.fill(
          child: SingleChildScrollView(
            padding: EdgeInsets.only(top: heroH, bottom: 110 + bottomPad),
            child: Container(
              constraints: BoxConstraints(minHeight: h - heroH),
              decoration: const BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.vertical(top: Radius.circular(30)),
              ),
              padding: const EdgeInsets.fromLTRB(22, 22, 22, 12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                _pill(i.category ?? (i.isEvent ? 'Event' : 'Food offer')),
                const SizedBox(height: 8),
                Text(i.title,
                    style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800, color: NB.ink, height: 1.15)),
                const SizedBox(height: 6),
                _checked(i),
                const SizedBox(height: 16),
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(child: _tile(i.isEvent ? 'When' : 'Valid', whenTop, whenSub)),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _tile('Distance', distance, null,
                        action: (i.lat != null && i.lng != null) ? 'Directions' : null, onAction: _directions),
                  ),
                ]),
                const SizedBox(height: 10),
                _tile('Where', [if (i.chainOffer) 'Nearest:', i.venue ?? i.town ?? '—'].join(' '),
                    i.address ?? (i.townOnly ? 'In ${i.town} (exact place not on the page)' : i.town)),
                if (!i.isEvent && i.couponCode != null) ...[
                  const SizedBox(height: 12),
                  _CopyCode(code: i.couponCode!),
                ],
                if (i.description != null) ...[
                  const SizedBox(height: 16),
                  Text(i.description!, style: const TextStyle(fontSize: 14.5, color: NB.muted, height: 1.5)),
                ],
                if (i.conditions != null) ...[
                  const SizedBox(height: 14),
                  const Text('Conditions', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: NB.ink)),
                  const SizedBox(height: 4),
                  Text(i.conditions!, style: const TextStyle(fontSize: 13.5, color: NB.muted, height: 1.45)),
                ],
                const SizedBox(height: 18),
                const Text(
                  'Read from a public web page — confirm with the venue before you go.',
                  style: TextStyle(fontSize: 11.5, color: NB.muted),
                ),
              ]),
            ),
          ),
        ),
        Positioned(
          top: MediaQuery.of(context).padding.top + 8,
          left: 16,
          child: _circle(Icons.arrow_back_ios_new_rounded, () => Navigator.of(context).maybePop()),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: Container(
            padding: EdgeInsets.fromLTRB(20, 14, 20, 14 + bottomPad),
            decoration: const BoxDecoration(
              color: Colors.white,
              border: Border(top: BorderSide(color: NB.line)),
            ),
            child: Row(children: [
              Flexible(
                child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(priceLabel, style: const TextStyle(fontSize: 11.5, color: NB.muted)),
                  Text(priceValue,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: NB.ink)),
                ]),
              ),
              const SizedBox(width: 14),
              SizedBox(
                height: 52,
                width: 190,
                child: FilledButton(
                  onPressed: () => ContactLauncher.website(i.bookingUrl ?? i.sourceUrl),
                  style: FilledButton.styleFrom(
                    backgroundColor: NB.teal,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                    textStyle: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5),
                  ),
                  child: Text(i.isEvent ? 'Book tickets' : 'Get this offer'),
                ),
              ),
            ]),
          ),
        ),
      ]),
    );
  }

  static Widget _pill(String text) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(color: NB.tealTint, borderRadius: BorderRadius.circular(20)),
        child: Text(text, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: NB.teal)),
      );

  Widget _checked(NearbuzzItem i) => GestureDetector(
        onTap: () => ContactLauncher.website(i.sourceUrl),
        child: Row(children: [
          const Icon(Icons.verified_outlined, size: 15, color: NB.teal),
          const SizedBox(width: 6),
          Flexible(
            child: Text.rich(
              TextSpan(children: [
                TextSpan(text: '${NearbuzzFormat.checked(i.checkedAt)} on '),
                TextSpan(
                  text: i.sourceSite ?? 'the source page',
                  style: const TextStyle(color: NB.teal, fontWeight: FontWeight.w600, decoration: TextDecoration.underline),
                ),
              ]),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12.5, color: NB.muted),
            ),
          ),
        ]),
      );

  static Widget _tile(String label, String top, String? sub, {String? action, VoidCallback? onAction}) => Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(12, 11, 12, 12),
        decoration: BoxDecoration(color: const Color(0xFFF6F8F9), borderRadius: BorderRadius.circular(16)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: const TextStyle(fontSize: 11.5, color: NB.muted, fontWeight: FontWeight.w600)),
          const SizedBox(height: 2),
          Text(top, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: NB.ink)),
          if (sub != null && sub.isNotEmpty)
            Text(sub, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: NB.ink)),
          if (action != null)
            GestureDetector(
              onTap: onAction,
              child: Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(action, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: NB.teal)),
              ),
            ),
        ]),
      );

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
