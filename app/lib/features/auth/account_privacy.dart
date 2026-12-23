import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:infra_assist/features/auth/auth_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

const policyUrl = 'https://infraassist-5fa92.web.app/privacy.html';

class PrivacyLink extends StatelessWidget {
  const PrivacyLink({super.key});

  @override
  Widget build(BuildContext context) {
    return TextButton.icon(
      icon: const Icon(Icons.open_in_new, size: 16),
      label: const Text('Privacy policy'),
      onPressed: () async {
        try {
          if (await launchUrl(Uri.parse(policyUrl))) return;
        } catch (_) {
          // Allow copying the address on devices without a browser.
        }
        if (context.mounted) {
          await showDialog<void>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: const Text('Open in a browser'),
              content: const SelectableText(policyUrl),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Close'),
                ),
              ],
            ),
          );
        }
      },
    );
  }
}

final deleteAccountProvider =
    Provider<Future<void> Function(String, String, String)>((ref) {
      final auth = ref.watch(authRepositoryProvider);
      return (id, email, password) async {
        if (auth.currentUserId != id) throw StateError('Account changed');
        await auth.signInWithPassword(email: email, password: password);
        if (auth.currentUserId != id) throw StateError('Account changed');
        final client = Supabase.instance.client;
        final response = await client.functions.invoke(
          'delete-account',
          body: {'confirm': 'delete:$id'},
        );
        if (response.status != 200 ||
            response.data is! Map<String, dynamic> ||
            (response.data as Map<String, dynamic>)['code'] != 'deleted') {
          throw StateError('Deletion incomplete');
        }
        if (auth.currentUserId == id) {
          // The server has already revoked the account and its sessions.
          await client.auth.signOut(scope: SignOutScope.local);
        }
      };
    });

class AccountPrivacyDialog extends ConsumerStatefulWidget {
  const AccountPrivacyDialog({
    required this.id,
    required this.email,
    required this.admin,
    super.key,
  });
  final String id;
  final String email;
  final bool admin;

  @override
  ConsumerState<AccountPrivacyDialog> createState() => _AccountPrivacyState();
}

class _AccountPrivacyState extends ConsumerState<AccountPrivacyDialog> {
  final password = TextEditingController();
  bool confirm = false;
  bool busy = false;
  String? error;

  @override
  void dispose() {
    password.dispose();
    super.dispose();
  }

  Future<void> remove() async {
    if (busy || password.text.isEmpty) return;
    setState(() {
      busy = true;
      error = null;
    });
    final messenger = ScaffoldMessenger.of(context);
    final dialog = ModalRoute.of(context);
    try {
      await ref.read(deleteAccountProvider)(
        widget.id,
        widget.email,
        password.text,
      );
      // Sign-out can replace the whole authenticated shell while this
      // dialog is still animating out. Never pop the new login page.
      if (dialog != null && dialog.isCurrent) {
        dialog.navigator?.removeRoute(dialog);
      }
      if (messenger.mounted) {
        messenger.showSnackBar(
          const SnackBar(content: Text('Your account has been deleted.')),
        );
      }
    } catch (e) {
      if (!mounted) return;
      password.clear();
      setState(() {
        busy = false;
        error = e is AuthException
            ? formatAuthError(e)
            : 'Could not confirm deletion. Check your connection and sign in again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !busy,
      child: AlertDialog(
        scrollable: true,
        title: Text(
          confirm ? 'Permanently delete account?' : 'Account and privacy',
        ),
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(widget.email, style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 12),
            if (!confirm) ...[
              const Text(
                'Manage individual chats in History. Use only synthetic logs and keep secrets out of questions.',
              ),
              const PrivacyLink(),
              if (widget.admin)
                const Text(
                  'Transfer administrator duties and have another administrator change your role to user before deleting your account.',
                )
              else
                TextButton.icon(
                  onPressed: () => setState(() => confirm = true),
                  icon: const Icon(Icons.delete_outline),
                  label: const Text('Delete account'),
                ),
            ] else ...[
              const Text(
                'This permanently removes your profile, chats, citations and feedback. You will be signed out. This cannot be undone.',
              ),
              const SizedBox(height: 16),
              TextField(
                controller: password,
                obscureText: true,
                enabled: !busy,
                autocorrect: false,
                enableSuggestions: false,
                decoration: const InputDecoration(
                  labelText: 'Current password',
                ),
              ),
              if (error != null)
                Text(
                  error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: busy ? null : () => Navigator.pop(context),
            child: Text(confirm ? 'Cancel' : 'Close'),
          ),
          if (confirm)
            ValueListenableBuilder(
              valueListenable: password,
              builder: (context, value, _) => FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: Theme.of(context).colorScheme.error,
                ),
                onPressed: busy || value.text.isEmpty ? null : remove,
                child: Text(busy ? 'Deleting…' : 'Delete permanently'),
              ),
            ),
        ],
      ),
    );
  }
}
