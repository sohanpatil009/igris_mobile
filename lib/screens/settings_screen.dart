import 'package:flutter/material.dart';

import '../state/app_state.dart';
import '../state/ecosystem_service.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final TextEditingController _nameController;
  bool _notifAccess = false;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(
      text: AppState.instance.identity.deviceName,
    );
    EcosystemService.instance.notificationBridge.hasAccess().then((ok) {
      if (mounted) setState(() => _notifAccess = ok);
    });
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: AppState.instance,
      builder: (context, _) {
        final state = AppState.instance;
        final service = EcosystemService.instance;
        return Scaffold(
          appBar: AppBar(title: const Text('Settings')),
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Device Name',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _nameController,
                              decoration: const InputDecoration(
                                hintText: 'igris-phone',
                                isDense: true,
                                border: OutlineInputBorder(),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          FilledButton(
                            onPressed: () async {
                              final messenger = ScaffoldMessenger.of(context);
                              await state.identity.setDeviceName(
                                _nameController.text.trim().isEmpty
                                    ? 'igris-phone'
                                    : _nameController.text.trim(),
                              );
                              messenger.showSnackBar(
                                const SnackBar(content: Text('Name updated')),
                              );
                            },
                            child: const Text('Save'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'Device ID: ${state.identity.deviceId}',
                        style: TextStyle(
                          fontSize: 11,
                          color: Colors.grey.shade500,
                          fontFamily: 'monospace',
                        ),
                      ),
                      Text(
                        'Local IP: ${service.localIp ?? 'unknown'}',
                        style: TextStyle(
                          fontSize: 11,
                          color: Colors.grey.shade500,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'LINKED DEVICES',
                        style: TextStyle(
                          fontSize: 12,
                          letterSpacing: 1.5,
                          fontWeight: FontWeight.bold,
                          color: Colors.grey.shade500,
                        ),
                      ),
                      const SizedBox(height: 8),
                      if (state.trustedDevices.isEmpty)
                        Text(
                          'No linked devices',
                          style: TextStyle(
                            fontSize: 12,
                            color: Colors.grey.shade600,
                          ),
                        )
                      else
                        for (final d in state.trustedDevices)
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            dense: true,
                            leading: const Icon(Icons.laptop_mac, size: 20),
                            title: Text(
                              '${d.name} (${d.host})',
                              style: const TextStyle(fontSize: 13),
                            ),
                            trailing: IconButton(
                              icon: const Icon(
                                Icons.link_off,
                                color: Colors.redAccent,
                                size: 18,
                              ),
                              onPressed: () => state.markUntrusted(d),
                            ),
                          ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Card(
                child: ListTile(
                  leading: Icon(
                    _notifAccess
                        ? Icons.notifications_active
                        : Icons.notifications_off,
                    color: _notifAccess ? Colors.greenAccent : Colors.grey,
                  ),
                  title: const Text('Notification Mirror'),
                  subtitle: Text(
                    _notifAccess
                        ? 'Enabled — phone notifications sync to linked devices'
                        : 'Tap to enable notification access in Android settings',
                    style: const TextStyle(fontSize: 12),
                  ),
                  trailing: _notifAccess
                      ? null
                      : FilledButton.tonal(
                          onPressed: () async {
                            await EcosystemService.instance.notificationBridge
                                .requestAccess();
                            final ok = await EcosystemService
                                .instance
                                .notificationBridge
                                .hasAccess();
                            if (mounted) setState(() => _notifAccess = ok);
                          },
                          child: const Text('ENABLE'),
                        ),
                ),
              ),
              const SizedBox(height: 16),
              Card(
                child: ListTile(
                  leading: const Icon(Icons.info_outline, color: Colors.cyan),
                  title: const Text('About IGRIS Mobile'),
                  subtitle: const Text(
                    'Companion app for the IGRIS ecosystem.\nClipboard sync · Notifications · FastSwap files',
                    style: TextStyle(fontSize: 12),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
