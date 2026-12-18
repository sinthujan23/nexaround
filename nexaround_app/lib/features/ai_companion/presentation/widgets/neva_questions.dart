import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:nexaround_app/app/theme/app_colors.dart';
import 'package:nexaround_app/core/services/neva_service.dart';

/// The ready-made questions in the Neva chat (client's list, design "B",
/// 2026-12-17): the welcome, the category buttons above the typing box, the
/// question list they open, the "All" sheet, and the listening panel.

const Color nevaInk = Color(0xFF1C2B2B);
const Color nevaGrey = Color(0xFF5A6A6A);
const Color nevaPage = Color(0xFFF5F8F8);

const List<BoxShadow> nevaCardShadow = [
  BoxShadow(color: Color(0x0D102828), blurRadius: 10, offset: Offset(0, 2)),
];

/// The icon and colours of a category, by the icon key the backend sends.
typedef NevaCategoryStyle = ({IconData icon, Color background, Color color});

NevaCategoryStyle nevaCategoryStyle(String key) => switch (key) {
      'restaurant' => _style(Icons.restaurant_rounded, 0xFFFFF1F1, 0xFFD6453D),
      'cafe' => _style(Icons.local_cafe_rounded, 0xFFF8F1EA, 0xFF8A5A2B),
      'taxi' => _style(Icons.local_taxi_rounded, 0xFFFFF8E1, 0xFFC98A00),
      'luggage' => _style(Icons.luggage_rounded, 0xFFE6F4F4, 0xFF007A7C),
      'hotel' => _style(Icons.hotel_rounded, 0xFFF1F7FF, 0xFF2F6FD0),
      'attractions' => _style(Icons.attractions_rounded, 0xFFFFF4E6, 0xFFD97706),
      'shopping' => _style(Icons.shopping_bag_rounded, 0xFFF3EEFF, 0xFF7048C6),
      'delivery' => _style(Icons.delivery_dining_rounded, 0xFFFFF4E6, 0xFFC2571A),
      'repair' => _style(Icons.build_rounded, 0xFFEEF2F5, 0xFF4A6072),
      'health' => _style(Icons.local_pharmacy_rounded, 0xFFEAF8EF, 0xFF2E8B57),
      'family' => _style(Icons.child_care_rounded, 0xFFFFF1F8, 0xFFC2478A),
      'heart' => _style(Icons.favorite_rounded, 0xFFFFF0F3, 0xFFD6336C),
      'backpack' => _style(Icons.backpack_rounded, 0xFFEEF6E9, 0xFF4C8B2B),
      'work' => _style(Icons.work_rounded, 0xFFEEF2F5, 0xFF4A6072),
      'emergency' => _style(Icons.emergency_rounded, 0xFFFDECEC, 0xFFD32F2F),
      'gem' => _style(Icons.diamond_rounded, 0xFFE9F7FB, 0xFF1787A6),
      'hiking' => _style(Icons.hiking_rounded, 0xFFEEF8EA, 0xFF4C8B2B),
      'pets' => _style(Icons.pets_rounded, 0xFFFBF2E7, 0xFFA86A1C),
      'translate' => _style(Icons.translate_rounded, 0xFFE9F7FB, 0xFF1787A6),
      'events' => _style(Icons.celebration_rounded, 0xFFF9EEFF, 0xFF9B3FC9),
      'laundry' => _style(Icons.local_laundry_service_rounded, 0xFFEAF3FF, 0xFF2F6FD0),
      'key' => _style(Icons.key_rounded, 0xFFF4F1FF, 0xFF5E4BB6),
      'map' => _style(Icons.map_rounded, 0xFFE6F4F4, 0xFF007A7C),
      'groups' => _style(Icons.groups_rounded, 0xFFF1F7FF, 0xFF2F6FD0),
      'sell' => _style(Icons.sell_rounded, 0xFFEAF8EF, 0xFF2E8B57),
      'store' => _style(Icons.storefront_rounded, 0xFFF3EEFF, 0xFF7048C6),
      'bolt' => _style(Icons.bolt_rounded, 0xFFFFF8E1, 0xFFC98A00),
      'offer' => _style(Icons.local_offer_rounded, 0xFFFFF0F3, 0xFFD6336C),
      _ => _style(Icons.auto_awesome_rounded, 0xFFE6F4F4, 0xFF007A7C),
    };

