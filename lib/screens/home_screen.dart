import 'package:flutter/material.dart';

import '../state/app_state.dart';
import '../state/ecosystem_service.dart';
import 'clipboard_screen.dart';
import 'files_screen.dart';
import 'notifications_screen.dart';
import 'settings_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _index = 0;

  static const _screens = [
    DevicesScreen(),
    ClipboardScreen(),
    NotificationsScreen(),
    FilesScreen(),
    SettingsScreen(),
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: _screens[_index],
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (i) => setState(() => _index = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.devices), label: 'Devices'),
          NavigationDestination(
            icon: Icon(Icons.content_paste),
            label: 'Clipboard',
          ),
          NavigationDestination(
            icon: Icon(Icons.notifications),
            label: 'Notifs',
          ),
          NavigationDestination(icon: Icon(Icons.swap_vert), label: 'Files'),
          NavigationDestination(icon: Icon(Icons.settings), label: 'Settings'),
        ],
      ),
    );
  }
}

class DevicesScreen extends StatefulWidget {
  const DevicesScreen({super.key});

  @override
  State<DevicesScreen> createState() => _DevicesScreenState();
}

class _DevicesScreenState extends State<DevicesScreen> {
  bool _scanning = false;
  String? _status;

  @override
  void initState() {
    super.initState();
    EcosystemService.instance.start().then((_) {
      if (mounted) setState(() {});
    });
    _scan();
  }

  Future<void> _scan() async {
    setState(() {
      _scanning = true;
      _status = 'Scanning subnet...';
    });
    try {
      await EcosystemService.instance.scan();
      if (mounted) {
        setState(() => _status = 'Scan complete');
      }
    } catch (e) {
      if (mounted) setState(() => _status = 'Scan failed: $e');
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  Future<void> _pair(AppState state, EcoDeviceEntry device) async {
    setState(() => _status = 'Linking ${device.name}...');
    try {
      await EcosystemService.instance.pairWith(device.host);
      debugPrint('[IGRIS-LINK] linked ${device.name} (${device.host})');
      if (mounted) setState(() => _status = '${device.name} linked');
    } catch (e) {
      debugPrint('[IGRIS-LINK] link ${device.name} (${device.host}) FAILED: $e');
      if (mounted) setState(() => _status = 'Link failed: $e');
    }
  }

  Future<void> _unpair(AppState state, EcoDeviceEntry device) async {
    debugPrint('[IGRIS-LINK] unlinking ${device.name} (${device.host})');
    await state.markUntrusted(device);
    debugPrint('[IGRIS-LINK] unlinked ${device.name} (${device.host})');
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: AppState.instance,
      builder: (context, _) {
        final state = AppState.instance;
        return Scaffold(
          appBar: AppBar(
            title: const Text('IGRIS Ecosystem'),
            actions: [
              IconButton(
                onPressed: _scanning ? null : _scan,
                icon: _scanning
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.refresh),
              ),
            ],
          ),
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (_status != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(
                    _status!,
                    style: TextStyle(color: Colors.cyan.shade200, fontSize: 13),
                  ),
                ),
              Text(
                'DEVICES',
                style: TextStyle(
                  fontSize: 12,
                  letterSpacing: 1.5,
                  fontWeight: FontWeight.bold,
                  color: Colors.grey.shade500,
                ),
              ),
              const SizedBox(height: 8),
              if (state.devices.isEmpty)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      children: [
                        Icon(
                          Icons.wifi_tethering,
                          size: 48,
                          color: Colors.grey.shade600,
                        ),
                        const SizedBox(height: 12),
                        const Text(
                          'No devices found yet',
                          style: TextStyle(fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Make sure IGRIS is running on your PC on the same WiFi.\nTap refresh to rescan.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 12,
                            color: Colors.grey.shade500,
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              else
                for (final device in state.devices)
                  Card(
                    margin: const EdgeInsets.only(bottom: 10),
                    child: ListTile(
                      leading: CircleAvatar(
                        backgroundColor: device.isTrusted
                            ? Colors.green.withValues(alpha: 0.2)
                            : Colors.blueGrey.shade800,
                        child: Icon(
                          Icons.laptop_mac,
                          color: device.isTrusted
                              ? Colors.greenAccent
                              : Colors.white70,
                        ),
                      ),
                      title: Text(
                        device.name,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      subtitle: Text(
                        '${device.host} · ${device.deviceModel}',
                        style: const TextStyle(fontSize: 12),
                      ),
                      trailing: device.isTrusted
                          ? IconButton(
                              icon: const Icon(
                                Icons.link_off,
                                color: Colors.grey,
                              ),
                              onPressed: () => _unpair(state, device),
                              tooltip: 'Unlink',
                            )
                          : FilledButton.tonal(
                              onPressed: () => _pair(state, device),
                              child: const Text('LINK'),
                            ),
                    ),
                  ),
              const SizedBox(height: 16),
              if (state.pendingPairings.isNotEmpty) ...[
                Text(
                  'PAIRING REQUESTS',
                  style: TextStyle(
                    fontSize: 12,
                    letterSpacing: 1.5,
                    fontWeight: FontWeight.bold,
                    color: Colors.grey.shade500,
                  ),
                ),
                const SizedBox(height: 8),
                for (final req in state.pendingPairings)
                  Card(
                    margin: const EdgeInsets.only(bottom: 10),
                    child: ListTile(
                      leading: const CircleAvatar(
                        child: Icon(Icons.person_add),
                      ),
                      title: Text(req.senderName),
                      subtitle: Text(req.host),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            icon: const Icon(
                              Icons.check,
                              color: Colors.greenAccent,
                            ),
                            onPressed: () => state.acceptPairing(req),
                          ),
                          IconButton(
                            icon: const Icon(
                              Icons.close,
                              color: Colors.redAccent,
                            ),
                            onPressed: () => state.dismissPairing(req),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ],
          ),
        );
      },
    );
  }
}
