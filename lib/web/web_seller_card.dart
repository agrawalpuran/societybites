import 'dart:ui';

import 'package:flutter/material.dart';

import '../models/data.dart';
import '../widgets/seller_avatar.dart';
import 'web_breakpoints.dart';

/// One compact kitchen chip. The row scrolls; cards do not stretch to fill it.
const double webSellerCardWidth = 248;
const double webSellerCardHeight = 96;

class WebSellerCard extends StatelessWidget {
  const WebSellerCard({
    super.key,
    required this.seller,
    required this.detail,
    required this.onTap,
  });

  final Seller seller;
  final String detail;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final rating = seller.reviewCount > 0
        ? seller.rating.toStringAsFixed(1)
        : 'New';
    final showDetail = seller.hasOrderableItems && detail.isNotEmpty;
    return SizedBox(
      height: webSellerCardHeight,
      child: Material(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(14),
          child: Ink(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: webLine),
            ),
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    _avatar(),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            seller.name,
                            maxLines: 1,
                            softWrap: false,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 13.5,
                              height: 1.15,
                              fontWeight: FontWeight.w800,
                              color: webInk,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Row(
                            children: [
                              const Icon(
                                Icons.star_rounded,
                                size: 13,
                                color: Color(0xFFC48A12),
                              ),
                              const SizedBox(width: 2),
                              Flexible(
                                child: Text(
                                  seller.reviewCount > 0
                                      ? '$rating (${seller.reviewCount})'
                                      : rating,
                                  maxLines: 1,
                                  softWrap: false,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    height: 1.15,
                                    fontWeight: FontWeight.w700,
                                    color: webInk,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                if (showDetail) ...[
                  const SizedBox(height: 4),
                  Text(
                    detail,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12,
                      height: 1.15,
                      fontWeight: FontWeight.w500,
                      color: webMuted,
                    ),
                  ),
                ],
                const SizedBox(height: 4),
                Text(
                  seller.hasOrderableItems
                      ? 'View menu'
                      : sellerNotAvailableLabel,
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.15,
                    fontWeight: FontWeight.w800,
                    color: seller.hasOrderableItems ? webGreen : webMuted,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _avatar() {
    final avatar = SellerAvatar(
      radius: 18,
      backgroundColor: seller.avatarColor,
      photoUrl: seller.profilePhotoUrl,
      fallback: Icon(seller.avatarIcon, color: webGreen, size: 18),
    );
    if (seller.hasOrderableItems) return avatar;
    return ClipOval(
      child: ImageFiltered(
        imageFilter: ImageFilter.blur(sigmaX: 2.4, sigmaY: 2.4),
        child: avatar,
      ),
    );
  }
}

class WebSellerGrid extends StatefulWidget {
  const WebSellerGrid({
    super.key,
    required this.sellers,
    required this.detailFor,
    required this.onTap,
  });

  final List<Seller> sellers;
  final String Function(Seller seller) detailFor;
  final void Function(Seller seller) onTap;

  @override
  State<WebSellerGrid> createState() => _WebSellerGridState();
}

class _WebSellerGridState extends State<WebSellerGrid> {
  final ScrollController _scroll = ScrollController();
  bool _canBack = false;
  bool _canForward = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_syncEnds);
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncEnds());
  }

  @override
  void didUpdateWidget(WebSellerGrid oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sellers.length != widget.sellers.length) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _syncEnds());
    }
  }

  @override
  void dispose() {
    _scroll.removeListener(_syncEnds);
    _scroll.dispose();
    super.dispose();
  }

  void _syncEnds() {
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    final back = position.pixels > 8;
    final forward = position.maxScrollExtent - position.pixels > 8;
    if (back == _canBack && forward == _canForward) return;
    setState(() {
      _canBack = back;
      _canForward = forward;
    });
  }

  void _step(bool forward) {
    if (!_scroll.hasClients) return;
    final viewport = _scroll.position.viewportDimension;
    final step = (viewport - webSellerCardWidth).clamp(
      webSellerCardWidth,
      viewport,
    );
    final target = _scroll.offset + (forward ? step : -step);
    _scroll.animateTo(
      target.clamp(0, _scroll.position.maxScrollExtent),
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOut,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.sellers.isEmpty) return const SizedBox.shrink();
    return SizedBox(
      height: webSellerCardHeight,
      child: Stack(
        children: [
          ListView.separated(
            controller: _scroll,
            scrollDirection: Axis.horizontal,
            itemCount: widget.sellers.length,
            separatorBuilder: (_, _) => const SizedBox(width: webGridGap),
            itemBuilder: (context, index) {
              final seller = widget.sellers[index];
              return SizedBox(
                width: webSellerCardWidth,
                child: WebSellerCard(
                  seller: seller,
                  detail: widget.detailFor(seller),
                  onTap: () => widget.onTap(seller),
                ),
              );
            },
          ),
          if (_canBack) _chevron(forward: false),
          if (_canForward) _chevron(forward: true),
        ],
      ),
    );
  }

  Widget _chevron({required bool forward}) {
    return Positioned(
      left: forward ? null : 0,
      right: forward ? 0 : null,
      top: 0,
      bottom: 0,
      child: Center(
        child: Material(
          color: Colors.white,
          shape: const CircleBorder(),
          elevation: 2,
          child: IconButton(
            key: ValueKey(forward ? 'seller-row-next' : 'seller-row-prev'),
            tooltip: forward ? 'Show more' : 'Show previous',
            visualDensity: VisualDensity.compact,
            onPressed: () => _step(forward),
            icon: Icon(
              forward
                  ? Icons.chevron_right_rounded
                  : Icons.chevron_left_rounded,
              color: webGreen,
            ),
          ),
        ),
      ),
    );
  }
}

String webSellerDetail(Seller seller, List<FoodItem> listings) {
  final items = listings.where((food) => food.sellerId == seller.id).toList();
  String? category;
  for (final food in items) {
    if (food.listingCategories.isNotEmpty) {
      category = food.listingCategories.first;
      break;
    }
  }
  final place = seller.block.trim();
  final bits = <String>[
    if (seller.distanceChipLabel != null) seller.distanceChipLabel!,
    if (category != null && category.isNotEmpty) category,
    if (place.isNotEmpty) place,
    if (items.isNotEmpty)
      items.length == 1 ? '1 listing' : '${items.length} listings',
  ];
  return bits.join(' · ');
}