NevaCategoryStyle _style(IconData icon, int background, int color) =>
    (icon: icon, background: Color(background), color: Color(color));

/// A category's icon on its soft coloured square.
class NevaCategoryTile extends StatelessWidget {
  final NevaCategoryStyle style;
  final double size;

  const NevaCategoryTile(this.style, {super.key, this.size = 40});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: style.background,
        borderRadius: BorderRadius.circular(size * 0.32),
      ),
      child: Icon(style.icon, size: size * 0.5, color: style.color),
    );
  }
}

/// Neva's picture in a thin teal ring.
class NevaAvatar extends StatelessWidget {
  final double size;

  const NevaAvatar(this.size, {super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: Colors.white,
        border: Border.all(color: AppColors.brandGreen.withValues(alpha: 0.25), width: 1.5),
      ),
      child: ClipOval(
        child: Image.asset(
          'assets/images/neva_avatar.png',
          fit: BoxFit.cover,
          errorBuilder: (context, error, stackTrace) => ColoredBox(
            color: AppColors.brandGreen,
            child: Icon(Icons.face_5_rounded, color: Colors.white, size: size * 0.5),
          ),
        ),
      ),
    );
  }
}

/// What an empty chat shows: Neva, and a few questions to start with.
class NevaWelcome extends StatelessWidget {
  final NevaQuestions questions;

  /// Off while a question list is open below, which needs the room.
  final bool showQuestions;
  final ValueChanged<NevaQuestion> onQuestion;

  const NevaWelcome({
    super.key,
    required this.questions,
    required this.showQuestions,
    required this.onQuestion,
  });

