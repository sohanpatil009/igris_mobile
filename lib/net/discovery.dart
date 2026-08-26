import 'dart:io';

import 'eco_client.dart';
import 'models.dart';

class DiscoveredEcoDevice {
  final EcoInfo info;
  final String host;

  DiscoveredEcoDevice({required this.info, required this.host});
}

class DiscoveryService {
  final EcoClient _client = EcoClient();

  static Future<String?> getLocalIpv4() async {
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      for (final iface in interfaces) {
        for (final addr in iface.addresses) {
          if (!addr.isLoopback && addr.address.isNotEmpty) {
            return addr.address;
          }
        }
      }
    } catch (_) {}
    return null;
  }

  static String subnetOf(String ip) {
    final parts = ip.split('.');
    if (parts.length != 4) return '';
    return '${parts[0]}.${parts[1]}.${parts[2]}';
  }

  Future<List<DiscoveredEcoDevice>> scan({
    String? localIp,
    int batchSize = 254,
    Duration probeTimeout = const Duration(milliseconds: 800),
  }) async {
    final local = localIp ?? await getLocalIpv4();
    if (local == null || local.isEmpty) return [];
    final subnet = subnetOf(local);
    if (subnet.isEmpty) return [];

    final results = <DiscoveredEcoDevice>[];
    final tasks = <Future<void>>[];

    for (var i = 1; i <= 254; i++) {
      final ip = '$subnet.$i';
      if (ip == local) continue;
      tasks.add(
        _probe(ip, probeTimeout).then((device) {
          if (device != null) results.add(device);
        }),
      );
      if (tasks.length >= batchSize) {
        await Future.wait(tasks);
        tasks.clear();
      }
    }
    if (tasks.isNotEmpty) {
      await Future.wait(tasks);
    }
    return results;
  }

  Future<DiscoveredEcoDevice?> _probe(String ip, Duration timeout) async {
    final info = await _client.fetchInfo(
      ip,
      port: ecoHttpPort,
      useTls: false,
      timeout: timeout,
    );
    if (info != null && info.deviceId.isNotEmpty && info.ecosystem) {
      return DiscoveredEcoDevice(info: info, host: ip);
    }
    return null;
  }
}
