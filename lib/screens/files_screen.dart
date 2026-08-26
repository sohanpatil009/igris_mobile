import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../state/app_state.dart';
import '../state/ecosystem_service.dart';
import '../src/rust/api/transfer.dart';

class FilesScreen extends StatefulWidget {
  const FilesScreen({super.key});

  @override
  State<FilesScreen> createState() => _FilesScreenState();
}

class _FilesScreenState extends State<FilesScreen> {
  String? _status;
  bool _sending = false;
  double _progress = 0;
  StreamSubscription<List<PendingTransferView>>? _pendingSubscription;
  List<PendingTransferView> _pendingTransfers = [];

  @override
  void initState() {
    super.initState();
    final service = EcosystemService.instance;
    _pendingSubscription = service.pendingTransfersStream.listen((transfers) {
      if (mounted) {
        setState(() {
          _pendingTransfers = transfers;
        });
      }
    });
  }

  @override
  void dispose() {
    _pendingSubscription?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: AppState.instance,
      builder: (context, _) {
        final state = AppState.instance;
        final service = EcosystemService.instance;
        return Scaffold(
          appBar: AppBar(title: const Text('FastSwap Files')),
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text(
                'RECEIVE',
                style: TextStyle(
                  fontSize: 12,
                  letterSpacing: 1.5,
                  fontWeight: FontWeight.bold,
                  color: Colors.grey.shade500,
                ),
              ),
              const SizedBox(height: 8),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Listening on port ${service.isRustServerRunning ? '53318' : '—'}',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Send files from your PC via FastSwap — they will appear here for approval.',
                        style: TextStyle(
                          fontSize: 12,
                          color: Colors.grey.shade500,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          FilledButton.tonalIcon(
                            onPressed: _sending
                                ? null
                                : () => _sendFiles(state),
                            icon: const Icon(Icons.send),
                            label: const Text('Send Files'),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: _sending
                                ? LinearProgressIndicator(value: _progress)
                                : const SizedBox.shrink(),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              if (_status != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    _status!,
                    style: TextStyle(fontSize: 12, color: Colors.cyan.shade200),
                  ),
                ),
              const SizedBox(height: 16),
              Text(
                'INCOMING',
                style: TextStyle(
                  fontSize: 12,
                  letterSpacing: 1.5,
                  fontWeight: FontWeight.bold,
                  color: Colors.grey.shade500,
                ),
              ),
              const SizedBox(height: 8),
              if (_pendingTransfers.isEmpty)
                Text(
                  'No incoming transfers',
                  style: TextStyle(fontSize: 14, color: Colors.grey.shade500),
                )
              else
                for (final t in _pendingTransfers)
                  Card(
                    margin: const EdgeInsets.only(bottom: 10),
                    child: ListTile(
                      leading: const CircleAvatar(
                        child: Icon(Icons.file_download, size: 20),
                      ),
                      title: Text(
                        '${t.senderName} — ${t.fileCount} file(s)',
                        style: const TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 14,
                        ),
                      ),
                      subtitle: Text(
                        '${t.files.join(', ')}\n${_formatSize(t.totalSize.toInt())}',
                        style: const TextStyle(fontSize: 12),
                      ),
                      isThreeLine: true,
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          TextButton(
                            onPressed: () => _denyTransfer(t.sessionId),
                            child: const Text('DECLINE'),
                          ),
                          const SizedBox(width: 8),
                          FilledButton(
                            onPressed: () => _approveTransfer(t.sessionId),
                            child: const Text('ACCEPT'),
                          ),
                        ],
                      ),
                    ),
                  ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _approveTransfer(String sessionId) async {
    try {
      await EcosystemService.instance.approveTransfer(sessionId);
      if (mounted) {
        setState(() => _status = 'Transfer approved');
      }
    } catch (e) {
      if (mounted) {
        setState(() => _status = 'Approve failed: $e');
      }
    }
  }

  Future<void> _denyTransfer(String sessionId) async {
    try {
      await EcosystemService.instance.denyTransfer(sessionId);
      if (mounted) {
        setState(() => _status = 'Transfer declined');
      }
    } catch (e) {
      if (mounted) {
        setState(() => _status = 'Deny failed: $e');
      }
    }
  }

  Future<void> _sendFiles(AppState state) async {
    final result = await FilePicker.pickFiles(allowMultiple: true);
    if (result == null || result.files.isEmpty) return;

    final devices = state.trustedDevices;
    if (devices.isEmpty) {
      if (mounted) {
        setState(() => _status = 'Link a device first (Devices tab)');
      }
      return;
    }
    final target = devices.first;
    final files = [
      for (final f in result.files)
        if (f.path != null) (path: f.path!, name: f.name),
    ];
    if (files.isEmpty) return;

    setState(() {
      _sending = true;
      _progress = 0;
      _status = 'Sending to ${target.name}...';
    });

    try {
      await EcosystemService.instance.sendFiles(
        target.host,
        files,
        port: target.fastswapPort,
        onFileProgress: (id, sent, total) {
          if (mounted && total > 0) {
            setState(() => _progress = sent / total);
          }
        },
        onFileStarted: (i, total) {
          if (mounted) {
            setState(() => _status = 'Sending file ${i + 1}/$total...');
          }
        },
      );
      if (mounted) {
        setState(
          () => _status = 'Sent ${files.length} file(s) to ${target.name}',
        );
      }
    } catch (e) {
      if (mounted) setState(() => _status = 'Send failed: $e');
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  String _formatSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }
}