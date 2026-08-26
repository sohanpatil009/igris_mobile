import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../state/app_state.dart';
import 'eco_client.dart';
import 'models.dart';

void _log(String msg) => debugPrint('[IGRIS-CLIPBOARD] $msg');

class ClipboardManager {
  final AppState _state = AppState.instance;
  final EcoClient _client = EcoClient();
  Timer? _pollTimer;
  bool _running = false;

  String hashText(String text) => sha256.convert(utf8.encode(text)).toString();

  void start() {
    if (_running) return;
    _running = true;
    _pollTimer = Timer.periodic(const Duration(seconds: 1), (_) => _poll());
  }

  void stop() {
    _running = false;
    _pollTimer?.cancel();
    _pollTimer = null;
  }

  Future<void> _poll() async {
    try {
      final data = await Clipboard.getData('text/plain');
      final text = data?.text ?? '';
      if (text.isEmpty) return;

      final hash = hashText(text);
      if (hash == _state.lastAppliedHash) return;
      if (hash == _state.lastPushedHash) return;

      _state.lastPushedHash = hash;
      _state.addLocalClipboard(text);
      _log(
        'local clipboard: len=${text.length} trusted=${_state.trustedDevices.length}',
      );

      final payload = ClipboardSyncPayload(
        contentHash: hash,
        content: text,
        contentType: 'text/plain',
        sourceDevice: _state.identity.deviceId,
        timestamp: DateTime.now().millisecondsSinceEpoch,
      );

      for (final device in _state.trustedDevices) {
        try {
          await _client.pushClipboard(
            device.host,
            port: ecoTlsPort,
            useTls: true,
            payload: payload,
          );
          _log('pushed to ${device.host} ok');
        } catch (e) {
          _log('push to ${device.host} FAILED: $e');
        }
      }
    } catch (_) {}
  }

  Future<bool> applyReceived(ClipboardSyncPayload payload) async {
    final hash = hashText(payload.content);
    if (hash != payload.contentHash) return false;

    _state.lastAppliedHash = hash;
    _state.addRemoteClipboard(payload);
    try {
      await Clipboard.setData(ClipboardData(text: payload.content));
      return true;
    } catch (_) {
      return false;
    }
  }
}
