import 'dart:async';

import 'package:flutter/material.dart';

import '../models/data.dart';
import '../screens/home_listing_filter.dart';
import '../utils/listing_portion_label.dart';
import '../web/web_breakpoints.dart';
import 'carousel_page_dots.dart';
import 'listing_image.dart';

/// One clock for every kitchen card on screen. Cards advance together.
const Duration kitchenCarouselInterval = Duration(seconds: 4);

class KitchenCarouselClock extends StatefulWidget {
  const KitchenCarouselClock({super.key, required this.child});

  final Widget child;

  static ValueNotifier<int>? maybeOf(BuildContext context) {
    return context
        .getInheritedWidgetOfExactType<_KitchenClockScope>()
        ?.ticks;
  }

  @override
  State<KitchenCarouselClock> createState() => _KitchenCarouselClockState();
}

class _KitchenCarouselClockState extends State<KitchenCarouselClock> {
  final ValueNotifier<int> _ticks = ValueNotifier<int>(0);
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(kitchenCarouselInterval, (_) {
      _ticks.value = _ticks.value + 1;
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _ticks.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return _KitchenClockScope(ticks: _ticks, child: widget.child);
  }
}

class _KitchenClockScope extends InheritedWidget {
  const _KitchenClockScope({required this.ticks, required super.child});

  final ValueNotifier<int> ticks;

  @override
  bool updateShouldNotify(_KitchenClockScope oldWidget) =>
      ticks != oldWidget.ticks;
}

class KitchenShowcaseCard extends StatefulWidget {
  const KitchenShowcaseCard({
    super.key,
    required this.shelf,
    required this.onOpenDish,
    required this.onOpenSeller,
  });

  final KitchenShelf shelf;
  final ValueChanged<FoodItem> onOpenDish;
  final ValueChanged<FoodItem> onOpenSeller;

  @override
  State<KitchenShowcaseCard> createState() => _KitchenShowcaseCardState();
}

class _KitchenShowcaseCardState extends State<KitchenShowcaseCard> {
  final PageController _pages = PageController();
  ValueNotifier<int>? _ticks;
  int _page = 0;
  bool _holding = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = KitchenCarouselClock.maybeOf(context);
    if (!identical(next, _ticks)) {
      _ticks?.removeListener(_onTick);
      _ticks = next;
      _ticks?.addListener(_onTick);
    }
  }

  @override
  void didUpdateWidget(KitchenShowcaseCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    final leadChanged = oldWidget.shelf.lead.id != widget.shelf.lead.id;
    final lengthChanged =
        oldWidget.shelf.dishes.length != widget.shelf.dishes.length;
    if (!leadChanged && !lengthChanged) return;
    _page = 0;
    if (_pages.hasClients) _pages.jumpToPage(0);
  }

  @override
  void dispose() {
    _ticks?.removeListener(_onTick);
    _pages.dispose();
    super.dispose();
  }

  void _onTick() {
    if (!mounted || _holding || widget.shelf.dishes.length < 2) return;
    if (MediaQuery.disableAnimationsOf(context)) return;
    if (!_pages.hasClients) return;
    final next = (_page + 1) % widget.shelf.dishes.length;
    _pages.animateToPage(
      next,
      duration: const Duration(milliseconds: 420),
      curve: Curves.easeOut,
    );
  }

  void _setHolding(bool holding) {
    if (_holding == holding) return;
    _holding = holding;
  }

