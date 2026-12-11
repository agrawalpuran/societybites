import 'dart:async';

import 'package:flutter/material.dart';

import '../models/neighbor_quotes.dart';
import '../web/web_breakpoints.dart';

const Duration neighborQuotesMarqueeTick = Duration(milliseconds: 32);
const double neighborQuotesMarqueePx = 0.9;

enum NeighborQuotesLayout { phone, web }

class NeighborQuotesStrip extends StatefulWidget {
  const NeighborQuotesStrip({
    super.key,
    required this.data,
    required this.layout,
  });

  final NeighborQuotes data;
  final NeighborQuotesLayout layout;

  @override
  State<NeighborQuotesStrip> createState() => _NeighborQuotesStripState();
}

class _NeighborQuotesStripState extends State<NeighborQuotesStrip> {
  Timer? _timer;
  bool _holding = false;
  final ScrollController _scroll = ScrollController();

  bool get _isPhone => widget.layout == NeighborQuotesLayout.phone;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(neighborQuotesMarqueeTick, (_) => _onTick());
  }

  @override
  void dispose() {
    _timer?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  void _onTick() {
    if (!mounted || _holding) return;
    if (MediaQuery.disableAnimationsOf(context)) return;
    if (widget.data.quotes.length < 2) return;
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    if (!position.hasPixels || !position.hasContentDimensions) return;
    final half = position.maxScrollExtent / 2;
    if (half <= 0) return;
    var next = position.pixels + neighborQuotesMarqueePx;
    if (next >= half) next -= half;
    _scroll.jumpTo(next);
  }

  void _setHolding(bool holding) {
    if (_holding == holding) return;
    setState(() => _holding = holding);
  }

  @override
  Widget build(BuildContext context) {
    final data = widget.data;
    if (!data.shouldShow) return const SizedBox.shrink();
    return KeyedSubtree(
      key: const Key('neighbor-quotes-strip'),
      child: MouseRegion(
        onEnter: (_) => _setHolding(true),
        onExit: (_) => _setHolding(false),
        child: Listener(
          onPointerDown: (_) => _setHolding(true),
          onPointerUp: (_) => _setHolding(false),
          onPointerCancel: (_) => _setHolding(false),
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              _isPhone ? 16 : 0,
              8,
              0,
              _isPhone ? 8 : 0,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _heading(data),
                const SizedBox(height: 14),
                _track(data),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _heading(NeighborQuotes data) {
    final avg = data.ratingAverage;
    final city = data.cityLabel.trim();
    final count = data.reviewCount;
    final avgLabel = avg == null ? null : avg.toStringAsFixed(1);
    final countLabel = count == 1 ? '1 review' : '$count reviews';
    final subtitle = [
      if (avgLabel != null) avgLabel,
      countLabel,
      if (city.isNotEmpty) 'in $city',
    ].join(' · ');
    return Column(
      crossAxisAlignment: _isPhone
          ? CrossAxisAlignment.start
          : CrossAxisAlignment.center,
      children: [
        Text(
          'Neighbors said',
          textAlign: _isPhone ? TextAlign.start : TextAlign.center,
          style: TextStyle(
            fontSize: _isPhone ? 16 : 22,
            fontWeight: FontWeight.w800,
            color: webGreenDark,
          ),
        ),
        const SizedBox(height: 6),
        Row(
          mainAxisAlignment: _isPhone
              ? MainAxisAlignment.start
              : MainAxisAlignment.center,
          children: [
            ...List.generate(5, (index) {
              final filled = avg != null && index < avg.round();
              return Icon(
                Icons.star_rounded,
                size: 16,
                color: filled
                    ? const Color(0xFFC4A35A)
                    : const Color(0xFFD7E6DE),
              );
            }),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          subtitle,
          textAlign: _isPhone ? TextAlign.start : TextAlign.center,
          style: const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w500,
            color: webMuted,
          ),
        ),
      ],
    );
  }

  Widget _track(NeighborQuotes data) {
    final quotes = data.quotes;
    final loop = quotes.length >= 2;
    final count = loop ? quotes.length * 2 : quotes.length;
    final cardWidth = _isPhone ? 260.0 : 280.0;
    return SizedBox(
      height: 176,
      child: ListView.separated(
        controller: _scroll,
        scrollDirection: Axis.horizontal,
        physics: loop
            ? const BouncingScrollPhysics()
            : const NeverScrollableScrollPhysics(),
        itemCount: count,
        separatorBuilder: (_, __) => const SizedBox(width: 16),
        itemBuilder: (context, index) {
          return SizedBox(
            width: cardWidth,
            child: _QuoteCard(quote: quotes[index % quotes.length]),
          );
        },
      ),
    );
  }
}

class _QuoteCard extends StatelessWidget {
  const _QuoteCard({required this.quote});

  final NeighborQuote quote;

  @override
  Widget build(BuildContext context) {
    final filled = quote.rating.clamp(0, 5);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFD7E6DE)),
        boxShadow: const [
          BoxShadow(
            color: Color(0x140E5A47),
            blurRadius: 22,
            offset: Offset(0, 10),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: List.generate(5, (index) {
                return Icon(
                  Icons.star_rounded,
                  size: 16,
                  color: index < filled
                      ? const Color(0xFFC4A35A)
                      : const Color(0xFFD7E6DE),
                );
              }),
            ),
            const SizedBox(height: 10),
            Text(
              quote.comment,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 14,
                height: 1.35,
                fontWeight: FontWeight.w500,
                fontStyle: FontStyle.italic,
                color: webInk,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              quote.name,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: webInk,
              ),
            ),
            if (quote.societyName.isNotEmpty)
              Text(
                quote.societyName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: webMuted,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
