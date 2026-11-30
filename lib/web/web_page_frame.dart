import 'package:flutter/material.dart';

import 'web_breakpoints.dart';

/// Centers a form or detail page in a card on wide web.
/// Android, iOS, and narrow Chrome keep [page] full screen.
Widget panelOnWeb(
  BuildContext context,
  Widget page, {
  double maxWidth = 760,
}) {
  if (!useWebMarketplaceLayout(context)) return page;
  return ColoredBox(
    color: webPageBackground,
    child: Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 20, 16, 20),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: webLine),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x140E5A47),
                  blurRadius: 24,
                  offset: Offset(0, 10),
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(20),
              child: page,
            ),
          ),
        ),
      ),
    ),
  );
}

/// A short confirm or picker. On wide web this is a centered dialog so the
/// shell's bottom bar cannot cover it. On a phone it is a bottom sheet
/// above the system navigation bar.
Future<T?> showClearSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  double maxWidth = 480,
}) {
  if (useWebMarketplaceLayout(context)) {
    return showDialog<T>(
      context: context,
      useRootNavigator: true,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.white,
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxWidth),
          child: SingleChildScrollView(child: builder(ctx)),
        ),
      ),
    );
  }
  return showModalBottomSheet<T>(
    context: context,
    useRootNavigator: true,
    useSafeArea: true,
    isScrollControlled: true,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: builder,
  );
}

/// Centers a page on wide web. On Android, iOS, and narrow Chrome this
/// returns [page] unchanged.
Widget centerOnWeb(
  BuildContext context,
  Widget page, {
  double maxWidth = webFrameMaxWidth,
}) {
  if (!useWebMarketplaceLayout(context)) return page;
  return ColoredBox(
    color: webPageBackground,
    child: LayoutBuilder(
      builder: (context, constraints) {
        final parentWidth = constraints.maxWidth;
        final width = parentWidth.isFinite && parentWidth < maxWidth
            ? parentWidth
            : maxWidth;
        return Align(
          alignment: Alignment.topCenter,
          child: SizedBox(
            width: width,
            child: page,
          ),
        );
      },
    ),
  );
}

/// Side-by-side cards inside an existing scroll view. One column under 980px.
class WebCardRows extends StatelessWidget {
  const WebCardRows({
    super.key,
    required this.children,
    this.gap = 16,
    this.minWidthForTwoColumns = 980,
  });

  final List<Widget> children;
  final double gap;
  final double minWidthForTwoColumns;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns =
            constraints.maxWidth >= minWidthForTwoColumns ? 2 : 1;
        if (columns == 1) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: children,
          );
        }
        final rows = <Widget>[];
        for (var i = 0; i < children.length; i += 2) {
          final left = children[i];
          final right = i + 1 < children.length
              ? children[i + 1]
              : const SizedBox.shrink();
          rows.add(
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: left),
                SizedBox(width: gap),
                Expanded(child: right),
              ],
            ),
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: rows,
        );
      },
    );
  }
}
