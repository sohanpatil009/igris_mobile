import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../state/identity.dart';
import 'eco_client.dart';
import 'models.dart';

class LocalSendClient {
  final Identity _identity = Identity.instance;

  Future<LocalSendDevice?> fetchInfo(
    String host, {
    int port = fastswapTlsPort,
  }) async {
    try {
      final client = insecureHttpClient();
      try {
        final response = await client
            .get(Uri.parse('https://$host:$port/api/localsend/v2/info'))
            .timeout(const Duration(seconds: 2));
        if (response.statusCode == 200) {
          return LocalSendDevice.fromJson(
            jsonDecode(response.body) as Map<String, dynamic>,
            ip: host,
          );
        }
      } finally {
        client.close();
      }
    } catch (_) {}
    return null;
  }

  Future<LocalSendPrepareUploadResponse> prepareUpload(
    String host,
    List<LocalSendFileInfo> files, {
    int port = fastswapTlsPort,
  }) async {
    final request = LocalSendPrepareUploadRequest(
      info: LocalSendDeviceInfo(
        alias: _identity.deviceName,
        version: '2.0',
        deviceModel: Platform.operatingSystem,
        deviceType: 'mobile',
        fingerprint: _identity.deviceId,
      ),
      files: files,
    );
    final client = insecureHttpClient();
    try {
      final response = await client
          .post(
            Uri.parse('https://$host:$port/api/localsend/v2/prepare-upload'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode(request.toJson()),
          )
          .timeout(peerRequestTimeout);
      if (response.statusCode != 200) {
        throw HttpException(
          'prepare-upload failed: HTTP ${response.statusCode}',
        );
      }
      return LocalSendPrepareUploadResponse.fromJson(
        jsonDecode(response.body) as Map<String, dynamic>,
      );
    } finally {
      client.close();
    }
  }

  Future<void> confirmUpload(
    String host,
    String sessionId, {
    int port = fastswapTlsPort,
    Duration approvalTimeout = const Duration(seconds: 65),
  }) async {
    final client = insecureHttpClient();
    try {
      final response = await client
          .post(
            Uri.parse('https://$host:$port/api/localsend/v2/confirm-upload'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'sessionId': sessionId}),
          )
          .timeout(approvalTimeout);
      if (response.statusCode != 200) {
        switch (response.statusCode) {
          case 403:
            throw HttpException('Transfer denied by receiver');
          case 408:
            throw HttpException('Approval timed out');
          default:
            throw HttpException(
              'confirm-upload failed: HTTP ${response.statusCode}',
            );
        }
      }
    } finally {
      client.close();
    }
  }

  Future<void> uploadFile(
    String host,
    String sessionId,
    LocalSendFileResponse file,
    File sourceFile, {
    int port = fastswapTlsPort,
    void Function(int sent, int total)? onProgress,
  }) async {
    final size = await sourceFile.length();
    final uri = Uri.parse(
      'https://$host:$port/api/localsend/v2/upload'
      '?sessionId=$sessionId&fileId=${file.id}&token=${file.token}',
    );
    final client = insecureHttpClient();
    try {
      final raw = http.StreamedRequest('POST', uri)
        ..contentLength = size
        ..headers['Content-Type'] = 'application/octet-stream';
      int sent = 0;
      final raf = sourceFile.openRead();
      await for (final chunk in raf) {
        raw.sink.add(chunk);
        sent += chunk.length;
        onProgress?.call(sent, size);
      }
      await raw.sink.close();
      final response = await client.send(raw).timeout(const Duration(hours: 2));
      if (response.statusCode != 200) {
        throw HttpException('upload failed: HTTP ${response.statusCode}');
      }
      await response.stream.drain();
    } finally {
      client.close();
    }
  }

  Future<void> sendFiles(
    String host,
    List<({String path, String name})> files, {
    int? port,
    void Function(String fileId, int sent, int total)? onFileProgress,
    void Function(int fileIndex, int totalFiles)? onFileStarted,
  }) async {
    final defaultPort = port ?? fastswapTlsPort;
    // First, fetch the actual device info to get the correct port
    final deviceInfo = await fetchInfo(host, port: defaultPort);
    final actualPort = deviceInfo?.port ?? defaultPort;

    final prepared = await prepareUpload(host, [
      for (final f in files)
        LocalSendFileInfo(
          id: _fileIdOf(f.path),
          fileName: f.name,
          size: await File(f.path).length(),
          fileType: _mimeOf(f.name),
        ),
    ], port: actualPort);

    await confirmUpload(host, prepared.sessionId, port: actualPort);

    final tokenMap = {for (final fr in prepared.files) fr.id: fr};
    final total = files.length;
    for (var i = 0; i < total; i++) {
      final f = files[i];
      final fileId = _fileIdOf(f.path);
      onFileStarted?.call(i, total);
      final token = tokenMap[fileId];
      if (token == null) {
        throw HttpException('No token for file ${f.name}');
      }
      await uploadFile(
        host,
        prepared.sessionId,
        token,
        File(f.path),
        port: actualPort,
        onProgress: (sent, size) => onFileProgress?.call(fileId, sent, size),
      );
    }
  }

  /// Opaque per-file ID. Derived from the file's unique path (not its name)
  /// so that two same-named files in one batch never collide to one ID /
  /// token on the receiver.
  String _fileIdOf(String path) =>
      '${path.hashCode.toRadixString(16)}-${path.length}';

  String _mimeOf(String name) {
    final ext = p.extension(name).toLowerCase();
    switch (ext) {
      case '.png':
        return 'image/png';
      case '.jpg':
      case '.jpeg':
        return 'image/jpeg';
      case '.gif':
        return 'image/gif';
      case '.pdf':
        return 'application/pdf';
      case '.mp4':
        return 'video/mp4';
      case '.mp3':
        return 'audio/mpeg';
      case '.zip':
        return 'application/zip';
      default:
        return 'application/octet-stream';
    }
  }
}
