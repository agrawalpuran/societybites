import 'package:flutter/material.dart';

import '../widgets/app_header.dart';
import '../widgets/support_email_link.dart';
import 'download_app_band.dart';
import 'web_breakpoints.dart';

class WebFooter extends StatelessWidget {
  const WebFooter({
    super.key,
    required this.onPrivacy,
    required this.onTerms,
    required this.onHelp,
    required this.onAbout,
    required this.onExplore,
    required this.onOrders,
    required this.onKitchen,
    required this.onProfile,
  });

  final VoidCallback onPrivacy;
  final VoidCallback onTerms;
  final VoidCallback onHelp;
  final VoidCallback onAbout;
  final VoidCallback onExplore;
  final VoidCallback onOrders;
  final VoidCallback onKitchen;
  final VoidCallback onProfile;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(4, 28, 4, 8),
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: webLine)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const DownloadAppBand(),
          const SizedBox(height: 28),
          LayoutBuilder(
            builder: (context, constraints) {
              final stacked = constraints.maxWidth < 860;
              final columns = [
                const _BrandColumn(),
                _LinkColumn(
                  title: 'Marketplace',
                  links: [
                    _FooterLink('Explore', onExplore),
                    _FooterLink('Orders', onOrders),
                    _FooterLink('My Kitchen', onKitchen),
                    _FooterLink('Profile', onProfile),
                  ],
                ),
                _LinkColumn(
                  title: 'Support',
                  links: [
                    _FooterLink('Help Center', onHelp),
                    _FooterLink('About Us', onAbout),
                    _FooterLink('Privacy Policy', onPrivacy),
                    _FooterLink('Terms of Service', onTerms),
                  ],
                  trailing: const Padding(
                    padding: EdgeInsets.only(top: 6),
                    child: SupportEmailLink(),
                  ),
                ),
              ];
              if (stacked) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final column in columns) ...[
                      column,
                      const SizedBox(height: 22),
                    ],
                  ],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (var i = 0; i < columns.length; i++)
                    Expanded(child: columns[i]),
                ],
              );
            },
          ),
          const SizedBox(height: 24),
          const WebFooterLegalNotice(),
        ],
      ),
    );
  }
}

/// Copyright and ownership line shared by [WebFooter] and web auth footers.
class WebFooterLegalNotice extends StatelessWidget {
  const WebFooterLegalNotice({super.key});

  static const _copyright =
      '© 2026 SocietyEats. All rights reserved.';
  static const _brandDisclosure =
      'SocietyEats is a brand of P2A2 Ventures.';

  @override
  Widget build(BuildContext context) {
    final stacked = MediaQuery.sizeOf(context).width < 860;
    final textAlign = stacked ? TextAlign.center : TextAlign.start;
    final align = stacked ? CrossAxisAlignment.center : CrossAxisAlignment.start;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.only(top: 16),
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: webLine)),
      ),
      child: Column(
        crossAxisAlignment: align,
        children: [
          Text(
            _copyright,
            textAlign: textAlign,
            style: const TextStyle(
              fontSize: 12,
              height: 1.4,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.35,
              color: webMuted,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            _brandDisclosure,
            textAlign: textAlign,
            style: const TextStyle(
              fontSize: 11,
              height: 1.45,
              fontWeight: FontWeight.w500,
              color: webMuted,
            ),
          ),
        ],
      ),
    );
  }
}

class _BrandColumn extends StatelessWidget {
  const _BrandColumn();

  @override
  Widget build(BuildContext context) {
    return const Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          kAppDisplayName,
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w800,
            color: webGreenDark,
          ),
        ),
        SizedBox(height: 8),
        Text(
          'A homemade-food marketplace for neighbours in the same society.',
          style: TextStyle(
            fontSize: 13,
            height: 1.45,
            fontWeight: FontWeight.w500,
            color: webMuted,
          ),
        ),
      ],
    );
  }
}

class _LinkColumn extends StatelessWidget {
  const _LinkColumn({required this.title, required this.links, this.trailing});

  final String title;
  final List<_FooterLink> links;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.6,
            color: webInk,
          ),
        ),
        const SizedBox(height: 10),
        for (final link in links)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: InkWell(
              onTap: link.onTap,
              child: Text(
                link.label,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: webMuted,
                ),
              ),
            ),
          ),
        if (trailing != null) trailing!,
      ],
    );
  }
}

class _FooterLink {
  const _FooterLink(this.label, this.onTap);

  final String label;
  final VoidCallback onTap;
}
