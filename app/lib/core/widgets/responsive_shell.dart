import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:infra_assist/core/theme/app_theme.dart';
import 'package:infra_assist/features/auth/account_privacy.dart';
import 'package:infra_assist/features/auth/auth_repository.dart';

class _NavTarget {
  const _NavTarget({
    required this.path,
    required this.label,
    required this.mobileLabel,
    required this.icon,
  });

  final String path;
  final String label;
  final String mobileLabel;
  final IconData icon;
}

class ResponsiveShell extends ConsumerWidget {
  const ResponsiveShell({
    required this.currentPath,
    required this.child,
    super.key,
  });

  final String currentPath;
  final Widget child;

  static const double kDesktopMinWidth = 760.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final authState = ref.watch(authControllerProvider);
    final themeMode = ref.watch(themeModeProvider);
    final isDark =
        themeMode == ThemeMode.dark ||
        (themeMode == ThemeMode.system &&
            MediaQuery.platformBrightnessOf(context) == Brightness.dark);

    final targets = <_NavTarget>[
      const _NavTarget(
        path: '/chat',
        label: 'Ask Assistant',
        mobileLabel: 'Ask',
        icon: Icons.chat_bubble_outline_rounded,
      ),
      const _NavTarget(
        path: '/history',
        label: 'History',
        mobileLabel: 'History',
        icon: Icons.history_rounded,
      ),
      const _NavTarget(
        path: '/logs',
        label: 'Logs',
        mobileLabel: 'Logs',
        icon: Icons.manage_search_rounded,
      ),
      if (authState.isAdmin) ...[
        const _NavTarget(
          path: '/admin',
          label: 'Sources (Admin)',
          mobileLabel: 'Sources',
          icon: Icons.admin_panel_settings_outlined,
        ),
        const _NavTarget(
          path: '/evaluation',
          label: 'Evaluation',
          mobileLabel: 'Evaluation',
          icon: Icons.assessment_outlined,
        ),
      ],
    ];

    void navigate(int index) {
      final messenger = ScaffoldMessenger.of(context);
      messenger.clearSnackBars();
      messenger.removeCurrentSnackBar();
      context.go(targets[index].path);
    }

    var selectedIndex = targets.indexWhere(
      (t) => currentPath.startsWith(t.path),
    );
    if (selectedIndex < 0) {
      selectedIndex = 0;
    }

    final userLabel =
        authState.profileBundle?.user.name ?? authState.email ?? 'Operator';

    return LayoutBuilder(
      builder: (context, constraints) {
        final isWide = constraints.maxWidth >= kDesktopMinWidth;

        return Scaffold(
          appBar: AppBar(
            title: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.dns_rounded,
                  size: 26,
                  color: Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(width: 10),
                const Flexible(
                  child: Text('InfraAssist', overflow: TextOverflow.ellipsis),
                ),
              ],
            ),
            actions: [
              if (authState.profileError != null)
                IconButton(
                  tooltip: 'Profile unavailable. Retry connection',
                  icon: Icon(
                    Icons.cloud_off_outlined,
                    color: Theme.of(context).colorScheme.error,
                  ),
                  onPressed: () => ref
                      .read(authControllerProvider.notifier)
                      .refreshProfile(),
                ),
              if (isWide)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 200),
                      child: Text(
                        authState.isAdmin ? '$userLabel (Admin)' : userLabel,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.labelLarge,
                      ),
                    ),
                  ),
                ),
              IconButton(
                tooltip: isDark
                    ? 'Switch to light theme'
                    : 'Switch to dark theme',
                onPressed: () => ref
                    .read(themeModeProvider.notifier)
                    .toggleLightDark(MediaQuery.platformBrightnessOf(context)),
                icon: Icon(
                  isDark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
                ),
              ),
              IconButton(
                tooltip: 'Account and privacy',
                onPressed: () => showDialog<void>(
                  context: context,
                  barrierDismissible: false,
                  builder: (_) => AccountPrivacyDialog(
                    id: authState.userId ?? '',
                    email: authState.email ?? '',
                    admin: authState.isAdmin,
                  ),
                ),
                icon: const Icon(Icons.account_circle_outlined),
              ),
              IconButton(
                tooltip: 'Sign out',
                onPressed: () async {
                  try {
                    await ref.read(authControllerProvider.notifier).signOut();
                  } catch (err) {
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text(formatAuthError(err))),
                      );
                    }
                  }
                },
                icon: const Icon(Icons.logout_rounded),
              ),
              const SizedBox(width: 4),
            ],
          ),
          body: FocusTraversalGroup(
            child: isWide
                ? Row(
                    children: [
                      FocusTraversalGroup(
                        child: NavigationRail(
                          scrollable: true,
                          selectedIndex: selectedIndex,
                          labelType: NavigationRailLabelType.all,
                          onDestinationSelected: navigate,
                          destinations: <NavigationRailDestination>[
                            for (final target in targets)
                              NavigationRailDestination(
                                icon: Icon(target.icon),
                                label: Text(target.label),
                              ),
                          ],
                        ),
                      ),
                      const VerticalDivider(width: 1),
                      Expanded(child: child),
                    ],
                  )
                : child,
          ),
          bottomNavigationBar: isWide
              ? null
              : MediaQuery.viewInsetsOf(context).bottom > 0
              ? null
              : NavigationBar(
                  selectedIndex: selectedIndex,
                  labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
                  onDestinationSelected: navigate,
                  destinations: <NavigationDestination>[
                    for (final target in targets)
                      NavigationDestination(
                        icon: Icon(target.icon),
                        label: target.mobileLabel,
                        tooltip: target.label,
                      ),
                  ],
                ),
        );
      },
    );
  }
}
