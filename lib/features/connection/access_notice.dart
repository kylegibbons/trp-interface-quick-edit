import 'package:flutter/material.dart';

import '../../app/app_controller.dart';
import '../shared/external_navigation.dart';

/// Persistent explanation when the connection has less than control access.
class AccessNotice extends StatelessWidget {
  const AccessNotice({super.key, required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    if (!controller.connected || controller.effectiveAccess == 'control') {
      return const SizedBox.shrink();
    }
    final session = controller.session;
    final auth = session?.auth ?? false;
    final user = controller.effectiveUser ?? session?.user;
    final access = controller.effectiveAccess;
    final theme = Theme.of(context);

    final String explanation;
    if (!auth) {
      explanation =
          'Signing in is off. This interface is connected with '
          '${access ?? 'no'} access. Editing needs control access, so the '
          'interface owner must change this interface to control access.';
    } else if (user == null) {
      explanation =
          'You are not signed in (anonymous). Editing needs control access '
          'from both the interface and your user. Sign in as a user with '
          'control access to edit.';
    } else if (session?.appSignIn == true || session?.passkeys == true) {
      explanation =
          'Signed in as $user, but this connection has '
          '${access ?? 'no'} access. Editing needs control access from your '
          'user. Sign in as a user with control access; if editing is still '
          'disabled, the interface itself must be set to control access by '
          'its owner.';
    } else {
      explanation =
          'Signed in as $user, but this connection has '
          '${access ?? 'no'} access. Editing needs control access from both '
          'the interface and your user. Sign in as a user with control '
          'access; if editing is still disabled, this interface is '
          'listen-only and its owner must change its access to control.';
    }

    return Container(
      key: const Key('access-notice'),
      width: double.infinity,
      color: theme.colorScheme.secondaryContainer,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Current access: ${access ?? 'none'} · '
            '${user == null ? 'anonymous' : 'signed in as $user'}',
            key: const Key('access-notice-summary'),
            style: TextStyle(
              color: theme.colorScheme.onSecondaryContainer,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            explanation,
            key: const Key('access-notice-explanation'),
            style: TextStyle(color: theme.colorScheme.onSecondaryContainer),
          ),
          if (auth) ...[
            const SizedBox(height: 4),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextButton(
                  key: const Key('signin-link'),
                  onPressed: () => navigateToPath('/signin'),
                  child: const Text('/signin'),
                ),
                Text(
                  'Sign in to gain control access',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
