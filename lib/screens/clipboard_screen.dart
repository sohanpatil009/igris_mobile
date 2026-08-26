import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../state/app_state.dart';

class ClipboardScreen extends StatelessWidget {
  const ClipboardScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: AppState.instance,
      builder: (context, _) {
        final state = AppState.instance;
        return Scaffold(
          appBar: AppBar(
            title: const Text('Clipboard Sync'),
            actions: [
              IconButton(
                icon: const Icon(Icons.content_copy),
                tooltip: 'Current clipboard',
                onPressed: () async {
                  final data = await Clipboard.getData('text/plain');
                  if (data?.text != null && context.mounted) {
                    showModalBottomSheet(
                      context: context,
                      builder: (_) => Padding(
                        padding: const EdgeInsets.all(16),
                        child: SelectableText(
                          data!.text!,
                          style: const TextStyle(fontSize: 14),
                        ),
                      ),
                    );
                  }
                },
              ),
            ],
          ),
          body: state.clipboardHistory.isEmpty
              ? const Center(
                  child: Text(
                    'Copy something on your phone or PC —\nit syncs across devices.',
                    textAlign: TextAlign.center,
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.all(16),
                  itemCount: state.clipboardHistory.length,
                  itemBuilder: (context, i) {
                    final entry = state.clipboardHistory[i];
                    return Card(
                      margin: const EdgeInsets.only(bottom: 10),
                      child: ListTile(
                        leading: Icon(
                          entry.fromPeer
                              ? Icons.laptop_mac
                              : Icons.phone_android,
                          color: entry.fromPeer
                              ? Colors.cyan
                              : Colors.greenAccent,
                        ),
                        title: Text(
                          entry.content,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 13),
                        ),
                        subtitle: Text(
                          '${entry.sourceDeviceName} · ${_timeAgo(entry.timestamp)}',
                          style: const TextStyle(fontSize: 11),
                        ),
                        onTap: () => Clipboard.setData(
                          ClipboardData(text: entry.content),
                        ),
                      ),
                    );
                  },
                ),
        );
      },
    );
  }

  String _timeAgo(DateTime t) {
    final diff = DateTime.now().difference(t);
    if (diff.inSeconds < 60) return 'just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    return '${diff.inDays}d ago';
  }
}