  @override
  Widget build(BuildContext context) {
    final shelf = widget.shelf;
    final dish = shelf.dishes[_page.clamp(0, shelf.dishes.length - 1)];
    final place = dish.buyerPlaceLabel.trim();
    final reviews = shelf.reviewCount;
    final rating = reviews == 0 ? 'New' : shelf.rating.toStringAsFixed(1);
    final fromPrice = listingBuyerUnitPrice(
      cheapestBuyerVariant(shelf.dishes),
    ).toStringAsFixed(0);
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      child: Ink(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: const Color(0xFFE3E8E4)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AspectRatio(
              aspectRatio: 4 / 3,
              child: Listener(
                onPointerDown: (_) => _setHolding(true),
                onPointerUp: (_) => _setHolding(false),
                onPointerCancel: (_) => _setHolding(false),
                child: Stack(
                  children: [
                    PageView.builder(
                      controller: _pages,
                      itemCount: shelf.dishes.length,
                      onPageChanged: (page) => setState(() => _page = page),
                      itemBuilder: (context, index) {
                        final item = shelf.dishes[index];
                        return GestureDetector(
                          key: ValueKey('kitchen-photo-${item.id}'),
                          onTap: () => widget.onOpenDish(item),
                          child: LayoutBuilder(
                            builder: (context, constraints) {
                              return ListingImage(
                                food: item,
                                width: constraints.maxWidth,
                                height: constraints.maxHeight,
                                borderRadius: 0,
                                iconSize: 48,
                                fit: BoxFit.cover,
                              );
                            },
                          ),
                        );
                      },
                    ),
                    const Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      height: 78,
                      child: IgnorePointer(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [Color(0x00000000), Color(0xCC101617)],
                            ),
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      left: 12,
                      right: 12,
                      bottom: 10,
                      child: IgnorePointer(
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                dish.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 16,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              '₹${listingBuyerUnitPrice(dish).toStringAsFixed(0)}',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 15,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            SizedBox(
              height: 14,
              child: shelf.dishes.length > 1
                  ? Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: CarouselPageDots(
                        activePage: _page,
                        pageCount: shelf.dishes.length,
                        onePerPage: true,
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  InkWell(
                    key: ValueKey('kitchen-name-${shelf.sellerId}'),
                    onTap: () => widget.onOpenSeller(dish),
                    child: Text(
                      dish.sellerName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF101617),
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      const Icon(
                        Icons.star_rounded,
                        size: 16,
                        color: Color(0xFFC48A12),
                      ),
                      const SizedBox(width: 2),
                      Text(
                        reviews > 0 ? '$rating ($reviews)' : rating,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF101617),
                        ),
                      ),
                      if (place.isNotEmpty) ...[
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            place,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                              color: Color(0xFF6A7774),
                            ),
                          ),
                        ),
                      ],
                      Text(
                        shelf.dishes.length > 1 ? 'From ₹$fromPrice' : '₹$fromPrice',
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF0E5A47),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class WebKitchenGrid extends StatelessWidget {
  const WebKitchenGrid({
    super.key,
    required this.shelves,
    required this.onOpenDish,
    required this.onOpenSeller,
  });

  final List<KitchenShelf> shelves;
  final ValueChanged<FoodItem> onOpenDish;
  final ValueChanged<FoodItem> onOpenSeller;

  @override
  Widget build(BuildContext context) {
    if (shelves.isEmpty) return const SizedBox.shrink();
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = webSellerColumnCount(constraints.maxWidth);
        const gap = webGridGap;
        final rows = <Widget>[];
        for (var i = 0; i < shelves.length; i += columns) {
          final slice = shelves.skip(i).take(columns).toList();
          final cells = <Widget>[];
          for (var col = 0; col < columns; col++) {
            if (col > 0) cells.add(const SizedBox(width: gap));
            cells.add(
              Expanded(
                child: col < slice.length
                    ? KitchenShowcaseCard(
                        key: ValueKey('kitchen-shelf-${slice[col].sellerId}'),
                        shelf: slice[col],
                        onOpenDish: onOpenDish,
                        onOpenSeller: onOpenSeller,
                      )
                    : const SizedBox.shrink(),
              ),
            );
          }
          if (rows.isNotEmpty) rows.add(const SizedBox(height: gap));
          rows.add(Row(crossAxisAlignment: CrossAxisAlignment.start, children: cells));
        }
        return Column(children: rows);
      },
    );
  }
}
