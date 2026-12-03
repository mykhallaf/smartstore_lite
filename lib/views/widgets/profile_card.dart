import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../../core/theme/app_theme.dart';
import '../../data/models/user_model.dart';

/// The signed-in user's profile at the top of Settings: name, email, role,
/// whether the session is offline, last sign-in, and a sign-out button.
class ProfileCard extends StatelessWidget {
  final AppUser user;

  /// True when signed in from the local cache, without Firebase.
  final bool isOfflineSession;

  /// Called after the user confirms signing out.
  final VoidCallback onSignOut;

  const ProfileCard({
    super.key,
    required this.user,
    required this.isOfflineSession,
    required this.onSignOut,
  });

  /// Up to two initials from the name, or the first letter of the email.
  static String initials(AppUser user) {
    final words = user.name.trim().split(RegExp(r'\s+')).where(
          (w) => w.isNotEmpty,
        );
    if (words.isNotEmpty) {
      return words.take(2).map((w) => w[0].toUpperCase()).join();
    }
    return user.email.isEmpty ? '?' : user.email[0].toUpperCase();
  }

  Future<void> _confirmSignOut(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Sign out?'),
        content: Text(
          isOfflineSession
              ? 'You are offline. You can sign in again offline with the '
                  'same email and password.'
              : 'You will need to sign in again to use the app.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Sign out'),
          ),
        ],
      ),
    );
    if (confirmed == true) onSignOut();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final spacing = theme.extension<AppSpacing>()!;
    final lastLogin = user.lastLoginAt;

    return Card(
      child: Padding(
        padding: EdgeInsets.all(spacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                CircleAvatar(
                  radius: 28,
                  child: Text(
                    initials(user),
                    style: theme.textTheme.titleLarge,
                  ),
                ),
                SizedBox(width: spacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        user.name.isEmpty ? user.email : user.name,
                        style: theme.textTheme.titleMedium,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        user.email,
                        style: theme.textTheme.bodyMedium,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            SizedBox(height: spacing.md),
            Wrap(
              spacing: spacing.sm,
              runSpacing: spacing.sm,
              children: [
                Chip(
                  avatar: Icon(
                    user.isManager
                        ? Icons.admin_panel_settings_outlined
                        : Icons.badge_outlined,
                  ),
                  label: Text(user.role.label),
                ),
                Chip(
                  avatar: Icon(
                    isOfflineSession ? Icons.cloud_off : Icons.cloud_done,
                  ),
                  label: Text(
                    isOfflineSession ? 'Offline session' : 'Online session',
                  ),
                ),
              ],
            ),
            if (lastLogin != null) ...[
              SizedBox(height: spacing.sm),
              Text(
                'Last sign-in: ${DateFormat('d MMM y, HH:mm').format(
                  DateTime.fromMillisecondsSinceEpoch(lastLogin),
                )}',
                style: theme.textTheme.bodySmall,
              ),
            ],
            SizedBox(height: spacing.md),
            OutlinedButton.icon(
              onPressed: () => _confirmSignOut(context),
              icon: const Icon(Icons.logout),
              label: const Text('Sign out'),
            ),
          ],
        ),
      ),
    );
  }
}
