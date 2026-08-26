class EcoInfo {
  final String status;
  final bool ecosystem;
  final bool clipboardSync;
  final String deviceId;
  final String deviceName;
  final String? deviceModel;
  final int? fastswapPort;

  EcoInfo({
    required this.status,
    required this.ecosystem,
    required this.clipboardSync,
    required this.deviceId,
    required this.deviceName,
    this.deviceModel,
    this.fastswapPort,
  });

  factory EcoInfo.fromJson(Map<String, dynamic> json) => EcoInfo(
    status: json['status'] as String? ?? '',
    ecosystem: json['ecosystem'] as bool? ?? false,
    clipboardSync: json['clipboard_sync'] as bool? ?? false,
    deviceId: json['device_id'] as String? ?? '',
    deviceName: json['device_name'] as String? ?? '',
    deviceModel: json['device_model'] as String?,
    fastswapPort: (json['fastswap_port'] as num?)?.toInt(),
  );
}

class PairRequestPayload {
  final String senderId;
  final String senderName;
  final int senderPort;

  PairRequestPayload({
    required this.senderId,
    required this.senderName,
    required this.senderPort,
  });

  Map<String, dynamic> toJson() => {
    'sender_id': senderId,
    'sender_name': senderName,
    'sender_port': senderPort,
  };
}

class PairResponse {
  final String status;
  final bool trusted;
  final String receiverId;
  final String receiverName;

  PairResponse({
    required this.status,
    required this.trusted,
    required this.receiverId,
    required this.receiverName,
  });

  factory PairResponse.fromJson(Map<String, dynamic> json) => PairResponse(
    status: json['status'] as String? ?? '',
    trusted: json['trusted'] as bool? ?? false,
    receiverId: json['receiver_id'] as String? ?? '',
    receiverName: json['receiver_name'] as String? ?? '',
  );
}

class ClipboardSyncPayload {
  final String contentHash;
  final String content;
  final String contentType;
  final String sourceDevice;
  final int timestamp;

  ClipboardSyncPayload({
    required this.contentHash,
    required this.content,
    required this.contentType,
    required this.sourceDevice,
    required this.timestamp,
  });

  Map<String, dynamic> toJson() => {
    'content_hash': contentHash,
    'content': content,
    'content_type': contentType,
    'source_device': sourceDevice,
    'timestamp': timestamp,
  };

  factory ClipboardSyncPayload.fromJson(Map<String, dynamic> json) =>
      ClipboardSyncPayload(
        contentHash: json['content_hash'] as String? ?? '',
        content: json['content'] as String? ?? '',
        contentType: json['content_type'] as String? ?? 'text/plain',
        sourceDevice: json['source_device'] as String? ?? '',
        timestamp: (json['timestamp'] as num?)?.toInt() ?? 0,
      );
}

class NotificationSyncPayload {
  final String notificationId;
  final String appName;
  final String title;
  final String body;
  final String sourceDeviceId;
  final String sourceDeviceName;
  final int timestamp;

  NotificationSyncPayload({
    required this.notificationId,
    required this.appName,
    required this.title,
    required this.body,
    required this.sourceDeviceId,
    required this.sourceDeviceName,
    required this.timestamp,
  });

  Map<String, dynamic> toJson() => {
    'notification_id': notificationId,
    'app_name': appName,
    'title': title,
    'body': body,
    'source_device_id': sourceDeviceId,
    'source_device_name': sourceDeviceName,
    'timestamp': timestamp,
  };

  factory NotificationSyncPayload.fromJson(Map<String, dynamic> json) =>
      NotificationSyncPayload(
        notificationId: json['notification_id'] as String? ?? '',
        appName: json['app_name'] as String? ?? '',
        title: json['title'] as String? ?? '',
        body: json['body'] as String? ?? '',
        sourceDeviceId: json['source_device_id'] as String? ?? '',
        sourceDeviceName: json['source_device_name'] as String? ?? '',
        timestamp: (json['timestamp'] as num?)?.toInt() ?? 0,
      );
}

class NotificationReplyPayload {
  final String notificationId;
  final String replyText;
  final String sourceDeviceId;

  NotificationReplyPayload({
    required this.notificationId,
    required this.replyText,
    required this.sourceDeviceId,
  });

