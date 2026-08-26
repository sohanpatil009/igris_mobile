//! flutter_rust_bridge facade over the `igris_filetransfer` crate.
//!
//! Only mirrorable view types and plain functions cross the FFI boundary;
//! all state (server, tracker, registries) lives on the Rust side.

use flutter_rust_bridge::frb;
use igris_filetransfer as ft;
use std::path::PathBuf;
use std::sync::Mutex;

// ---- view types (mirrored to Dart) ----

#[derive(Clone, Debug)]
pub struct DeviceIdentityView {
    pub device_id: String,
    pub alias: String,
    pub device_model: String,
}

impl From<DeviceIdentityView> for ft::DeviceIdentity {
    fn from(v: DeviceIdentityView) -> Self {
        Self {
            device_id: v.device_id,
            alias: v.alias,
            device_model: v.device_model,
        }
    }
}

#[derive(Clone, Debug)]
pub struct ServerConfigView {
    pub identity: DeviceIdentityView,
    pub download_dir: String,
    pub cert_dir: String,
}

#[derive(Clone, Debug)]
pub struct FileToSendView {
    pub path: String,
    pub name: String,
}

#[derive(Clone, Debug)]
pub struct PendingTransferView {
    pub session_id: String,
    pub sender_name: String,
    pub sender_device: String,
    pub file_count: u32,
    pub total_size: u64,
    pub files: Vec<String>,
    pub awaiting_approval: bool,
}

#[derive(Clone, Debug)]
pub struct FileProgressView {
    pub file_id: String,
    pub file_name: String,
    pub bytes_sent: u64,
    pub total_bytes: u64,
    pub status: String,
}

#[derive(Clone, Debug)]
pub struct TransferProgressView {
    pub session_id: String,
    pub files: Vec<FileProgressView>,
    pub total_bytes: u64,
    pub transferred_bytes: u64,
    pub percent: f64,
    pub is_cancelled: bool,
}

// ---- init ----

#[frb(init)]
pub fn init_app() {
    flutter_rust_bridge::setup_default_user_utils();
}

// ---- server lifecycle ----

static RUNNING_SERVER: Mutex<Option<ft::server::RunningServer>> = Mutex::new(None);

/// Starts the LocalSend v2 server (HTTP + TLS proxy). Replaces any
/// previously running instance. Fails if no free port in 53317-53326.
pub async fn start_server(config_view: ServerConfigView) -> Result<(), String> {
    {
        let mut guard = RUNNING_SERVER.lock().unwrap();
        if let Some(server) = guard.take() {
            drop(server);
        }
    }

    let config = ft::ServerConfig {
        identity: config_view.identity.into(),
        download_dir: PathBuf::from(config_view.download_dir),
        cert_dir: PathBuf::from(config_view.cert_dir),
    };

    let server =
        ft::server::start_server(config).await.map_err(|e| e.to_string())?;

    *RUNNING_SERVER.lock().unwrap() = Some(server);
    Ok(())
}

/// Stops the running server (if any). Stopping is immediate — sockets are
/// closed and background tasks aborted.
pub fn stop_server() {
    let mut guard = RUNNING_SERVER.lock().unwrap();
    if let Some(server) = guard.take() {
        drop(server);
    }
}

pub fn is_server_running() -> bool {
    RUNNING_SERVER.lock().unwrap().is_some()
}

// ---- approve / deny flow ----

pub async fn get_pending_transfers() -> Vec<PendingTransferView> {
    ft::get_pending_transfers()
        .await
        .into_iter()
        .map(|t| PendingTransferView {
            session_id: t.session_id,
            sender_name: t.sender_name,
            sender_device: t.sender_device,
            file_count: t.file_count as u32,
            total_size: t.total_size,
            files: t.files,
            awaiting_approval: t.awaiting_approval,
        })
        .collect()
}

pub async fn approve_transfer(session_id: String) {
    ft::approve_transfer(&session_id).await;
}

pub async fn deny_transfer(session_id: String) {
    ft::deny_transfer(&session_id).await;
}

// ---- send side ----

/// Sends files to a peer via the LocalSend v2 three-way handshake.
/// Returns the local session id used to track progress. Fails when the
/// peer rejects or the approval times out.
pub async fn send_files(
    identity_view: DeviceIdentityView,
    target_ip: String,
    target_port: u16,
    files: Vec<FileToSendView>,
) -> Result<String, String> {
    let tracker = ft::get_progress_tracker();
    let client =
        ft::TransferClient::new(identity_view.into(), tracker).map_err(|e| e.to_string())?;

    let target = ft::Device {
        id: String::new(),
        alias: String::new(),
        device_model: String::new(),
        device_type: ft::DeviceType::Mobile,
        ip: target_ip,
        port: target_port,
        protocol: "2.0".to_string(),
        download: false,
    };

    let files: Vec<(PathBuf, String)> = files
        .into_iter()
        .map(|f| (PathBuf::from(f.path), f.name))
        .collect();

    client
        .send_files(&target, &files, None, None)
        .await
        .map_err(|e| e.to_string())
}

// ---- progress / cancel ----

pub async fn get_transfer_progress(session_id: String) -> Option<TransferProgressView> {
    let tracker = ft::get_progress_tracker();
    let guard = tracker.read().await;
    guard.get(&session_id).map(|p| TransferProgressView {
        session_id: p.session_id.clone(),
        files: p
            .files
            .iter()
            .map(|f| FileProgressView {
                file_id: f.file_id.clone(),
                file_name: f.file_name.clone(),
                bytes_sent: f.bytes_sent,
                total_bytes: f.total_bytes,
                status: match &f.status {
                    ft::ProgressStatus::Pending => "Pending".to_string(),
                    ft::ProgressStatus::Transferring => "Transferring".to_string(),
                    ft::ProgressStatus::Completed => "Completed".to_string(),
                    ft::ProgressStatus::Failed(e) => format!("Failed: {}", e),
                    ft::ProgressStatus::Cancelled => "Cancelled".to_string(),
                },
            })
            .collect(),
        total_bytes: p.total_bytes,
        transferred_bytes: p.transferred_bytes,
        percent: p.overall_progress(),
        is_cancelled: p.is_cancelled,
    })
}

pub async fn cancel_transfer(session_id: String) {
    {
        let tracker = ft::get_progress_tracker();
        let mut guard = tracker.write().await;
        if let Some(progress) = guard.get_mut(&session_id) {
            progress.cancel();
        }
    }
    ft::notify_cancellation(&session_id).await;
}