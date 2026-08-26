import 'dart:async';

import 'package:flutter/foundation.dart';

import '../net/clipboard_manager.dart';
import '../net/eco_client.dart';
import '../net/discovery.dart';
import '../net/eco_server.dart';
import '../net/notification_bridge.dart';
import '../src/rust/api/transfer.dart';
import '../state/app_state.dart';

class EcosystemService {
  EcosystemService._();

  static final EcosystemService instance = EcosystemService._();

  final AppState _state = AppState.instance;
  final DiscoveryService _discovery = DiscoveryService();
  final EcoClient _eco = EcoClient();

  late final ClipboardManager clipboard = ClipboardManager();
  late final EcoServer ecoServer = EcoServer(clipboard: clipboard);
  final NotificationBridge notificationBridge = NotificationBridge();

  Timer? _scanTimer;
  bool _running = false;
  String? _localIp;

  String? get localIp => _localIp;

  bool get isRustServerRunning => false;

  Stream<List<PendingTransferView>> get pendingTransfersStream =>
      const Stream.empty();

  Future<void> start() async {
    if (_running) return;
    _running = true;

    await _state.init();
    _localIp = await DiscoveryService.getLocalIpv4();

    await ecoServer.start();
    clipboard.start();
    notificationBridge.start();

    _scanTimer = Timer.periodic(const Duration(seconds: 30), (_) => scan());

    unawaited(scan());
  }

  Future<void> scan() async {
    final devices = await _discovery.scan(localIp: _localIp);
    for (final d in devices) {
      _state.upsertDiscovered(d);
    }
  }

  Future<void> pairWith(String host) async {
    final identity = _state.identity;
    try {
      await _eco.pairRequest(
        host,
        senderId: identity.deviceId,
        senderName: identity.deviceName,
      );
    } catch (e) {
      debugPrint('[IGRIS-LINK] pairRequest to $host FAILED: $e');
      rethrow;
    }
    final device = _state.deviceByHost(host);
    if (device == null) {
      debugPrint('[IGRIS-LINK] deviceByHost($host) returned null');
    } else {
      await _state.markTrusted(device);
      debugPrint('[IGRIS-LINK] marked trusted: $host');
    }
  }

  Future<String> sendFiles(
    String host,
    List<({String path, String name})> files, {
    int? port,
    void Function(String fileId, int sent, int total)? onFileProgress,
    void Function(int fileIndex, int totalFiles)? onFileStarted,
  }) {
    throw UnsupportedError('File transfer is disabled');
  }

  Future<void> approveTransfer(String sessionId) {
    throw UnsupportedError('File transfer is disabled');
  }

  Future<void> denyTransfer(String sessionId) {
    throw UnsupportedError('File transfer is disabled');
  }

  void stop() {
    _running = false;
    _scanTimer?.cancel();
    clipboard.stop();
    notificationBridge.stop();
    ecoServer.stop();
  }
}