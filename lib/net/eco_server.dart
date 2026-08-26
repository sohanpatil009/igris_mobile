import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;

import '../state/app_state.dart';
import '../state/identity.dart';
import 'clipboard_manager.dart';
import 'eco_client.dart';
import 'models.dart';

void _log(String msg) => debugPrint('[IGRIS-ECO-SERVER] $msg');

class EcoServer {
  final AppState _state = AppState.instance;
  final ClipboardManager clipboard;
  final Identity _identity = Identity.instance;

  HttpServer? _httpServer;
  HttpServer? _tlsServer;
  SecurityContext? _securityContext;
  bool _running = false;

  EcoServer({required this.clipboard});

  Future<void> _ensureSecurityContext() async {
    if (_securityContext != null) return;
    final cert = await rootBundle.loadString(
      'assets/certs/igris_mobile_cert.pem',
    );
    final key = await rootBundle.loadString(
      'assets/certs/igris_mobile_key.pem',
    );
    final ctx = SecurityContext();
    ctx.useCertificateChainBytes(utf8.encode(cert));
    ctx.usePrivateKeyBytes(utf8.encode(key));
    _securityContext = ctx;
  }

  Future<void> start() async {
    if (_running) return;
    _running = true;
    await _ensureSecurityContext();

    final handler = _handleRequest;

    try {
      _httpServer = await HttpServer.bind(InternetAddress.anyIPv4, ecoHttpPort);
      _httpServer!.listen(handler);
      _log('HTTP server on :$ecoHttpPort');
    } catch (e) {
      _log('HTTP server failed on :$ecoHttpPort (port in use?): $e');
    }

    try {
      _tlsServer = await HttpServer.bindSecure(
        InternetAddress.anyIPv4,
        ecoTlsPort,
        _securityContext!,
      );
      _tlsServer!.listen(handler);
      _log('TLS server on :$ecoTlsPort');
    } catch (e) {
      _log('TLS server failed on :$ecoTlsPort (port in use?): $e');
    }
  }

  Future<void> stop() async {
    _running = false;
    await _httpServer?.close(force: true);
    await _tlsServer?.close(force: true);
    _httpServer = null;
    _tlsServer = null;
  }

  Future<void> _handleRequest(HttpRequest request) async {
    try {
      final path = request.uri.path;
      final method = request.method;

      if (method == 'GET' && path == '/api/ecosystem/v1/info') {
        await _json(request.response, {
          'status': 'ok',
          'ecosystem': true,
          'clipboard_sync': true,
          'device_id': _identity.deviceId,
          'device_name': _identity.deviceName,
        });
        return;
      }

      final ip = request.connectionInfo?.remoteAddress.address ?? '';
      if (!_identity.isTrustedIp(ip)) {
        await _json(request.response, {'status': 'forbidden'}, statusCode: 403);
        return;
      }

      if (method == 'POST' && path == '/api/ecosystem/v1/clipboard/sync') {
        final body =
            jsonDecode(await utf8.decoder.bind(request).join())
                as Map<String, dynamic>;
        final payload = ClipboardSyncPayload.fromJson(body);
        _log(
          'clipboard/sync received from $ip: hash=${payload.contentHash} len=${payload.content.length}',
        );
        final applied = await clipboard.applyReceived(payload);
        _log('clipboard applied: $applied');
        await _json(request.response, {'status': 'ok'});
        return;
      }

      if (method == 'POST' && path == '/api/ecosystem/v1/notification/sync') {
        final body =
            jsonDecode(await utf8.decoder.bind(request).join())
                as Map<String, dynamic>;
        _state.addNotification(NotificationSyncPayload.fromJson(body));
        await _json(request.response, {'status': 'ok'});
        return;
      }

      if (method == 'POST' && path == '/api/ecosystem/v1/pair/request') {
        final body =
            jsonDecode(await utf8.decoder.bind(request).join())
                as Map<String, dynamic>;
        final senderName = body['sender_name'] as String? ?? 'unknown';
        _state.addPairingRequest(ip, senderName);
        await _json(request.response, {
          'status': 'ok',
          'trusted': true,
          'receiver_id': _identity.deviceId,
          'receiver_name': _identity.deviceName,
        });
        return;
      }

      if (method == 'POST' && path == '/api/ecosystem/v1/pair/untrust') {
        await _json(request.response, {'status': 'ok'});
        return;
      }

      if (method == 'POST' && path == '/api/ecosystem/v1/notification/reply') {
        await _json(request.response, {'status': 'ok'});
        return;
      }

      await _json(request.response, {'status': 'not_found'}, statusCode: 404);
    } catch (e) {
      try {
        request.response.statusCode = HttpStatus.internalServerError;
        request.response
          ..headers.contentType = ContentType.json
          ..write(jsonEncode({'status': 'error'}));
        await request.response.close();
      } catch (_) {}
    }
  }

  Future<void> _json(
    HttpResponse response,
    Map<String, dynamic> body, {
    int statusCode = 200,
  }) async {
    response.statusCode = statusCode;
    response.headers.contentType = ContentType.json;
    response.write(jsonEncode(body));
    await response.close();
  }
}