  @override
  Widget build(BuildContext context) {
    // Called popular only when they are: before people have tapped enough
    // questions, one from each of the first three categories is suggested.
    final popular = questions.popular;
    final cards = popular.isNotEmpty
        ? popular
        : [for (final c in questions.categories.take(3)) c.questions.first];

    return SingleChildScrollView(
      primary: false,
      padding: const EdgeInsets.fromLTRB(16, 28, 16, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Center(child: NevaAvatar(96)),
          const SizedBox(height: 14),
          const Text(
            "Hi, I'm Neva ✨",
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 26,
              fontWeight: FontWeight.w800,
              color: AppColors.charcoal,
              letterSpacing: -0.5,
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            'What do you need today?',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 16, color: nevaGrey),
          ),
          if (showQuestions && cards.isNotEmpty) ...[
            const SizedBox(height: 26),
            Padding(
              padding: const EdgeInsets.only(left: 2),
              child: Text(
                popular.isNotEmpty ? 'Popular questions' : 'Try asking',
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: nevaGrey,
                ),
              ),
            ),
            for (final q in cards) _card(q),
          ],
        ],
      ),
    );
  }

  Widget _card(NevaQuestion question) {
    return Container(
      margin: const EdgeInsets.only(top: 10),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        boxShadow: nevaCardShadow,
      ),
      child: Material(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: () => onQuestion(question),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              children: [
                NevaCategoryTile(
                  nevaCategoryStyle(questions.categoryOf(question)?.icon ?? ''),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    question.text,
                    style: const TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w600,
                      color: nevaInk,
                      height: 1.3,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                const Icon(Icons.north_east_rounded, size: 17, color: AppColors.brandGreen),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// One rounded button above the typing box.
class NevaChip extends StatelessWidget {
  final String label;
  final IconData? icon;
  final Color? iconColor;
  final Color background;
  final Color textColor;
  final VoidCallback onTap;

  const NevaChip({
    super.key,
    required this.label,
    required this.onTap,
    this.icon,
    this.iconColor,
    this.background = const Color(0xFFEFF4F4),
    this.textColor = nevaInk,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: background,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.fromLTRB(icon == null ? 15 : 12, 10, 15, 10),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 18, color: iconColor ?? textColor),
                const SizedBox(width: 7),
              ],
              Text(
                label,
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: textColor),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The buttons side by side, scrolling sideways.
class NevaChipRow extends StatelessWidget {
  final List<Widget> chips;

  const NevaChipRow({super.key, required this.chips});

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        children: [
          for (var i = 0; i < chips.length; i++) ...[
            if (i > 0) const SizedBox(width: 8),
            chips[i],
          ],
        ],
      ),
    );
  }
}

/// "All" and one button per category. The open one is teal and is brought
/// into view, as it may have been picked in the "All" sheet.
class NevaCategoryChips extends StatefulWidget {
  final List<NevaQuestionCategory> categories;
  final int? openId;
  final VoidCallback onAll;
  final ValueChanged<NevaQuestionCategory> onCategory;

  const NevaCategoryChips({
    super.key,
    required this.categories,
    required this.openId,
    required this.onAll,
    required this.onCategory,
  });

  @override
  State<NevaCategoryChips> createState() => _NevaCategoryChipsState();
}

class _NevaCategoryChipsState extends State<NevaCategoryChips> {
  final Map<int, GlobalKey> _keys = {};

  @override
  void didUpdateWidget(covariant NevaCategoryChips oldWidget) {
    super.didUpdateWidget(oldWidget);
    final id = widget.openId;
    if (id == null || id == oldWidget.openId) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final chip = _keys[id]?.currentContext;
      if (chip == null || !chip.mounted) return;
      Scrollable.ensureVisible(
        chip,
        alignment: 0.5,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    return NevaChipRow(
      chips: [
        NevaChip(
          label: 'All',
          icon: Icons.grid_view_rounded,
          background: AppColors.charcoal,
          textColor: Colors.white,
          onTap: widget.onAll,
        ),
        for (final c in widget.categories) _chip(c),
      ],
    );
  }

  Widget _chip(NevaQuestionCategory category) {
    final open = category.id == widget.openId;
    final style = nevaCategoryStyle(category.icon);
    return NevaChip(
      key: _keys.putIfAbsent(category.id, () => GlobalKey()),
      label: category.shortName,
      icon: style.icon,
      iconColor: open ? Colors.white : style.color,
      background: open ? AppColors.brandGreen : const Color(0xFFEFF4F4),
      textColor: open ? Colors.white : nevaInk,
      onTap: () => widget.onCategory(category),
    );
  }
}

/// The questions of one category, opened between the buttons and the typing box.
class NevaQuestionPanel extends StatefulWidget {
  final NevaQuestionCategory category;
  final double maxHeight;
  final VoidCallback onClose;
  final ValueChanged<NevaQuestion> onQuestion;

  const NevaQuestionPanel({
    super.key,
    required this.category,
    required this.maxHeight,
    required this.onClose,
    required this.onQuestion,
  });

  @override
  State<NevaQuestionPanel> createState() => _NevaQuestionPanelState();
}

class _NevaQuestionPanelState extends State<NevaQuestionPanel>
    with SingleTickerProviderStateMixin {
  double _dragY = 0;
  bool _closing = false;
  late final AnimationController _snapBack;
  Animation<double>? _snapAnim;

  @override
  void initState() {
    super.initState();
    _snapBack = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 160),
    )..addListener(() {
        if (_snapAnim != null && mounted) {
          setState(() => _dragY = _snapAnim!.value);
        }
      });
  }

  @override
  void didUpdateWidget(covariant NevaQuestionPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.category.id != widget.category.id) {
      _closing = false;
      _dragY = 0;
    }
  }

  @override
  void dispose() {
    _snapBack.dispose();
    super.dispose();
  }

  void _triggerClose() {
    if (_closing) return;
    _closing = true;
    widget.onClose();
  }

  void _onDragUpdate(DragUpdateDetails details) {
    if (_closing) return;
    _snapBack.stop();
    final next = (_dragY + details.delta.dy).clamp(0.0, widget.maxHeight);
    if (next != _dragY) setState(() => _dragY = next);
  }

  void _onDragEnd(DragEndDetails details) {
    if (_closing) return;
    final velocity = details.velocity.pixelsPerSecond.dy;
    if (velocity > 280 || _dragY > 40) {
      _triggerClose();
      return;
    }
    if (_dragY > 0) {
      _snapAnim = Tween<double>(begin: _dragY, end: 0).animate(
        CurvedAnimation(parent: _snapBack, curve: Curves.easeOut),
      );
      _snapBack.forward(from: 0);
    }
  }

  bool _onListScroll(ScrollNotification notification) {
    if (_closing) return false;
    if (notification is OverscrollNotification &&
        notification.dragDetails != null &&
        notification.overscroll < -20) {
      _triggerClose();
    } else if (notification is ScrollUpdateNotification &&
        notification.dragDetails != null &&
        notification.metrics.pixels < -40) {
      _triggerClose();
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    return ClipRect(
      child: Transform.translate(
        offset: Offset(0, _dragY),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: widget.maxHeight),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onVerticalDragUpdate: _onDragUpdate,
                onVerticalDragEnd: _onDragEnd,
                onVerticalDragCancel: () => _onDragEnd(DragEndDetails()),
                child: InkWell(
                  onTap: _triggerClose,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(18, 8, 16, 6),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 36,
                          height: 4,
                          margin: const EdgeInsets.only(bottom: 8),
                          decoration: BoxDecoration(
                            color: const Color(0xFFD9DEDE),
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                widget.category.shortName,
                                style: const TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w800,
                                  color: AppColors.charcoal,
                                ),
                              ),
                            ),
                            const Icon(
                              Icons.keyboard_arrow_down_rounded,
                              size: 26,
                              color: Color(0xFF7A8A8A),
                              semanticLabel: 'Close',
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              Flexible(
                child: NotificationListener<ScrollNotification>(
                  onNotification: _onListScroll,
                  child: ListView.separated(
                    // A new list for each category, so it starts at its top.
                    key: ValueKey(widget.category.id),
                    primary: false,
                    shrinkWrap: true,
                    padding: EdgeInsets.zero,
                    itemCount: widget.category.questions.length,
                    separatorBuilder: (context, index) => const Divider(
                      height: 1,
                      thickness: 1,
                      indent: 18,
                      endIndent: 18,
                      color: Color(0xFFEEF2F2),
                    ),
                    itemBuilder: (context, index) {
                      final question = widget.category.questions[index];
                      return _NevaQuestionRow(
                        question: question,
                        onTap: () => widget.onQuestion(question),
                      );
                    },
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

/// Animates [NevaQuestionPanel] sliding up on open and sliding down on close,
/// keeping the closing category visible until the collapse finishes.
class NevaQuestionDrawer extends StatefulWidget {
  final NevaQuestionCategory? category;
  final double maxHeight;
  final VoidCallback onClose;
  final ValueChanged<NevaQuestion> onQuestion;

  const NevaQuestionDrawer({
    super.key,
    required this.category,
    required this.maxHeight,
    required this.onClose,
    required this.onQuestion,
  });

  @override
  State<NevaQuestionDrawer> createState() => _NevaQuestionDrawerState();
}

class _NevaQuestionDrawerState extends State<NevaQuestionDrawer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _curve;
  NevaQuestionCategory? _shown;
  int _openSeq = 0;

  bool get _shouldShow => widget.category != null && widget.maxHeight >= 120;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
    )..addStatusListener((status) {
        if (status == AnimationStatus.dismissed && mounted && !_shouldShow) {
          setState(() => _shown = null);
        }
      });
    _curve = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    if (_shouldShow) {
      _shown = widget.category;
      _controller.value = 1;
    }
  }

  @override
  void didUpdateWidget(covariant NevaQuestionDrawer oldWidget) {
    super.didUpdateWidget(oldWidget);
    final wasShowing = oldWidget.category != null && oldWidget.maxHeight >= 120;
    if (_shouldShow) {
      if (!wasShowing) _openSeq++;
      _shown = widget.category;
      _controller.forward();
    } else if (_shown != null) {
      _controller.reverse();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final shown = _shown;
    if (shown == null) return const SizedBox(width: double.infinity);
    return SizeTransition(
      sizeFactor: _curve,
      axis: Axis.vertical,
      axisAlignment: -1.0,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: NevaQuestionPanel(
          key: ValueKey(_openSeq),
          category: shown,
          maxHeight: math.max(120, widget.maxHeight),
          onClose: widget.onClose,
          onQuestion: widget.onQuestion,
        ),
      ),
    );
  }
}

class _NevaQuestionRow extends StatelessWidget {
  final NevaQuestion question;
  final VoidCallback onTap;

  /// The category's icon, in search results where they are mixed.
  final NevaCategoryStyle? style;

  const _NevaQuestionRow({required this.question, required this.onTap, this.style});

  @override
  Widget build(BuildContext context) {
    final style = this.style;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
        child: Row(
          children: [
            if (style != null) ...[
              NevaCategoryTile(style, size: 34),
              const SizedBox(width: 12),
            ],
            Expanded(
              child: Text(
                question.text,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w500,
                  color: nevaInk,
                  height: 1.35,
                ),
              ),
            ),
            const SizedBox(width: 10),
            const Icon(Icons.north_east_rounded, size: 17, color: AppColors.brandGreen),
          ],
        ),
      ),
    );
  }
}

/// What was picked in the "All" sheet: a category to open, or a question
/// found by searching.
typedef NevaPick = ({NevaQuestionCategory? category, NevaQuestion? question});

/// Every category in one sheet, with a search. Null when closed unpicked.
Future<NevaPick?> showNevaCategories(
  BuildContext context,
  List<NevaQuestionCategory> categories,
) {
  return showModalBottomSheet<NevaPick>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
    ),
    builder: (_) => _NevaCategorySheet(categories: categories),
  );
}

