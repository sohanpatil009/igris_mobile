import 'dart:async';

import '../src/rust/frb_generated.dart';
import '../src/rust/api/transfer.dart';
import '../state/identity.dart';

class RustFileTransfer {
  RustFileTransfer._();

  static final RustFileTransfer _instance = RustFileTransfer._();
  static RustFileTransfer get instance => _instance;

  bool _isInitialized = false;
  bool _isServerRunning = false;
  String? _downloadDir;
  String? _certDir;
  Identity? _identity;

  StreamController<List<PendingTransferView>>? _pendingTransfersController;
  Timer? _pollTimer;

  Stream<List<PendingTransferView>> get pendingTransfersStream {
    _pendingTransfersController ??= StreamController.broadcast();
    return _pendingTransfersController!.stream;
  }

  Future<void> initialize({
    required Identity identity,
    required String downloadDir,
    required String certDir,
  }) async {
    if (_isInitialized) return;

    _identity = identity;
    _downloadDir = downloadDir;
    _certDir = certDir;

    await RustLib.init();
    _isInitialized = true;
  }

  Future<void> start() async {
    if (!_isInitialized || _identity == null || _downloadDir == null || _certDir == null) {
      throw StateError('RustFileTransfer not initialized. Call initialize() first.');
    }
    if (_isServerRunning) return;

    final config = ServerConfigView(
      identity: DeviceIdentityView(
        deviceId: _identity!.deviceId,
        alias: _identity!.deviceName,
        deviceModel: 'mobile',
      ),
      downloadDir: _downloadDir!,
      certDir: _certDir!,
    );

    await startServer(configView: config);
    _isServerRunning = true;

    _pollTimer = Timer.periodic(const Duration(milliseconds: 500), (_) {
      _pollPendingTransfers();
    });
  }

  Future<void> stop() async {
    _pollTimer?.cancel();
    _pollTimer = null;

    if (_isServerRunning) {
      await stopServer();
      _isServerRunning = false;
    }
  }

  Future<void> _pollPendingTransfers() async {
    try {
      final transfers = await getPendingTransfers();
      _pendingTransfersController?.add(transfers);
    } catch (_) {
      // Ignore polling errors
    }
  }

  Future<List<PendingTransferView>> fetchPendingTransfers() async {
    return await getPendingTransfers();
  }

  Future<void> approve(String sessionId) async {
    await approveTransfer(sessionId: sessionId);
  }

  Future<void> deny(String sessionId) async {
    await denyTransfer(sessionId: sessionId);
  }

  Future<String> send({
    required String targetIp,
    required int targetPort,
    required String targetAlias,
    required String targetDeviceModel,
    required String targetDeviceType,
    required String targetFingerprint,
    required List<FileToSend> files,
    required Function(String fileId, int sent, int total) onProgress,
    required Function(int index, int total) onFileStarted,
  }) async {
    final fileViews = files
        .map((f) => FileToSendView(path: f.path, name: f.name))
        .toList();

    final sessionId = await sendFiles(
      identityView: DeviceIdentityView(
        deviceId: _identity?.deviceId ?? '',
        alias: _identity?.deviceName ?? '',
        deviceModel: 'mobile',
      ),
      targetIp: targetIp,
      targetPort: targetPort,
      files: fileViews,
    );

    Timer.periodic(const Duration(milliseconds: 500), (timer) async {
      try {
        final progress = await getTransferProgress(sessionId: sessionId);
        if (progress != null) {
          for (final file in progress.files) {
            onProgress(file.fileId, file.bytesSent.toInt(), file.totalBytes.toInt());
          }
          if (progress.percent >= 1.0 || progress.isCancelled) {
            timer.cancel();
          }
        } else {
          timer.cancel();
        }
      } catch (_) {
        timer.cancel();
      }
    });

    return sessionId;
  }

  Future<void> cancel(String sessionId) async {
    await cancelTransfer(sessionId: sessionId);
  }

  Future<bool> isServerRunning() async {
    return await isServerRunning();
  }

  void dispose() {
    _pollTimer?.cancel();
    _pendingTransfersController?.close();
  }
}

class FileToSend {
  final String path;
  final String name;

  FileToSend({required this.path, required this.name});
}