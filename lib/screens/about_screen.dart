import 'dart:async';

import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../web/web_breakpoints.dart';
import '../web/web_page_frame.dart';

const aboutOpening =
    'The best meal in your society is already being cooked next door.';

const aboutCloser =
    'Food worth crossing the wing for. Cooked by someone who lives on the other side of it.';

/// The SocietyEats story. Profile and the website footer open this page.
class AboutScreen extends StatefulWidget {
  const AboutScreen({super.key, this.versionLabel});

  /// When set, skips the platform version lookup. Tests pass this in.
  final String? versionLabel;

  @override
  State<AboutScreen> createState() => _AboutScreenState();
}

class _AboutScreenState extends State<AboutScreen> {
  String? _version;

  @override
  void initState() {
    super.initState();
    final given = widget.versionLabel?.trim();
    if (given != null && given.isNotEmpty) {
      _version = given;
      return;
    }
    unawaited(_loadVersion());
  }

  Future<void> _loadVersion() async {
    try {
      final info = await PackageInfo.fromPlatform();
      if (!mounted) return;
      final version = info.version.trim();
      final build = info.buildNumber.trim();
      if (version.isEmpty && build.isEmpty) return;
      setState(() {
        _version = build.isEmpty ? version : '$version ($build)';
      });
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return centerOnWeb(
      context,
      Scaffold(
        backgroundColor: const Color(0xFFF8FAF9),
        appBar: AppBar(
          backgroundColor: Colors.white,
          elevation: 0,
          title: const Text(
            'About Us',
            style: TextStyle(
              color: Color(0xFF101617),
              fontWeight: FontWeight.w700,
            ),
          ),
          leading: IconButton(
            icon: const Icon(Icons.arrow_back_ios_rounded, color: Color(0xFF3A4644)),
            onPressed: () => Navigator.pop(context),
          ),
        ),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
          children: [
            const _Opening(),
            const SizedBox(height: 22),
            const _Pillar(
              title: 'Homemade',
              body:
                  'This is not a restaurant menu with a new logo. It is the dal, the bake, the evening snack, the Sunday special, made in a home kitchen by someone who lives here. You see the cook’s name. You see the society. You order what they are actually making.',
            ),
            const SizedBox(height: 12),
            const _Pillar(
              title: 'Hyperlocal',
              body:
                  'Your society comes first, then the neighbourhood around it. Pickup is from the cook. If a seller delivers, that trip stays close. The point is a short walk and a known kitchen, not a rider crossing the city with a box from nowhere.',
            ),
            const SizedBox(height: 12),
            const _Pillar(
              title: 'Hygiene',
              body:
                  'The cook is responsible for a clean kitchen, fresh food, and an honest description. SocietyEats does not cook the meal and does not pretend to. What you get instead is a name, a society, and a person close enough that a bad plate has a doorbell.',
            ),
            const SizedBox(height: 28),
            const _TrustBlock(),
            const SizedBox(height: 28),
            const _AudienceBlock(),
            const SizedBox(height: 28),
            const Text(
              aboutCloser,
              style: TextStyle(
                color: webInk,
                fontSize: 18,
                height: 1.35,
                fontWeight: FontWeight.w800,
              ),
            ),
            if (_version != null) ...[
              const SizedBox(height: 28),
              Text(
                'Version $_version',
                style: const TextStyle(
                  color: webMuted,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ],
        ),
      ),
      maxWidth: 760,
    );
  }
}

class _Opening extends StatelessWidget {
  const _Opening();

  @override
  Widget build(BuildContext context) {
    return const Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          aboutOpening,
          style: TextStyle(
            color: webInk,
            fontSize: 26,
            height: 1.25,
            fontWeight: FontWeight.w800,
          ),
        ),
        SizedBox(height: 12),
        Text(
          'SocietyEats is the gate between that kitchen and your door. '
          'A neighbour cooks. A neighbour orders. The food never travels farther than it needs to.',
          style: TextStyle(
            color: Color(0xFF3A4644),
            fontSize: 15,
            height: 1.5,
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
  }
}

class _Pillar extends StatelessWidget {
  const _Pillar({required this.title, required this.body});

  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFD7E6DE)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(
              color: webGreenDark,
              fontSize: 16,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            body,
            style: const TextStyle(
              color: Color(0xFF3A4644),
              fontSize: 14,
              height: 1.5,
            ),
          ),
        ],
      ),
    );
  }
}

