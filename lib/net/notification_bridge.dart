import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../state/app_state.dart';
import 'eco_client.dart';
import 'models.dart';

void _log(String msg) => debugPrint('[IGRIS-NOTIF] $msg');

class NotificationBridge {
  static const _channel = EventChannel('igris/notifications');
  static const _settings = MethodChannel('igris/settings');

  final AppState _state = AppState.instance;
  StreamSubscription<dynamic>? _sub;
  bool _listening = false;

  Future<bool> hasAccess() async {
    try {
      return await _settings.invokeMethod('hasNotificationAccess') as bool? ??
          false;
    } catch (_) {
      return false;
    }
  }

  Future<void> requestAccess() async {
    try {
      await _settings.invokeMethod('openNotificationAccess');
    } catch (_) {}
  }

  void start() {
    if (_listening) return;
    _listening = true;
    _log('listening on channel igris/notifications');
    _sub = _channel.receiveBroadcastStream().listen(
      (event) {
        _log('event received: ${event is Map ? event['title'] : event}');
        _handleEvent(event);
      },
      onError: (e) {
        _log('event channel error: $e');
      },
    );
  }

  void stop() {
    _listening = false;
    _sub?.cancel();
    _sub = null;
  }

  Future<void> _handleEvent(dynamic event) async {
    if (event is! Map) return;
    final payload = NotificationSyncPayload(
      notificationId: event['notification_id']?.toString() ?? '',
      appName: event['app_name']?.toString() ?? '',
      title: event['title']?.toString() ?? '',
      body: event['body']?.toString() ?? '',
      sourceDeviceId: _state.identity.deviceId,
      sourceDeviceName: _state.identity.deviceName,
      timestamp:
          (event['timestamp'] as num?)?.toInt() ??
          DateTime.now().millisecondsSinceEpoch,
    );

    _log('received: ${payload.appName} - ${payload.title}');
    _state.addNotification(payload);

    final client = EcoClient();
    for (final ip in _state.identity.trustedIps) {
      _log('pushing to $ip:$ecoTlsPort');
      try {
        await client.pushNotification(
          ip,
          port: ecoTlsPort,
          useTls: true,
          payload: payload,
        );
        _log('pushed to $ip ok');
      } catch (e) {
        _log('push to $ip failed: $e');
      }
    }
  }
}