class _NevaCategorySheet extends StatefulWidget {
  final List<NevaQuestionCategory> categories;

  const _NevaCategorySheet({required this.categories});

  @override
  State<_NevaCategorySheet> createState() => _NevaCategorySheetState();
}

class _NevaCategorySheetState extends State<_NevaCategorySheet> {
  String _query = '';

  /// Lower case and without the accent of "café", which people type as "cafe".
  static String _plain(String text) => text.toLowerCase().replaceAll('é', 'e');

  /// The questions holding every word of the search, in their own text or in
  /// their category's name.
  List<(NevaQuestionCategory, NevaQuestion)> _found() {
    final words = _plain(_query).split(RegExp(r'\s+')).where((w) => w.isNotEmpty);
    return [
      for (final c in widget.categories)
        for (final q in c.questions)
          if (words.every(_plain('${q.text} ${c.name} ${c.shortName}').contains)) (c, q),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final searching = _query.trim().isNotEmpty;
    return Padding(
      // Keeps the results above the keyboard.
      padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
      child: SizedBox(
        height: (media.size.height - media.viewInsets.bottom) * 0.82,
        child: Column(
          children: [
            const SizedBox(height: 10),
            Container(
              width: 44,
              height: 5,
              decoration: BoxDecoration(
                color: const Color(0xFFD9DEDE),
                borderRadius: BorderRadius.circular(3),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 8, 0),
              child: Row(
                children: [
                  const Expanded(
                    child: Text(
                      'What do you need?',
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                        color: AppColors.charcoal,
                        letterSpacing: -0.3,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded, size: 22, color: Color(0xFF777777)),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 6, 20, 14),
              child: TextField(
                onChanged: (text) => setState(() => _query = text),
                textInputAction: TextInputAction.search,
                style: const TextStyle(fontSize: 15, color: nevaInk),
                decoration: InputDecoration(
                  hintText: 'Search questions',
                  hintStyle: const TextStyle(fontSize: 15, color: Color(0xFF9CA3AF)),
                  prefixIcon: const Icon(Icons.search_rounded, size: 21, color: Color(0xFF9CA3AF)),
                  filled: true,
                  fillColor: nevaPage,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                  border: _searchBorder(const Color(0xFFE4EAEA)),
                  enabledBorder: _searchBorder(const Color(0xFFE4EAEA)),
                  focusedBorder: _searchBorder(AppColors.brandGreen),
                ),
              ),
            ),
            Expanded(child: searching ? _results() : _grid(media)),
          ],
        ),
      ),
    );
  }

  OutlineInputBorder _searchBorder(Color color) => OutlineInputBorder(
        borderRadius: BorderRadius.circular(28),
        borderSide: BorderSide(color: color),
      );

  Widget _grid(MediaQueryData media) {
    const label = TextStyle(
      fontSize: 12.5,
      fontWeight: FontWeight.w600,
      color: nevaInk,
      height: 1.2,
    );
    return GridView.builder(
      padding: EdgeInsets.fromLTRB(12, 4, 12, media.padding.bottom + 20),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 4,
        mainAxisSpacing: 8,
        // The icon, and two lines of text at the phone's own text size.
        mainAxisExtent: 76 + media.textScaler.scale(12.5) * 1.2 * 2,
      ),
      itemCount: widget.categories.length,
      itemBuilder: (context, index) {
        final category = widget.categories[index];
        return InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () => Navigator.pop<NevaPick>(context, (category: category, question: null)),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(2, 6, 2, 0),
            child: Column(
              children: [
                NevaCategoryTile(nevaCategoryStyle(category.icon), size: 56),
                const SizedBox(height: 6),
                Text(
                  category.shortName,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: label,
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _results() {
    final found = _found();
    if (found.isEmpty) {
      return const Padding(
        padding: EdgeInsets.fromLTRB(32, 28, 32, 0),
        child: Text(
          'No question found. Close this and ask Neva in your own words.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 15, color: nevaGrey, height: 1.4),
        ),
      );
    }
    return ListView.builder(
      padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom + 20),
      itemCount: found.length,
      itemBuilder: (context, index) {
        final (category, question) = found[index];
        return _NevaQuestionRow(
          question: question,
          style: nevaCategoryStyle(category.icon),
          onTap: () => Navigator.pop<NevaPick>(context, (category: null, question: question)),
        );
      },
    );
  }
}

/// Takes the place of the typing box while Neva listens.
class NevaListeningPanel extends StatelessWidget {
  /// How loud the voice is right now, 0 to 1.
  final ValueListenable<double> level;
  final VoidCallback onStop;

  const NevaListeningPanel({super.key, required this.level, required this.onStop});

  /// The height of each bar at full volume.
  static const List<double> _bars = [16, 26, 38, 50, 34, 58, 42, 64, 46, 60, 36, 52, 38, 26, 18];

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(height: 8),
          const Text(
            'Listening…',
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w800,
              color: AppColors.charcoal,
            ),
          ),
          const SizedBox(height: 3),
          const Text(
            'Speak in any language',
            style: TextStyle(fontSize: 14.5, color: nevaGrey),
          ),
          SizedBox(
            height: 92,
            child: ValueListenableBuilder<double>(
              valueListenable: level,
              builder: (context, value, _) => Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (final height in _bars)
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 150),
                      margin: const EdgeInsets.symmetric(horizontal: 3),
                      width: 5,
                      height: math.max(6.0, height * value),
                      decoration: BoxDecoration(
                        color: AppColors.brandGreen,
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                ],
              ),
            ),
          ),
          Container(
            padding: const EdgeInsets.all(8),
            decoration: const BoxDecoration(shape: BoxShape.circle, color: Color(0x1FE53935)),
            child: Material(
              color: const Color(0xFFE53935),
              shape: const CircleBorder(),
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: onStop,
                child: const SizedBox(
                  width: 68,
                  height: 68,
                  child: Icon(
                    Icons.stop_rounded,
                    size: 34,
                    color: Colors.white,
                    semanticLabel: 'Stop',
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          const Text('Tap to stop', style: TextStyle(fontSize: 13.5, color: nevaGrey)),
        ],
      ),
    );
  }
}
