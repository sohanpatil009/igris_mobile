import 'package:flutter/foundation.dart';

import '../net/discovery.dart';
import '../net/models.dart';
import 'identity.dart';

class EcoDeviceEntry {
  String id;
  String name;
  final String host;
  String deviceModel;
  bool isTrusted;
  int? fastswapPort;

  EcoDeviceEntry({
    required this.id,
    required this.name,
    required this.host,
    this.deviceModel = '',
    this.isTrusted = false,
    this.fastswapPort,
  });
}

class NotificationEntry {
  final String id;
  final String appName;
  final String title;
  final String body;
  final String sourceDeviceName;
  final DateTime timestamp;

  NotificationEntry({
    required this.id,
    required this.appName,
    required this.title,
    required this.body,
    required this.sourceDeviceName,
    required this.timestamp,
  });
}

class ClipboardEntry {
  final String content;
  final String sourceDeviceName;
  final DateTime timestamp;
  final bool fromPeer;

  ClipboardEntry({
    required this.content,
    required this.sourceDeviceName,
    required this.timestamp,
    this.fromPeer = false,
  });
}

class PairingRequest {
  final String host;
  final String senderName;
  final DateTime time;

  PairingRequest({
    required this.host,
    required this.senderName,
    required this.time,
  });
}

class AppState extends ChangeNotifier {
  AppState._();

  static final AppState instance = AppState._();

  final Identity identity = Identity.instance;

  final List<EcoDeviceEntry> devices = [];
  final List<NotificationEntry> notifications = [];
  final List<ClipboardEntry> clipboardHistory = [];
  final List<PairingRequest> pendingPairings = [];

  String lastAppliedHash = '';
  String lastPushedHash = '';

  String? _downloadDir;
  String? _certDir;

  bool _initialized = false;
  bool get initialized => _initialized;

  String get downloadDir => _downloadDir ?? '';
  String get certDir => _certDir ?? '';

  void setDownloadDir(String path) {
    _downloadDir = path;
    notifyListeners();
  }

  void setCertDir(String path) {
    _certDir = path;
    notifyListeners();
  }

  Future<void> init() async {
    if (_initialized) return;
    await identity.load();
    _initialized = true;
    notifyListeners();
  }

  EcoDeviceEntry? deviceByHost(String host) {
    for (final d in devices) {
      if (d.host == host) return d;
    }
    return null;
  }

  EcoDeviceEntry? deviceById(String id) {
    for (final d in devices) {
      if (d.id == id) return d;
    }
    return null;
  }

  List<EcoDeviceEntry> get trustedDevices =>
      devices.where((d) => d.isTrusted).toList();

  void upsertDiscovered(DiscoveredEcoDevice discovered) {
    final existing = deviceByHost(discovered.host);
    if (existing != null) {
      existing.id = discovered.info.deviceId;
      existing.name = discovered.info.deviceName;
      existing.deviceModel = discovered.info.deviceModel ?? '';
      existing.fastswapPort = discovered.info.fastswapPort;
    } else {
      devices.add(
        EcoDeviceEntry(
          id: discovered.info.deviceId,
          name: discovered.info.deviceName,
          host: discovered.host,
          deviceModel: discovered.info.deviceModel ?? '',
          isTrusted: identity.isTrustedIp(discovered.host),
          fastswapPort: discovered.info.fastswapPort,
        ),
      );
    }
    notifyListeners();
  }

  Future<void> markTrusted(EcoDeviceEntry device) async {
    device.isTrusted = true;
    await identity.trustIp(device.host);
    notifyListeners();
  }

  Future<void> markUntrusted(EcoDeviceEntry device) async {
    device.isTrusted = false;
    await identity.untrustIp(device.host);
    notifyListeners();
  }

  void addPairingRequest(String host, String senderName) {
    if (identity.isTrustedIp(host)) return;
    final existing = pendingPairings.where((p) => p.host == host).toList();
    if (existing.isNotEmpty) {
      pendingPairings.removeWhere((p) => p.host == host);
    }
    pendingPairings.add(
      PairingRequest(host: host, senderName: senderName, time: DateTime.now()),
    );
    notifyListeners();
  }

  Future<void> acceptPairing(PairingRequest req) async {
    await identity.trustIp(req.host);
    final device = deviceByHost(req.host);
    if (device != null) {
      await markTrusted(device);
    } else {
      devices.add(
        EcoDeviceEntry(
          id: '',
          name: req.senderName,
          host: req.host,
          isTrusted: true,
        ),
      );
      notifyListeners();
    }
    pendingPairings.remove(req);
    notifyListeners();
  }

  void dismissPairing(PairingRequest req) {
    pendingPairings.remove(req);
    notifyListeners();
  }

  void addNotification(NotificationSyncPayload payload) {
    notifications.insert(
      0,
      NotificationEntry(
        id: payload.notificationId,
        appName: payload.appName,
        title: payload.title,
        body: payload.body,
        sourceDeviceName: payload.sourceDeviceName,
        timestamp: DateTime.fromMillisecondsSinceEpoch(payload.timestamp),
      ),
    );
    if (notifications.length > 100) {
      notifications.removeRange(100, notifications.length);
    }
    notifyListeners();
  }

  void clearNotifications() {
    notifications.clear();
    notifyListeners();
  }

  void addRemoteClipboard(ClipboardSyncPayload payload) {
    final source =
        deviceById(payload.sourceDevice)?.name ?? payload.sourceDevice;
    clipboardHistory.insert(
      0,
      ClipboardEntry(
        content: payload.content,
        sourceDeviceName: source,
        timestamp: DateTime.fromMillisecondsSinceEpoch(payload.timestamp),
        fromPeer: true,
      ),
    );
    if (clipboardHistory.length > 50) {
      clipboardHistory.removeRange(50, clipboardHistory.length);
    }
    notifyListeners();
  }

  void addLocalClipboard(String content) {
    clipboardHistory.insert(
      0,
      ClipboardEntry(
        content: content,
        sourceDeviceName: identity.deviceName,
        timestamp: DateTime.now(),
      ),
    );
    if (clipboardHistory.length > 50) {
      clipboardHistory.removeRange(50, clipboardHistory.length);
    }
    notifyListeners();
  }
}
