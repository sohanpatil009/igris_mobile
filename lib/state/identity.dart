import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

class Identity {
  static const _keyId = 'igris.device_id';
  static const _keyName = 'igris.device_name';
  static const _keyTrustedIps = 'igris.trusted_ips';

  late String deviceId;
  late String deviceName;
  final List<String> trustedIps = [];
  bool _loaded = false;

  static final Identity instance = Identity._();

  Identity._();

  Future<void> load() async {
    if (_loaded) return;
    final prefs = await SharedPreferences.getInstance();
    var id = prefs.getString(_keyId);
    if (id == null || id.isEmpty) {
      id = const Uuid().v4();
      await prefs.setString(_keyId, id);
    }
    deviceId = id;
    deviceName = prefs.getString(_keyName) ?? 'igris-phone';
    trustedIps
      ..clear()
      ..addAll(prefs.getStringList(_keyTrustedIps) ?? []);
    _loaded = true;
  }

  Future<void> setDeviceName(String name) async {
    deviceName = name;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyName, name);
  }

  bool isTrustedIp(String ip) => trustedIps.contains(ip);

  Future<void> trustIp(String ip) async {
    if (!trustedIps.contains(ip)) {
      trustedIps.add(ip);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_keyTrustedIps, trustedIps);
    }
  }

  Future<void> untrustIp(String ip) async {
    trustedIps.remove(ip);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_keyTrustedIps, trustedIps);
  }
}
