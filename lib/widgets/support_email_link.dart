import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../web/web_breakpoints.dart';

const supportEmailAddress = 'support.societyeats@gmail.com';

final Uri supportEmailUri = Uri(scheme: 'mailto', path: supportEmailAddress);

/// Tappable support address. Opens the device mail app.
class SupportEmailLink extends StatelessWidget {
  const SupportEmailLink({
    super.key,
    this.onOpen,
    this.centered = false,
  });

  /// Test seam. Production opens [supportEmailUri].
  final Future<void> Function(Uri uri)? onOpen;
  final bool centered;

  Future<void> _open(BuildContext context) async {
    if (onOpen != null) {
      await onOpen!(supportEmailUri);
      return;
    }
    final opened = await launchUrl(supportEmailUri);
    if (!opened && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not open email')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final align = centered ? CrossAxisAlignment.center : CrossAxisAlignment.start;
    final textAlign = centered ? TextAlign.center : TextAlign.start;
    return Column(
      crossAxisAlignment: align,
      children: [
        Text(
          'Questions? Email us',
          textAlign: textAlign,
          style: const TextStyle(
            fontSize: 13,
            height: 1.35,
            fontWeight: FontWeight.w600,
            color: webMuted,
          ),
        ),
        const SizedBox(height: 4),
        Material(
          color: Colors.transparent,
          child: InkWell(
            key: const Key('support-email-link'),
            onTap: () => _open(context),
            child: Text(
              supportEmailAddress,
              textAlign: textAlign,
              style: const TextStyle(
                fontSize: 13,
                height: 1.35,
                fontWeight: FontWeight.w700,
                color: webGreen,
              ),
            ),
          ),
        ),
      ],
    );
  }
}
