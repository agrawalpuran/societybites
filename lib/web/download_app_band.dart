import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../config/store_links.dart';
import 'web_breakpoints.dart';

const _qrMinWidth = 860.0;

/// Store badges at the end of the website. A wide screen also shows one QR
/// for [getTheAppUrl], which sends each phone to its own store.
class DownloadAppBand extends StatelessWidget {
  const DownloadAppBand({super.key, this.onOpen});

  /// Test seam. Production opens the store in a new tab.
  final Future<void> Function(Uri uri)? onOpen;

  Future<void> _open(BuildContext context, Uri uri) async {
    if (onOpen != null) {
      await onOpen!(uri);
      return;
    }
    final opened = await launchUrl(uri, webOnlyWindowName: '_blank');
    if (!opened && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not open the store')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      key: const Key('download-app-band'),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFD7E6DE)),
        boxShadow: const [
          BoxShadow(
            color: Color(0x140E5A47),
            blurRadius: 22,
            offset: Offset(0, 8),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 20),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth >= _qrMinWidth;
            final badges = StoreDownloadBadges(
              onOpen: (uri) => _open(context, uri),
            );
            if (!wide) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const _DownloadCopy(),
                  const SizedBox(height: 16),
                  badges,
                ],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                const Expanded(child: _DownloadCopy()),
                const SizedBox(width: 20),
                badges,
                const SizedBox(width: 28),
                const _InstallQr(),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _DownloadCopy extends StatelessWidget {
  const _DownloadCopy();

  @override
  Widget build(BuildContext context) {
    return const Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Download the app',
          style: TextStyle(
            color: webInk,
            fontSize: 22,
            height: 1.2,
            fontWeight: FontWeight.w800,
          ),
        ),
        SizedBox(height: 6),
        Text(
          'Get SocietyEats on your phone. One code opens the right store.',
          style: TextStyle(
            color: webMuted,
            fontSize: 14,
            height: 1.4,
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
  }
}

/// App Store and Google Play badges. The website footer and the phone
/// discovery page both use this.
class StoreDownloadBadges extends StatelessWidget {
  const StoreDownloadBadges({
    super.key,
    this.onOpen,
    this.alignment = WrapAlignment.start,
  });

  /// Test seam. Production opens the store in a new tab.
  final Future<void> Function(Uri uri)? onOpen;
  final WrapAlignment alignment;

  Future<void> _open(BuildContext context, Uri uri) async {
    if (onOpen != null) {
      await onOpen!(uri);
      return;
    }
    final opened = await launchUrl(uri, webOnlyWindowName: '_blank');
    if (!opened && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not open the store')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Wrap(
      alignment: alignment,
      spacing: 8,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        _BadgeButton(
          key: const Key('download-app-store'),
          label: 'Download on the App Store',
          asset: 'assets/branding/app_store_badge.png',
          width: 144,
          height: 48,
          onTap: () => _open(context, appStoreListingUri),
        ),
        _BadgeButton(
          key: const Key('download-google-play'),
          label: 'Get it on Google Play',
          asset: 'assets/branding/google_play_badge.png',
          // The official Play image includes its own clear space.
          width: 186,
          height: 72,
          onTap: () => _open(context, playStoreListingUri),
        ),
      ],
    );
  }
}

class _BadgeButton extends StatelessWidget {
  const _BadgeButton({
    super.key,
    required this.label,
    required this.asset,
    required this.width,
    required this.height,
    required this.onTap,
  });

  final String label;
  final String asset;
  final double width;
  final double height;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Image.asset(
          asset,
          width: width,
          height: height,
          fit: BoxFit.contain,
          semanticLabel: label,
        ),
      ),
    );
  }
}

class _InstallQr extends StatelessWidget {
  const _InstallQr();

  @override
  Widget build(BuildContext context) {
    return Column(
      key: const Key('download-app-qr'),
      mainAxisSize: MainAxisSize.min,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Padding(
            padding: const EdgeInsets.all(6),
            child: QrImageView(
              data: getTheAppUrl,
              size: 104,
              backgroundColor: Colors.white,
              eyeStyle: QrEyeStyle(
                eyeShape: QrEyeShape.square,
                color: webInk,
              ),
              dataModuleStyle: QrDataModuleStyle(
                dataModuleShape: QrDataModuleShape.square,
                color: webInk,
              ),
            ),
          ),
        ),
        const SizedBox(height: 6),
        const Text(
          'Scan to install',
          style: TextStyle(
            color: webMuted,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}
