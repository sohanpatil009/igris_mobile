use serde::{Deserialize, Serialize};
use std::path::PathBuf;

pub const FASTSWAP_HTTP_PORT: u16 = 53317;
pub const FASTSWAP_TLS_PORT: u16 = 53318;

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "lowercase")]
pub enum DeviceType {
    Mobile,
    Desktop,
    Web,
    Headless,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct Device {
    pub id: String,
    pub alias: String,
    pub device_model: String,
    pub device_type: DeviceType,
    pub ip: String,
    pub port: u16,
    pub protocol: String,
    pub download: bool,
}

/// Identity of the local device (fingerprint replaces the Flutter
/// `Identity` singleton: device id, alias and OS model are injected by
/// the host app).
#[derive(Debug, Clone)]
pub struct DeviceIdentity {
    pub device_id: String,
    pub alias: String,
    pub device_model: String,
}

impl Device {
    pub fn new_mobile(identity: &DeviceIdentity, ip: String, port: u16) -> Self {
        Self {
            id: identity.device_id.clone(),
            alias: identity.alias.clone(),
            device_model: identity.device_model.clone(),
            device_type: DeviceType::Mobile,
            ip,
            port,
            protocol: "2.0".to_string(),
            download: false,
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct RegisterRequest {
    pub alias: String,
    pub version: String,
    #[serde(rename = "deviceModel")]
    pub device_model: String,
    #[serde(rename = "deviceType")]
    pub device_type: DeviceType,
    pub fingerprint: String,
    pub port: u16,
    pub protocol: String,
    pub download: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct RegisterResponse {
    pub alias: String,
    pub version: String,
    #[serde(rename = "deviceModel")]
    pub device_model: String,
    #[serde(rename = "deviceType")]
    pub device_type: DeviceType,
    pub fingerprint: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct FileInfo {
    pub id: String,
    pub file_name: String,
    #[serde(default)]
    pub relative_path: String,
    pub size: u64,
    pub file_type: String,
    pub preview: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct DeviceInfo {
    pub alias: String,
    pub version: String,
    #[serde(rename = "deviceModel")]
    pub device_model: String,
    #[serde(rename = "deviceType")]
    pub device_type: String,
    pub fingerprint: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct PrepareUploadRequest {
    pub info: DeviceInfo,
    pub files: Vec<FileInfo>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct FileResponse {
    pub id: String,
    pub token: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct PrepareUploadResponse {
    #[serde(rename = "sessionId")]
    pub session_id: String,
    pub files: Vec<FileResponse>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ConfirmUploadRequest {
    #[serde(rename = "sessionId")]
    pub session_id: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ConfirmUploadResponse {
    pub status: String,
}

#[derive(Debug, Clone)]
pub struct TransferState {
    pub session_id: String,
    pub files: Vec<FileTransfer>,
    pub total_size: u64,
    pub transferred: u64,
    pub status: TransferStatus,
    pub confirmed: bool,
    pub created_at: std::time::Instant,
}

#[derive(Debug, Clone)]
pub struct FileTransfer {
    pub id: String,
    pub name: String,
    pub path: PathBuf,
    pub size: u64,
    pub transferred: u64,
    pub token: Option<String>,
}

#[derive(Debug, Clone, PartialEq)]
pub enum TransferStatus {
    Preparing,
    Transferring,
    Completed,
    Failed(String),
    Cancelled,
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn prepare_upload_request_round_trip() {
        let request = PrepareUploadRequest {
            info: DeviceInfo {
                alias: "igris-phone".into(),
                version: "2.0".into(),
                device_model: "android".into(),
                device_type: "mobile".into(),
                fingerprint: "fp-1".into(),
            },
            files: vec![FileInfo {
                id: "f1".into(),
                file_name: "a.txt".into(),
                relative_path: "".into(),
                size: 42,
                file_type: "text/plain".into(),
                preview: None,
            }],
        };

        let json = serde_json::to_value(&request).unwrap();
        assert_eq!(json["info"]["deviceModel"], "android");
        assert_eq!(json["info"]["deviceType"], "mobile");
        assert_eq!(json["files"][0]["file_name"], "a.txt");
        assert_eq!(json["files"][0]["size"], 42);
    }

    #[test]
    fn prepare_upload_response_round_trip() {
        let body = r#"{"sessionId":"s-1","files":[{"id":"f1","token":"t-1"}]}"#;
        let response: PrepareUploadResponse = serde_json::from_str(body).unwrap();
        assert_eq!(response.session_id, "s-1");
        assert_eq!(response.files[0].id, "f1");
        assert_eq!(response.files[0].token, "t-1");
    }

    #[test]
    fn info_response_parses_as_device() {
        let body = r#"{"id":"d-1","alias":"pc","device_model":"desktop","device_type":"desktop","ip":"","port":53318,"protocol":"2.0","download":false}"#;
        let device: Device = serde_json::from_str(body).unwrap();
        assert_eq!(device.alias, "pc");
        assert_eq!(device.device_type, DeviceType::Desktop);
        assert_eq!(device.port, 53318);
    }

    #[test]
    fn device_serializes_snake_case() {
        let device = Device {
            id: "d-1".into(),
            alias: "pc".into(),
            device_model: "desktop".into(),
            device_type: DeviceType::Desktop,
            ip: "192.168.1.5".into(),
            port: 53318,
            protocol: "2.0".into(),
            download: false,
        };
        let json = serde_json::to_value(&device).unwrap();
        assert_eq!(json["device_type"], "desktop");
        assert_eq!(json["device_model"], "desktop");
        assert_eq!(json["download"], false);
    }
}