class _TrustBlock extends StatelessWidget {
  const _TrustBlock();

  @override
  Widget build(BuildContext context) {
    return const Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Trust',
          style: TextStyle(
            color: webInk,
            fontSize: 22,
            fontWeight: FontWeight.w800,
          ),
        ),
        SizedBox(height: 6),
        Text(
          'Trust is the short distance between the cook and the person eating.',
          style: TextStyle(
            color: Color(0xFF3A4644),
            fontSize: 15,
            height: 1.45,
            fontWeight: FontWeight.w600,
          ),
        ),
        SizedBox(height: 14),
        _TrustPoint(
          title: 'The cook is a neighbour, not a brand',
          body:
              'Every kitchen has a name and a society. The flat number can stay private. For a home pickup, the buyer sees it only after the cook accepts the order.',
        ),
        SizedBox(height: 12),
        _TrustPoint(
          title: 'A star here was earned on a real order',
          body:
              'Dish and kitchen pages show ratings from neighbours who ordered and completed the meal. A stranger cannot review a kitchen they never ate from.',
        ),
        SizedBox(height: 12),
        _TrustPoint(
          title: 'The cook owns the kitchen',
          body:
              'Clean food, an honest description, and any licence that applies, including FSSAI where it is required, stay with the person who cooked. SocietyEats connects the two neighbours. It does not cook, and it does not pretend to inspect every kitchen.',
        ),
      ],
    );
  }
}

class _TrustPoint extends StatelessWidget {
  const _TrustPoint({required this.title, required this.body});

  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(
            color: webInk,
            fontSize: 15,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          body,
          style: const TextStyle(
            color: Color(0xFF3A4644),
            fontSize: 14,
            height: 1.5,
          ),
        ),
      ],
    );
  }
}

class _AudienceBlock extends StatelessWidget {
  const _AudienceBlock();

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final stacked = constraints.maxWidth < 640;
        const eat = _AudienceCard(
          title: 'If you eat',
          lines: [
            'Food from a kitchen you could walk to.',
            'Today’s specials, not a permanent menu of things nobody is cooking.',
            'You know who made it.',
          ],
        );
        const cook = _AudienceCard(
          title: 'If you cook',
          lines: [
            'Your neighbours are the customers. No shop, no staff, no rent.',
            'You choose the dish, the price, the portions, and the hours.',
            'Cook what you already make well. Stop when the dabbas are gone.',
            'SocietyEats helps you list the kitchen and get the first order. The cooking stays yours.',
          ],
        );
        if (stacked) {
          return const Column(
            children: [
              eat,
              SizedBox(height: 12),
              cook,
            ],
          );
        }
        return const Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: eat),
            SizedBox(width: 12),
            Expanded(child: cook),
          ],
        );
      },
    );
  }
}

class _AudienceCard extends StatelessWidget {
  const _AudienceCard({required this.title, required this.lines});

  final String title;
  final List<String> lines;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
      decoration: BoxDecoration(
        color: const Color(0xFFE5F2EA),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(
              color: webGreenDark,
              fontSize: 16,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 8),
          for (final line in lines) ...[
            Text(
              line,
              style: const TextStyle(
                color: Color(0xFF3A4644),
                fontSize: 14,
                height: 1.45,
              ),
            ),
            const SizedBox(height: 8),
          ],
        ],
      ),
    );
  }
}
