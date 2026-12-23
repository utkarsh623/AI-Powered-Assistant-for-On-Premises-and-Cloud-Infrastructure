import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:infra_assist/features/auth/account_privacy.dart';
import 'package:infra_assist/features/auth/auth_repository.dart';
import 'package:infra_assist/features/auth/email_links.dart';

class ResendConfirmationButton extends ConsumerStatefulWidget {
  const ResendConfirmationButton({required this.emailController, super.key});
  final TextEditingController emailController;

  @override
  ConsumerState<ResendConfirmationButton> createState() => _ResendState();
}

class _ResendState extends ConsumerState<ResendConfirmationButton> {
  bool _busy = false;

  Future<void> _send() async {
    final email = widget.emailController.text.trim();
    if (_busy || ref.read(emailSendsProvider).blocked(email)) return;
    final messenger = ScaffoldMessenger.of(context);
    if (!isValidEmail(email)) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Enter your email address first.')),
      );
      return;
    }
    setState(() => _busy = true);
    try {
      await ref
          .read(emailSendsProvider.notifier)
          .send(
            email,
            () => ref
                .read(authRepositoryProvider)
                .resendConfirmation(email: email),
          );
      if (!mounted) return;
      messenger.showSnackBar(
        const SnackBar(
          content: Text('Check your inbox for the latest confirmation link.'),
        ),
      );
    } catch (err) {
      if (mounted) {
        messenger.showSnackBar(
          SnackBar(content: Text(emailRequestError(err, formatAuthError(err)))),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final sends = ref.watch(emailSendsProvider);
    return ValueListenableBuilder(
      valueListenable: widget.emailController,
      builder: (context, value, _) {
        final seconds = sends.remaining(value.text);
        return TextButton(
          onPressed: _busy || sends.blocked(value.text) ? null : _send,
          child: Text(
            _busy
                ? 'Sending…'
                : seconds > 0
                ? 'Resend available in ${seconds}s'
                : 'Resend confirmation email',
          ),
        );
      },
    );
  }
}

/// Keep the form first on smaller devices and when the keyboard is open.
class AuthFrame extends StatelessWidget {
  const AuthFrame({required this.child, super.key});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, size) {
        final wide =
            size.maxWidth >= 940 &&
            size.maxHeight >= 570 &&
            MediaQuery.textScalerOf(context).scale(1) <= 1.2;
        final inset = size.maxWidth < 500 ? 16.0 : 32.0;
        return Center(
          child: SingleChildScrollView(
            padding: EdgeInsets.all(inset),
            child: Container(
              constraints: BoxConstraints(maxWidth: wide ? 1000 : 470),
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: scheme.surface,
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: scheme.outlineVariant),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x100D2848),
                    blurRadius: 42,
                    offset: Offset(0, 14),
                  ),
                ],
              ),
              child: Stack(
                children: [
                  if (wide)
                    const Positioned.fill(
                      child: FractionallySizedBox(
                        alignment: Alignment.centerLeft,
                        widthFactor: .46,
                        child: _BrandPanel(),
                      ),
                    ),
                  Row(
                    children: [
                      if (wide) const Spacer(flex: 46),
                      Expanded(
                        flex: 54,
                        child: Container(
                          constraints: BoxConstraints(
                            minHeight: wide ? 530 : 0,
                          ),
                          alignment: Alignment.center,
                          padding: EdgeInsets.symmetric(
                            horizontal: wide ? 48 : inset,
                            vertical: wide ? 42 : 26,
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              AutofillGroup(child: child),
                              const PrivacyLink(),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _BrandPanel extends StatelessWidget {
  const _BrandPanel();

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xff0a1c39), Color(0xff103b60), Color(0xff08605f)],
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(36),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                Icon(Icons.dns_rounded, color: Color(0xff65e4d1), size: 30),
                SizedBox(width: 10),
                Text(
                  'InfraAssist',
                  style: TextStyle(
                    fontSize: 23,
                    letterSpacing: -.6,
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            const Expanded(child: ExcludeSemantics(child: _NetworkDiagram())),
            Text(
              'Troubleshoot with confidence.',
              style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                color: Colors.white,
                fontWeight: FontWeight.w700,
                height: 1.1,
                letterSpacing: -.8,
              ),
            ),
            const SizedBox(height: 14),
            const Text(
              'Get step-by-step checks for your servers, networks and cloud services. Follow each citation back to the original documentation.',
              style: TextStyle(
                color: Color(0xffd0e6f1),
                height: 1.55,
                fontSize: 15,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _NetworkDiagram extends StatelessWidget {
  const _NetworkDiagram();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: FittedBox(
        child: SizedBox(
          width: 360,
          height: 198,
          child: Stack(
            alignment: Alignment.center,
            children: [
              for (final width in [176.0, 132.0, 92.0])
                Container(
                  width: width,
                  height: width,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: const Color(0x4074e2de)),
                  ),
                ),
              const Divider(
                color: Color(0xff62c7c7),
                thickness: 1,
                indent: 32,
                endIndent: 32,
              ),
              for (final x in [-.56, .56])
                Align(
                  alignment: Alignment(x, 0),
                  child: const Icon(
                    Icons.circle,
                    size: 8,
                    color: Color(0xff92f1de),
                  ),
                ),
              for (final item in [
                (-.92, Icons.storage_rounded),
                (0.0, Icons.hub_outlined),
                (.92, Icons.cloud_outlined),
              ])
                Align(
                  alignment: Alignment(item.$1, 0),
                  child: Container(
                    padding: EdgeInsets.all(item.$1 == 0 ? 17 : 12),
                    decoration: BoxDecoration(
                      color: item.$1 == 0
                          ? const Color(0xff85f3d9)
                          : const Color(0xff153d59),
                      border: Border.all(color: const Color(0xff75c2cd)),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Icon(
                      item.$2,
                      color: item.$1 == 0
                          ? const Color(0xff0c3751)
                          : Colors.white,
                      size: item.$1 == 0 ? 36 : 26,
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
