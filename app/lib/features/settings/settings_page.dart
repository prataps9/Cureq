import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/providers.dart';
import '../../widgets/common.dart';
import '../shell/shell.dart';

class SettingsPage extends ConsumerStatefulWidget {
  const SettingsPage({super.key});
  @override
  ConsumerState<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends ConsumerState<SettingsPage> {
  String? _health;
  bool _checking = false;

  Future<void> _check() async {
    setState(() {
      _checking = true;
      _health = null;
    });
    try {
      final sw = Stopwatch()..start();
      final r = await ref.read(apiProvider).get('/health');
      _health = 'Online (${r['service']}) · ${sw.elapsedMilliseconds} ms';
    } catch (e) {
      _health = errorText(e);
    }
    if (mounted) setState(() => _checking = false);
  }

  Future<void> _editServer() async {
    final ctrl = TextEditingController(text: ref.read(serverUrlProvider));
    final url = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Server address'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          keyboardType: TextInputType.url,
          decoration: const InputDecoration(labelText: 'API server URL'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, ctrl.text),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (url != null && url.trim().isNotEmpty) {
      await ref.read(serverUrlProvider.notifier).set(url);
      _check();
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionProvider);
    final user = session.user;
    final server = ref.watch(serverUrlProvider);
    return PageFrame(
      title: 'Settings',
      maxWidth: 700,
      child: ListView(
        children: [
          if (user != null)
            Card(
              child: ListTile(
                leading: CircleAvatar(
                  radius: 24,
                  child: Text(initials(user.name)),
                ),
                title: Text(user.name),
                subtitle: Text(
                  [
                    titleCase(user.role),
                    if (user.email != null) user.email!,
                  ].join(' · '),
                ),
              ),
            ),
          const SizedBox(height: 12),
          Card(
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.dns_outlined),
                  title: const Text('Server'),
                  subtitle: Text(server),
                  trailing: const Icon(Icons.edit_outlined),
                  onTap: _editServer,
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.monitor_heart_outlined),
                  title: const Text('Connection test'),
                  subtitle: Text(
                    _checking
                        ? 'Checking…'
                        : (_health ?? 'Tap to check the server'),
                  ),
                  onTap: _check,
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: ListTile(
              leading: Icon(
                Icons.logout,
                color: Theme.of(context).colorScheme.error,
              ),
              title: const Text('Sign out'),
              onTap: () async {
                if (await confirm(
                  context,
                  'Sign out?',
                  'You will need to sign in again.',
                  action: 'Sign out',
                )) {
                  await ref.read(sessionProvider.notifier).logout();
                }
              },
            ),
          ),
        ],
      ),
    );
  }
}
