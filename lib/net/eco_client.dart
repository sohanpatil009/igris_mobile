import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

import 'models.dart';

const int ecoHttpPort = 53327;
const int ecoTlsPort = 53328;
const int fastswapHttpPort = 53317;
const int fastswapTlsPort = 53318;
const Duration peerRequestTimeout = Duration(seconds: 5);

http.Client insecureHttpClient() {
  final inner = HttpClient()
    ..connectionTimeout = peerRequestTimeout
    ..idleTimeout = const Duration(seconds: 30);
  inner.badCertificateCallback = (cert, host, port) => true;
  return IOClient(inner);
}

class EcoClient {
  Future<Map<String, dynamic>> _request(
    String host,
    int port,
    String method,
    String path, {
    Map<String, dynamic>? body,
    bool useTls = true,
    Duration? timeout,
  }) async {
    final scheme = useTls ? 'https' : 'http';
    final uri = Uri.parse('$scheme://$host:$port$path');
    final request = http.Request(method, uri);
    if (body != null) {
      request.headers['Content-Type'] = 'application/json';
      request.body = jsonEncode(body);
    }
    final client = insecureHttpClient();
    try {
      final streamed = await client
          .send(request)
          .timeout(timeout ?? peerRequestTimeout);
      final response = await http.Response.fromStream(streamed);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw HttpException(
          '$method $uri -> HTTP ${response.statusCode}: ${response.body}',
        );
      }
      if (response.body.isEmpty) return {};
      return jsonDecode(response.body) as Map<String, dynamic>;
    } finally {
      client.close();
    }
  }

  Future<EcoInfo?> fetchInfo(
    String host, {
    int port = ecoHttpPort,
    bool useTls = false,
    Duration? timeout,
  }) async {
    try {
      final json = await _request(
        host,
        port,
        'GET',
        '/api/ecosystem/v1/info',
        useTls: useTls,
        timeout: timeout,
      );
      return EcoInfo.fromJson(json);
    } catch (_) {
      return null;
    }
  }

  Future<PairResponse> pairRequest(
    String host, {
    int port = ecoTlsPort,
    bool useTls = true,
    required String senderId,
    required String senderName,
  }) async {
    final json = await _request(
      host,
      port,
      'POST',
      '/api/ecosystem/v1/pair/request',
      body: PairRequestPayload(
        senderId: senderId,
        senderName: senderName,
        senderPort: ecoTlsPort,
      ).toJson(),
      useTls: useTls,
    );
    return PairResponse.fromJson(json);
  }

  Future<void> pairUntrust(
    String host,
    String deviceId, {
    bool useTls = true,
    int port = ecoTlsPort,
  }) async {
    await _request(
      host,
      port,
      'POST',
      '/api/ecosystem/v1/pair/untrust',
      body: {'device_id': deviceId},
      useTls: useTls,
    );
  }

  Future<void> pushClipboard(
    String host, {
    int port = ecoTlsPort,
    bool useTls = true,
    required ClipboardSyncPayload payload,
  }) async {
    await _request(
      host,
      port,
      'POST',
      '/api/ecosystem/v1/clipboard/sync',
      body: payload.toJson(),
      useTls: useTls,
    );
  }

  Future<void> pushNotification(
    String host, {
    int port = ecoTlsPort,
    bool useTls = true,
    required NotificationSyncPayload payload,
  }) async {
    await _request(
      host,
      port,
      'POST',
      '/api/ecosystem/v1/notification/sync',
      body: payload.toJson(),
      useTls: useTls,
    );
  }

  Future<void> pushNotificationReply(
    String host, {
    int port = ecoTlsPort,
    bool useTls = true,
    required NotificationReplyPayload payload,
  }) async {
    await _request(
      host,
      port,
      'POST',
      '/api/ecosystem/v1/notification/reply',
      body: payload.toJson(),
      useTls: useTls,
    );
  }
}
