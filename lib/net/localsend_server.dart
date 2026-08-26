import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../state/identity.dart';
import 'eco_client.dart';
import 'models.dart';

class IncomingTransfer {
  final String sessionId;
  final String senderName;
  final String senderModel;
  final int fileCount;
  final int totalSize;
  final List<String> fileNames;
  final Map<String, String> fileTokens;
  final Map<String, String> fileNamesById;
  bool approved = false;
  bool done = false;

  IncomingTransfer({
    required this.sessionId,
    required this.senderName,
    required this.senderModel,
    required this.fileCount,
    required this.totalSize,
    required this.fileNames,
    required this.fileTokens,
    required this.fileNamesById,
  });
}

class LocalSendServer {
  final Identity _identity = Identity.instance;
  final List<IncomingTransfer> transfers = [];

  HttpServer? _httpServer;
  HttpServer? _tlsServer;
  SecurityContext? _securityContext;
  bool _running = false;
  int _boundPort = fastswapTlsPort;

  bool get isRunning => _running;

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
    debugPrint('[IGRIS-LOCALSEND] Starting LocalSendServer...');
    try {
      await _ensureSecurityContext();
      debugPrint('[IGRIS-LOCALSEND] Security context OK');
    } catch (e) {
      debugPrint('[IGRIS-LOCALSEND] Security context FAILED: $e');
      _running = false;
      return;
    }

    final handler = _handleRequest;
    var port = fastswapTlsPort;

    for (var attempt = 0; attempt < 10; attempt++) {
      try {
        _tlsServer = await HttpServer.bindSecure(
          InternetAddress.anyIPv4,
          port,
          _securityContext!,
        );
        _boundPort = port;
        _tlsServer!.listen(handler);
        debugPrint('[IGRIS-LOCALSEND] TLS server bound on port $port');
        break;
      } catch (e) {
        debugPrint('[IGRIS-LOCALSEND] TLS bind failed on port $port: $e');
        port++;
      }
    }

    // Plain HTTP on 53317 as well for LocalSend-compatible clients
    try {
      _httpServer = await HttpServer.bind(
        InternetAddress.anyIPv4,
        fastswapHttpPort,
      );
      _httpServer!.listen(handler);
      debugPrint(
        '[IGRIS-LOCALSEND] HTTP server bound on port $fastswapHttpPort',
      );
    } catch (e) {
      debugPrint(
        '[IGRIS-LOCALSEND] HTTP bind failed on port $fastswapHttpPort: $e',
      );
    }
    debugPrint(
      '[IGRIS-LOCALSEND] LocalSendServer started (running=$_running, tlsPort=$_boundPort)',
    );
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

      if (method == 'GET' && path == '/api/localsend/v2/info') {
        await _json(request.response, {
          'id': _identity.deviceId,
          'alias': _identity.deviceName,
          'device_model': Platform.operatingSystem,
          'device_type': 'mobile',
          'ip': '',
          'port': _boundPort,
          'protocol': '2.0',
          'download': false,
        });
        return;
      }

      if (method == 'POST' && path == '/api/localsend/v2/register') {
        await _json(request.response, {
          'alias': _identity.deviceName,
          'version': '2.0',
          'deviceModel': Platform.operatingSystem,
          'deviceType': 'mobile',
          'fingerprint': _identity.deviceId,
        });
        return;
      }

      if (method == 'POST' && path == '/api/localsend/v2/prepare-upload') {
        final body =
            jsonDecode(await utf8.decoder.bind(request).join())
                as Map<String, dynamic>;
        final info = body['info'] as Map<String, dynamic>;
        final files = (body['files'] as List<dynamic>? ?? [])
            .map((e) => LocalSendFileInfo.fromJson(e as Map<String, dynamic>))
            .toList();

        final sessionId = const Uuid().v4();
        final fileTokens = <String, String>{};
        final fileNamesById = <String, String>{};
        for (final f in files) {
          fileTokens[f.id] = const Uuid().v4();
          fileNamesById[f.id] = f.fileName;
        }

        transfers.add(
          IncomingTransfer(
            sessionId: sessionId,
            senderName: info['alias'] as String? ?? 'unknown',
            senderModel: info['deviceModel'] as String? ?? '',
            fileCount: files.length,
            totalSize: files.fold(0, (sum, f) => sum + f.size),
            fileNames: files.map((f) => f.fileName).toList(),
            fileTokens: fileTokens,
            fileNamesById: fileNamesById,
          ),
        );

        await _json(request.response, {
          'sessionId': sessionId,
          'files': [
            for (final f in files) {'id': f.id, 'token': fileTokens[f.id]},
          ],
        });
        return;
      }

      if (method == 'POST' && path == '/api/localsend/v2/confirm-upload') {
        final body =
            jsonDecode(await utf8.decoder.bind(request).join())
                as Map<String, dynamic>;
        final sessionId = body['sessionId'] as String? ?? '';
        final transfer = transfers
            .where((t) => t.sessionId == sessionId)
            .toList();
        if (transfer.isEmpty) {
          request.response.statusCode = 404;
          await request.response.close();
          return;
        }
        final t = transfer.first;
        final deadline = DateTime.now().add(const Duration(seconds: 60));
        while (!t.approved && DateTime.now().isBefore(deadline)) {
          await Future.delayed(const Duration(milliseconds: 500));
        }
        if (!t.approved) {
          request.response.statusCode = 408;
          await request.response.close();
          return;
        }
        await _json(request.response, {'status': 'ready'});
        return;
      }

      if (method == 'POST' && path == '/api/localsend/v2/upload') {
        final params = request.uri.queryParameters;
        final sessionId = params['sessionId'] ?? '';
        final fileId = params['fileId'] ?? '';
        final token = params['token'] ?? '';

        final matches = transfers
            .where((t) => t.sessionId == sessionId)
            .toList();
        if (matches.isEmpty) {
          request.response.statusCode = 404;
          await request.response.close();
          return;
        }
        final t = matches.first;
        if (!t.approved) {
          request.response.statusCode = 412;
          await request.response.close();
          return;
        }
        if (t.fileTokens[fileId] != token) {
          request.response.statusCode = 401;
          await request.response.close();
          return;
        }

        final dir = await getApplicationDocumentsDirectory();
        final saveDir = Directory('${dir.path}/IGRIS');
        if (!await saveDir.exists()) await saveDir.create(recursive: true);
        final fileName = t.fileNamesById[fileId] ?? 'file_$fileId';
        final savePath = '${saveDir.path}/$fileName';
        final file = File(savePath);
        final sink = file.openWrite();
        await for (final chunk in request) {
          sink.add(chunk);
        }
        await sink.close();
        t.done = true;
        request.response.statusCode = 200;
        await request.response.close();
        return;
      }

      request.response.statusCode = 404;
      await request.response.close();
    } catch (_) {
      try {
        request.response.statusCode = 500;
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
