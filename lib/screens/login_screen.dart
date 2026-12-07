import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'otp_screen.dart';
import '../config/launch_config.dart';
import '../services/api_service.dart';
import '../services/auth_config.dart';
import '../services/serving_city_label.dart';
import '../web/web_auth_aside.dart';
import '../web/web_breakpoints.dart';
import '../models/legal_documents.dart';
import '../web/web_footer.dart';
import '../widgets/app_header.dart';
import 'help_center_screen.dart';
import 'legal_screen.dart';

bool get _isIosLayout => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key, this.debugForceWebLayout = false});

  /// Test seam so widget tests can exercise the web footer without kIsWeb.
  @visibleForTesting
  final bool debugForceWebLayout;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final TextEditingController _phoneController = TextEditingController();
  final FocusNode _phoneFocusNode = FocusNode();
  final FocusNode _sendOtpFocusNode = FocusNode();
  FirebaseAuth get _auth => FirebaseAuth.instance;
  bool _isSendingOtp = false;
  String _servingLabel = currentServingCity;

  @override
  void initState() {
    super.initState();
    _loadServingLabel();
    _phoneController.addListener(_focusSendOtpWhenComplete);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _phoneFocusNode.requestFocus();
      }
    });
  }

  Future<void> _loadServingLabel() async {
    try {
      final label = await ServingCityLabel.load();
      if (!mounted || label.trim().isEmpty || label == _servingLabel) return;
      setState(() => _servingLabel = label.trim());
    } catch (_) {}
  }

  void _focusSendOtpWhenComplete() {
    final digits = _phoneController.text.replaceAll(RegExp(r'\D'), '');
    if (digits.length != 10 || _sendOtpFocusNode.hasFocus || _isSendingOtp) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _sendOtpFocusNode.hasFocus || _isSendingOtp) return;
      final current = _phoneController.text.replaceAll(RegExp(r'\D'), '');
      if (current.length == 10) _sendOtpFocusNode.requestFocus();
    });
  }

  String _normalizeIndianNumber(String raw) {
    final digits = raw.replaceAll(RegExp(r'\D'), '');
    if (digits.startsWith('91') && digits.length > 10) {
      return digits.substring(digits.length - 10);
    }
    if (digits.length > 10) {
      return digits.substring(digits.length - 10);
    }
    return digits;
  }

  Future<void> _sendOtp() async {
    FocusScope.of(context).unfocus();

    final number = _normalizeIndianNumber(_phoneController.text);
    if (number.length != 10) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter a valid 10-digit number.')),
      );
      return;
    }

    setState(() => _isSendingOtp = true);

    try {
      if (AuthConfig.usesTwoFactor) {
        await ApiService.sendOtp('+91$number');
        if (!mounted) return;
        setState(() => _isSendingOtp = false);
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) =>
                OtpScreen(phoneNumber: '+91$number', verificationId: ''),
          ),
        );
        return;
      }

      if (kIsWeb) {
        final confirmationResult = await _auth.signInWithPhoneNumber(
          '+91$number',
        );
        if (!mounted) return;
        setState(() => _isSendingOtp = false);
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => OtpScreen(
              phoneNumber: '+91$number',
              verificationId: '',
              confirmationResult: confirmationResult,
            ),
          ),
        );
        return;
      }

      await _auth
          .verifyPhoneNumber(
            phoneNumber: '+91$number',
            verificationCompleted: (PhoneAuthCredential credential) async {
              try {
                await _auth.signInWithCredential(credential);
                if (!mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Phone number verified successfully.'),
                  ),
                );
              } on FirebaseAuthException catch (e) {
                if (!mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(e.message ?? 'Auto verification failed.'),
                  ),
                );
              }
            },
            verificationFailed: (FirebaseAuthException e) {
              if (!mounted) return;
              setState(() => _isSendingOtp = false);
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text(e.message ?? 'Verification failed.')),
              );
            },
            codeSent: (String verificationId, int? resendToken) {
              if (!mounted) return;
              setState(() => _isSendingOtp = false);
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => OtpScreen(
                    phoneNumber: '+91$number',
                    verificationId: verificationId,
                    resendToken: resendToken,
                  ),
                ),
              );
            },
            codeAutoRetrievalTimeout: (_) {
              if (!mounted) return;
              setState(() => _isSendingOtp = false);
            },
          )
          .timeout(const Duration(seconds: 45));
    } catch (e) {
      if (!mounted) return;
      setState(() => _isSendingOtp = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'We could not send the OTP. ${ApiService.userFacingError(e)}',
          ),
        ),
      );
    }
  }

  @override
  void dispose() {
    _phoneController.removeListener(_focusSendOtpWhenComplete);
    _phoneController.dispose();
    _phoneFocusNode.dispose();
    _sendOtpFocusNode.dispose();
    super.dispose();
  }

  Widget _buildWebLogin() {
    final theme = Theme.of(context);
    final form = ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 460),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: webLine),
          boxShadow: const [
            BoxShadow(
              color: Color(0x140E5A47),
              blurRadius: 28,
              offset: Offset(0, 16),
            ),
          ],
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(32, 28, 32, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (Navigator.canPop(context))
                Align(
                  alignment: Alignment.centerLeft,
                  child: IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(
                      Icons.arrow_back_ios_new_rounded,
                      size: 20,
                    ),
                    color: const Color(0xFF3A4644),
                  ),
                ),
              _HeaderSection(theme: theme, servingLabel: _servingLabel),
              const SizedBox(height: 22),
              _InputSection(
                controller: _phoneController,
                focusNode: _phoneFocusNode,
                onSubmit: _isSendingOtp ? null : _sendOtp,
              ),
              const SizedBox(height: 22),
              _SendOtpButton(
                focusNode: _sendOtpFocusNode,
                isLoading: _isSendingOtp,
                onTap: _isSendingOtp ? null : _sendOtp,
              ),
              const SizedBox(height: 22),
              const _TrustIndicatorsRow(),
              const SizedBox(height: 8),
              const _FooterLinks(),
            ],
          ),
        ),
      ),
    );

    return Scaffold(
      backgroundColor: webPageBackground,
      resizeToAvoidBottomInset: true,
      body: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth < 980) {
            return SafeArea(
              child: Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 32,
                  ),
                  child: form,
                ),
              ),
            );
          }
          return Row(
            children: [
              const Expanded(child: WebAuthAside()),
              Expanded(
                child: Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 40,
                      vertical: 32,
                    ),
                    child: form,
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (kIsWeb || widget.debugForceWebLayout) {
      return _buildWebLogin();
    }

    final theme = Theme.of(context);
    final size = MediaQuery.of(context).size;
    final isIos = _isIosLayout;

    final horizontalPadding = size.width * 0.07;
    final sectionGap = isIos ? 12.0 : size.height * 0.035;
    final topGap = isIos ? 8.0 : size.height * 0.03;

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAF9),
      resizeToAvoidBottomInset: true,
      body: SafeArea(
        child: Stack(
          children: [
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              child: IgnorePointer(
                child: Container(
                  height: size.height * 0.24,
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Color(0xFF0D5745),
                        Color(0x660D5745),
                        Color(0x00F8FAF9),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            LayoutBuilder(
              builder: (context, constraints) {
                return SingleChildScrollView(
                  physics: const BouncingScrollPhysics(),
                  keyboardDismissBehavior: isIos
                      ? ScrollViewKeyboardDismissBehavior.onDrag
                      : ScrollViewKeyboardDismissBehavior.manual,
                  padding: isIos
                      ? EdgeInsets.fromLTRB(
                          horizontalPadding,
                          12,
                          horizontalPadding,
                          12,
                        )
                      : EdgeInsets.symmetric(
                          horizontal: horizontalPadding,
                          vertical: 24,
                        ),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: constraints.maxHeight,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SizedBox(height: topGap),
                        if (Navigator.canPop(context))
                          Align(
                            alignment: Alignment.centerLeft,
                            child: IconButton(
                              onPressed: () => Navigator.pop(context),
                              icon: const Icon(
                                Icons.arrow_back_ios_new_rounded,
                                size: 20,
                              ),
                              color: const Color(0xFF3A4644),
                            ),
                          ),
                        _HeaderSection(
                          theme: theme,
                          servingLabel: _servingLabel,
                        ),
                        SizedBox(height: sectionGap),
                        _InputSection(
                          controller: _phoneController,
                          focusNode: _phoneFocusNode,
                          onSubmit: _isSendingOtp ? null : _sendOtp,
                        ),
                        SizedBox(height: sectionGap),
                        _SendOtpButton(
                          focusNode: _sendOtpFocusNode,
                          isLoading: _isSendingOtp,
                          onTap: _isSendingOtp ? null : _sendOtp,
                        ),
                        SizedBox(height: sectionGap),
                        const _TrustIndicatorsRow(),
                        const SizedBox(height: 20),
                        const _FooterLinks(),
                        if (!isIos) const SizedBox(height: 14),
                      ],
                    ),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _HeaderSection extends StatelessWidget {
  const _HeaderSection({required this.theme, required this.servingLabel});

  final ThemeData theme;
  final String servingLabel;

  @override
  Widget build(BuildContext context) {
    final isIos = _isIosLayout;
    return Column(
      children: [
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                kAppDisplayName,
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.visible,
                style: theme.textTheme.headlineSmall?.copyWith(
                  fontSize: isIos ? 22 : 26,
                  fontWeight: FontWeight.w800,
                  color: const Color(0xFF0A4638),
                  letterSpacing: -0.5,
                ),
              ),
              const SizedBox(width: 6),
              Icon(
                Icons.restaurant_menu_rounded,
                color: const Color(0xFF0E5A47),
                size: isIos ? 20 : 24,
              ),
            ],
          ),
        ),
        SizedBox(height: isIos ? 10 : 14),
        Text(
          'Society & Neighbourhood',
          textAlign: TextAlign.center,
          softWrap: true,
          style: theme.textTheme.titleMedium?.copyWith(
            fontSize: 15,
            color: const Color(0xFF4A5A57),
            height: 1.35,
          ),
        ),
        SizedBox(height: isIos ? 8 : 10),
        Text(
          'Now serving $servingLabel',
          key: const Key('login-serving-city'),
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: Color(0xFF0E5A47),
          ),
        ),
      ],
    );
  }
}

class _InputSection extends StatelessWidget {
  const _InputSection({
    required this.controller,
    required this.focusNode,
    this.onSubmit,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final VoidCallback? onSubmit;

  @override
  Widget build(BuildContext context) {
    const labelStyle = TextStyle(
      color: Color(0xFF8A4B3B),
      fontSize: 13,
      fontWeight: FontWeight.w700,
      letterSpacing: 1.6,
    );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(
          flex: 3,
          child: Container(
            height: 52,
            decoration: BoxDecoration(
              color: const Color(0xFFEFF2F1),
              borderRadius: BorderRadius.circular(12),
            ),
            alignment: Alignment.center,
            child: const Text(
              '+91',
              style: TextStyle(
                color: Color(0xFF283734),
                fontWeight: FontWeight.w600,
                fontSize: 18,
              ),
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          flex: 10,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              const Text('MOBILE NUMBER', style: labelStyle),
              const SizedBox(height: 8),
              Container(
                height: 52,
                decoration: BoxDecoration(
                  color: const Color(0xFFEFF2F1),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: TextField(
                  controller: controller,
                  focusNode: focusNode,
                  autofocus: true,
                  keyboardType: TextInputType.phone,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) {
                    if (controller.text.replaceAll(RegExp(r'\D'), '').length ==
                        10) {
                      onSubmit?.call();
                    }
                  },
                  inputFormatters: [
                    FilteringTextInputFormatter.digitsOnly,
                    LengthLimitingTextInputFormatter(10),
                  ],
                  style: const TextStyle(
                    fontSize: 20,
                    color: Color(0xFF223531),
                    fontWeight: FontWeight.w600,
                    letterSpacing: 1.2,
                  ),
                  decoration: const InputDecoration(
                    hintText: '99999 00000',
                    hintStyle: TextStyle(
                      color: Color(0xFFBCC4C1),
                      fontSize: 20,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 1.2,
                    ),
                    border: InputBorder.none,
                    contentPadding: EdgeInsets.symmetric(horizontal: 16),
                    counterText: '',
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _SendOtpButton extends StatelessWidget {
  const _SendOtpButton({
    required this.onTap,
    required this.isLoading,
    required this.focusNode,
  });

  final VoidCallback? onTap;
  final bool isLoading;
  final FocusNode focusNode;

  @override
  Widget build(BuildContext context) {
    final isIos = _isIosLayout;
    return SizedBox(
      height: isIos ? 44 : 48,
      child: ElevatedButton(
        focusNode: focusNode,
        onPressed: onTap,
        style:
            ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF0E5A47),
              foregroundColor: Colors.white,
              shape: const StadiumBorder(),
              elevation: 0,
              shadowColor: Colors.transparent,
              padding: const EdgeInsets.symmetric(horizontal: 20),
            ).copyWith(
              overlayColor: WidgetStatePropertyAll(
                Colors.white.withOpacity(0.07),
              ),
            ),
        child: isLoading
            ? SizedBox(
                width: isIos ? 18 : 20,
                height: isIos ? 18 : 20,
                child: const CircularProgressIndicator(
                  strokeWidth: 2.2,
                  color: Colors.white,
                ),
              )
            : Text(
                'Send OTP  →',
                style: TextStyle(
                  fontSize: isIos ? 15 : 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
      ),
    );
  }
}

class _TrustIndicatorsRow extends StatelessWidget {
  const _TrustIndicatorsRow();

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: const [
        Expanded(
          child: _TrustItem(
            icon: Icons.shield_moon_rounded,
            label: 'SAFE & SECURE',
          ),
        ),
        SizedBox(width: 12),
        Expanded(
          child: _TrustItem(
            icon: Icons.groups_rounded,
            label: 'SOCIETY &\nNEIGHBOURHOOD',
          ),
        ),
        SizedBox(width: 12),
        Expanded(
          child: _TrustItem(
            icon: Icons.verified_user_rounded,
            label: 'REGULATED',
          ),
        ),
      ],
    );
  }
}

class _TrustItem extends StatelessWidget {
  const _TrustItem({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final isIos = _isIosLayout;
    return Container(
      width: double.infinity,
      padding: EdgeInsets.symmetric(horizontal: 4, vertical: isIos ? 10 : 14),
      decoration: BoxDecoration(
        color: const Color(0xFFF1F4F3),
        borderRadius: BorderRadius.circular(22),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          _IconBadge(icon: icon),
          SizedBox(height: isIos ? 6 : 9),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              label,
              textAlign: TextAlign.center,
              softWrap: true,
              style: const TextStyle(
                fontSize: 11.5,
                height: 1.2,
                letterSpacing: 0.4,
                color: Color(0xFF243532),
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _IconBadge extends StatelessWidget {
  const _IconBadge({required this.icon});

  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return ClipPath(
      clipper: _HexagonClipper(),
      child: Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(
          color: const Color(0xFFE6F0ED),
          border: Border.all(color: const Color(0xFFD4E5E0), width: 1),
        ),
        child: Icon(icon, color: const Color(0xFF0E5A47), size: 18),
      ),
    );
  }
}

class _HexagonClipper extends CustomClipper<Path> {
  @override
  Path getClip(Size size) {
    final path = Path();
    final w = size.width;
    final h = size.height;

    path.moveTo(w * 0.5, 0);
    path.lineTo(w, h * 0.25);
    path.lineTo(w, h * 0.75);
    path.lineTo(w * 0.5, h);
    path.lineTo(0, h * 0.75);
    path.lineTo(0, h * 0.25);
    path.close();
    return path;
  }

  @override
  bool shouldReclip(covariant CustomClipper<Path> oldClipper) => false;
}

class _FooterLinks extends StatelessWidget {
  const _FooterLinks();

  void _openTerms(BuildContext context) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => const LegalScreen(
          title: 'Terms of Service',
          content: kTermsOfServiceBody,
        ),
      ),
    );
  }

  void _openPrivacy(BuildContext context) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => const LegalScreen(
          title: 'Privacy Policy',
          content: kPrivacyPolicyBody,
        ),
      ),
    );
  }

  void _openHelp(BuildContext context) {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const HelpCenterScreen()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isIos = _isIosLayout;
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: isIos ? 16 : 26),
      child: Column(
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                _FooterLinkText(
                  text: 'Terms of Service',
                  semanticLabel: 'Terms of Service',
                  widgetKey: const ValueKey('login-footer-terms'),
                  onTap: () => _openTerms(context),
                ),
                const _FooterLinkDot(),
                _FooterLinkText(
                  text: 'Privacy Policy',
                  semanticLabel: 'Privacy Policy',
                  widgetKey: const ValueKey('login-footer-privacy'),
                  onTap: () => _openPrivacy(context),
                ),
                const _FooterLinkDot(),
                _FooterLinkText(
                  text: 'Help Center',
                  semanticLabel: 'Help Center',
                  widgetKey: const ValueKey('login-footer-help'),
                  onTap: () => _openHelp(context),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          const WebFooterLegalNotice(),
        ],
      ),
    );
  }
}

class _FooterLinkDot extends StatelessWidget {
  const _FooterLinkDot();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.symmetric(horizontal: 8),
      child: Text(
        '·',
        style: TextStyle(
          color: Color(0xFF5E6A67),
          fontSize: 14,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _FooterLinkText extends StatelessWidget {
  const _FooterLinkText({
    required this.text,
    required this.semanticLabel,
    required this.widgetKey,
    required this.onTap,
  });

  final String text;
  final String semanticLabel;
  final Key widgetKey;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: semanticLabel,
      child: InkWell(
        key: widgetKey,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 2),
          child: Text(
            text,
            maxLines: 1,
            softWrap: false,
            style: const TextStyle(
              color: Color(0xFF5E6A67),
              fontSize: 14,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}