  Map<String, dynamic> toJson() => {
    'notification_id': notificationId,
    'reply_text': replyText,
    'source_device_id': sourceDeviceId,
  };
}

enum LocalSendDeviceType { mobile, desktop, web, headless }

class LocalSendDevice {
  final String id;
  final String alias;
  final String deviceModel;
  final LocalSendDeviceType deviceType;
  final String ip;
  final int port;
  final String protocol;
  final bool download;

  LocalSendDevice({
    required this.id,
    required this.alias,
    required this.deviceModel,
    required this.deviceType,
    required this.ip,
    required this.port,
    required this.protocol,
    required this.download,
  });

  factory LocalSendDevice.fromJson(Map<String, dynamic> json, {String? ip}) =>
      LocalSendDevice(
        id: json['id'] as String? ?? '',
        alias: json['alias'] as String? ?? '',
        deviceModel: json['device_model'] as String? ?? '',
        deviceType: LocalSendDeviceType.values.firstWhere(
          (e) => e.name == (json['device_type'] as String? ?? 'desktop'),
          orElse: () => LocalSendDeviceType.desktop,
        ),
        ip: ip ?? json['ip'] as String? ?? '',
        port: (json['port'] as num?)?.toInt() ?? 53317,
        protocol: json['protocol'] as String? ?? '2.0',
        download: json['download'] as bool? ?? false,
      );

  Map<String, dynamic> toJson() => {
    'id': id,
    'alias': alias,
    'device_model': deviceModel,
    'device_type': deviceType.name,
    'ip': ip,
    'port': port,
    'protocol': protocol,
    'download': download,
  };
}

class LocalSendFileInfo {
  final String id;
  final String fileName;
  final String relativePath;
  final int size;
  final String fileType;
  final String? preview;

  LocalSendFileInfo({
    required this.id,
    required this.fileName,
    this.relativePath = '',
    required this.size,
    required this.fileType,
    this.preview,
  });

  Map<String, dynamic> toJson() => {
    'id': id,
    'file_name': fileName,
    'relative_path': relativePath,
    'size': size,
    'file_type': fileType,
    'preview': preview,
  };

  factory LocalSendFileInfo.fromJson(Map<String, dynamic> json) =>
      LocalSendFileInfo(
        id: json['id'] as String? ?? '',
        fileName: json['file_name'] as String? ?? '',
        relativePath: json['relative_path'] as String? ?? '',
        size: (json['size'] as num?)?.toInt() ?? 0,
        fileType: json['file_type'] as String? ?? 'application/octet-stream',
        preview: json['preview'] as String?,
      );
}

class LocalSendDeviceInfo {
  final String alias;
  final String version;
  final String deviceModel;
  final String deviceType;
  final String fingerprint;

  LocalSendDeviceInfo({
    required this.alias,
    required this.version,
    required this.deviceModel,
    required this.deviceType,
    required this.fingerprint,
  });

  Map<String, dynamic> toJson() => {
    'alias': alias,
    'version': version,
    'deviceModel': deviceModel,
    'deviceType': deviceType,
    'fingerprint': fingerprint,
  };
}

class LocalSendPrepareUploadRequest {
  final LocalSendDeviceInfo info;
  final List<LocalSendFileInfo> files;

  LocalSendPrepareUploadRequest({required this.info, required this.files});

  Map<String, dynamic> toJson() => {
    'info': info.toJson(),
    'files': files.map((f) => f.toJson()).toList(),
  };
}

class LocalSendFileResponse {
  final String id;
  final String token;

  LocalSendFileResponse({required this.id, required this.token});

  factory LocalSendFileResponse.fromJson(Map<String, dynamic> json) =>
      LocalSendFileResponse(
        id: json['id'] as String? ?? '',
        token: json['token'] as String? ?? '',
      );
}

class LocalSendPrepareUploadResponse {
  final String sessionId;
  final List<LocalSendFileResponse> files;

  LocalSendPrepareUploadResponse({
    required this.sessionId,
    required this.files,
  });

  factory LocalSendPrepareUploadResponse.fromJson(Map<String, dynamic> json) =>
      LocalSendPrepareUploadResponse(
        sessionId: json['sessionId'] as String? ?? '',
        files: (json['files'] as List<dynamic>? ?? [])
            .map(
              (e) => LocalSendFileResponse.fromJson(e as Map<String, dynamic>),
            )
            .toList(),
      );
}
