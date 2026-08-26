use crate::models::*;
use crate::progress::*;
use anyhow::{Context, Result};
use std::path::PathBuf;
use std::sync::Arc;
use tokio::io::AsyncReadExt;
use tokio::sync::watch;
use uuid::Uuid;

const TLS_PORT_START: u16 = 53318;
const TLS_PORT_END: u16 = 53328;

/// Maps to `eco_client.dart`'s constants: an insecure (self-signed cert
/// bypassing) HTTP client for LocalSend v2 endpoints.
pub fn device_url(target: &Device, path: &str) -> String {
    let scheme = if (TLS_PORT_START..TLS_PORT_END).contains(&target.port) {
        "https"
    } else {
        "http"
    };
    format!("{}://{}:{}{}", scheme, target.ip, target.port, path)
}

pub type FileProgressCallback = Arc<dyn Fn(&str, u64, u64) + Send + Sync>;
pub type FileStartedCallback = Arc<dyn Fn(usize, usize) + Send + Sync>;

/// Dart `LocalSendClient` port — three-way handshake
/// (prepare-upload → confirm-upload → upload) with per-file progress.
pub struct TransferClient {
    client: reqwest::Client,
    identity: DeviceIdentity,
    progress_tracker: ProgressTracker,
}

impl TransferClient {
    pub fn new(identity: DeviceIdentity, progress_tracker: ProgressTracker) -> Result<Self> {
        Ok(Self {
            client: reqwest::Client::builder()
                .timeout(std::time::Duration::from_secs(300))
                .danger_accept_invalid_certs(true)
                .build()
                .context("Failed to build reqwest client")?,
            identity,
            progress_tracker,
        })
    }

    /// GET /api/localsend/v2/info — used to discover the peer's real port
    /// (mirrors `fetchInfo` in the Dart client).
    pub async fn fetch_info(&self, host: &str, port: u16) -> Option<Device> {
        let client = reqwest::Client::builder()
            .timeout(std::time::Duration::from_secs(2))
            .danger_accept_invalid_certs(true)
            .build()
            .ok()?;

        let url = format!(
            "{}://{}:{}/api/localsend/v2/info",
            if (TLS_PORT_START..TLS_PORT_END).contains(&port) {
                "https"
            } else {
                "http"
            },
            host,
            port
        );

        match client.get(&url).send().await {
            Ok(response) if response.status().is_success() => {
                match response.json::<Device>().await {
                    Ok(mut device) => {
                        device.ip = host.to_string();
                        device.port = port;
                        Some(device)
                    }
                    Err(_) => None,
                }
            }
            _ => None,
        }
    }

    pub async fn prepare_upload(
        &self,
        target: &Device,
        files: &[FileInfo],
    ) -> Result<PrepareUploadResponse> {
        let request = PrepareUploadRequest {
            info: DeviceInfo {
                alias: self.identity.alias.clone(),
                version: "2.0".to_string(),
                device_model: self.identity.device_model.clone(),
                device_type: "mobile".to_string(),
                fingerprint: self.identity.device_id.clone(),
            },
            files: files.to_vec(),
        };

        let url = device_url(target, "/api/localsend/v2/prepare-upload");
        let response = self.client.post(&url).json(&request).send().await?;

        if !response.status().is_success() {
            let status = response.status();
            let body = response.text().await.unwrap_or_default();
            anyhow::bail!("prepare-upload failed: {} - {}", status, body);
        }

        Ok(response.json().await?)
    }

    /// POST confirm-upload. The receiver has a 60 s approval window, so the
    /// request must outlive it (Dart used a 65 s timeout).
    pub async fn confirm_upload(
        &self,
        target: &Device,
        session_id: &str,
        approval_timeout: std::time::Duration,
    ) -> Result<()> {
        let url = device_url(target, "/api/localsend/v2/confirm-upload");
        let response = self
            .client
            .post(&url)
            .json(&ConfirmUploadRequest {
                session_id: session_id.to_string(),
            })
            .timeout(approval_timeout)
            .send()
            .await?;

        if !response.status().is_success() {
            let status = response.status();
            let body = response.text().await.unwrap_or_default();
            anyhow::bail!("confirm-upload failed: {} - {}", status, body);
        }

        let _resp: ConfirmUploadResponse = response.json().await?;
        Ok(())
    }

    /// Port of the Dart `sendFiles` flow. Fetches the peer's real port first,
    /// then runs prepare → confirm → sequential per-file uploads with
    /// progress, using the cancel registry for cooperative cancellation.
    pub async fn send_files(
        &self,
        target: &Device,
        files: &[(PathBuf, String)],
        on_file_progress: Option<FileProgressCallback>,
        on_file_started: Option<FileStartedCallback>,
    ) -> Result<String> {
        let local_session_id = Uuid::new_v4().to_string();
        self.send_files_with_session(
            &local_session_id,
            target,
            files,
            on_file_progress,
            on_file_started,
        )
        .await?;
        Ok(local_session_id)
    }

    /// Same as `send_files`, but the caller provides the local session id —
    /// used by the mobile bridge so the host app can poll progress while
    /// the transfer is still running.
    pub async fn send_files_with_session(
        &self,
        local_session_id: &str,
        target: &Device,
        files: &[(PathBuf, String)],
        on_file_progress: Option<FileProgressCallback>,
        on_file_started: Option<FileStartedCallback>,
    ) -> Result<()> {
        tracing::info!("Sending {} files to {}", files.len(), target.alias);

        let mut file_infos = Vec::new();
        let mut file_progresses = Vec::new();

        for (path, name) in files {
            let metadata = tokio::fs::metadata(path).await?;
            let file_id = Uuid::new_v4().to_string();
            file_infos.push(FileInfo {
                id: file_id.clone(),
                file_name: name.clone(),
                relative_path: String::new(),
                size: metadata.len(),
                file_type: mime_guess::from_path(path)
                    .first_or_octet_stream()
                    .to_string(),
                preview: None,
            });
            file_progresses.push(FileProgress::new(file_id, name.clone(), metadata.len()));
        }

        self.progress_tracker.write().await.insert(
            local_session_id.to_string(),
            TransferProgress::new(local_session_id.to_string(), file_progresses),
        );

        // Fetch the actual device info so we use the correct port
        let default_port = target.port;
        let target = self
            .fetch_info(&target.ip, default_port)
            .await
            .unwrap_or_else(|| target.clone());

        let prepare_response = self.prepare_upload(&target, &file_infos).await?;
        let server_session_id = prepare_response.session_id.clone();
        tracing::info!("Upload prepared, server session: {}", server_session_id);

        self.confirm_upload(
            &target,
            &server_session_id,
            std::time::Duration::from_secs(65),
        )
        .await?;
        tracing::info!("Three-way handshake complete, starting transfer");

        let (cancel_tx, cancel_rx) = watch::channel(false);
        crate::register_cancellation(&local_session_id, cancel_tx).await;

        let total = files.len();
        for (index, (path, _name)) in files.iter().enumerate() {
            if let Some(cb) = on_file_started.as_ref() {
                cb(index, total);
            }

            let file_id = file_infos[index].id.clone();
            let file_response = prepare_response
                .files
                .iter()
                .find(|f| f.id == file_id)
                .ok_or_else(|| anyhow::anyhow!("No token for file {}", file_infos[index].file_name))?;

            let mut cancel_rx = cancel_rx.clone();
            if *cancel_rx.borrow_and_update() {
                break;
            }

            upload_file(UploadJob {
                client: &self.client,
                tracker: &self.progress_tracker,
                target: &target,
                file_path: path,
                server_session_id: &server_session_id,
                file_id: &file_id,
                token: &file_response.token,
                file_size: file_infos[index].size,
                content_type: &file_infos[index].file_type,
                local_session_id: &local_session_id,
                cancel_rx: &mut cancel_rx,
                on_file_progress: on_file_progress.clone(),
            })
            .await;

            {
                let mut guard = self.progress_tracker.write().await;
                if let Some(progress) = guard.get_mut(&local_session_id.to_string()) {
                    progress.mark_file_completed(&file_id);
                }
            }
        }

        crate::unregister_cancellation(&local_session_id).await;

        tracing::info!("All files sent");
        Ok(())
    }

    pub async fn cancel_transfer(&self, session_id: &str) {
        let mut tracker = self.progress_tracker.write().await;
        if let Some(progress) = tracker.get_mut(session_id) {
            progress.cancel();
            tracing::info!("Transfer {} cancelled", session_id);
        }
        crate::notify_cancellation(session_id).await;
    }
}

struct UploadJob<'a> {
    client: &'a reqwest::Client,
    tracker: &'a ProgressTracker,
    target: &'a Device,
    file_path: &'a PathBuf,
    server_session_id: &'a str,
    file_id: &'a str,
    token: &'a str,
    file_size: u64,
    content_type: &'a str,
    local_session_id: &'a str,
    cancel_rx: &'a mut watch::Receiver<bool>,
    on_file_progress: Option<FileProgressCallback>,
}

async fn upload_file(job: UploadJob<'_>) {
    let UploadJob {
        client,
        tracker,
        target,
        file_path,
        server_session_id,
        file_id,
        token,
        file_size,
        content_type,
        local_session_id,
        cancel_rx,
        on_file_progress,
    } = job;

    tracing::info!(
        "Uploading file: {:?} ({} bytes / {:.2} MB)",
        file_path,
        file_size,
        file_size as f64 / 1_048_576.0
    );

    {
        let mut guard = tracker.write().await;
        if let Some(progress) = guard.get_mut(local_session_id) {
            if let Some(file) = progress.files.iter_mut().find(|f| f.file_id == file_id) {
                file.status = ProgressStatus::Transferring;
            }
        }
    }

    let url = device_url(
        target,
        &format!(
            "/api/localsend/v2/upload?sessionId={}&fileId={}&token={}",
            server_session_id, file_id, token
        ),
    );

    let file = match tokio::fs::File::open(file_path).await {
        Ok(f) => f,
        Err(e) => {
            let mut guard = tracker.write().await;
            if let Some(progress) = guard.get_mut(local_session_id) {
                progress.mark_file_failed(file_id, format!("Failed to open file: {}", e));
            }
            return;
        }
    };
    let mut reader = tokio::io::BufReader::new(file);

    let (tx, rx) = tokio::sync::mpsc::channel::<Result<bytes::Bytes, std::io::Error>>(64);

    let tracker_clone = tracker.clone();
    let local_sid = local_session_id.to_string();
    let fid = file_id.to_string();
    let fsize = file_size;
    let chunk_size = 64 * 1024;

    let mut cancel = cancel_rx.clone();
    tokio::spawn(async move {
        let mut bytes_sent = 0u64;
        let mut buffer = vec![0u8; chunk_size];

        loop {
            if *cancel.borrow_and_update() {
                let _ = tx
                    .send(Err(std::io::Error::new(
                        std::io::ErrorKind::Interrupted,
                        "transfer cancelled",
                    )))
                    .await;
                break;
            }

            match reader.read(&mut buffer).await {
                Ok(0) => break,
                Ok(n) => {
                    bytes_sent += n as u64;
                    {
                        let mut guard = tracker_clone.write().await;
                        if let Some(progress) = guard.get_mut(&local_sid) {
                            progress.update_file_progress(&fid, bytes_sent);
                        }
                    }
                    if let Some(cb) = on_file_progress.as_ref() {
                        cb(&fid, bytes_sent, fsize);
                    }
                    let chunk = bytes::Bytes::copy_from_slice(&buffer[..n]);
                    if tx.send(Ok(chunk)).await.is_err() {
                        break;
                    }
                }
                Err(e) => {
                    let _ = tx.send(Err(e)).await;
                    break;
                }
            }
        }
    });

    let stream = tokio_stream::wrappers::ReceiverStream::new(rx);
    let body = reqwest::Body::wrap_stream(stream);

    let response = match client
        .post(&url)
        .header("Content-Type", content_type)
        .header("Content-Length", file_size.to_string())
        .body(body)
        .send()
        .await
    {
        Ok(r) => r,
        Err(e) => {
            let cancelled = *cancel_rx.borrow();
            let mut guard = tracker.write().await;
            if let Some(progress) = guard.get_mut(local_session_id) {
                if cancelled {
                    progress.mark_file_failed(file_id, "Cancelled".to_string());
                } else {
                    progress.mark_file_failed(file_id, format!("Upload request failed: {}", e));
                }
            }
            return;
        }
    };

    if !response.status().is_success() {
        let status = response.status();
        let body = response.text().await.unwrap_or_default();
        let mut guard = tracker.write().await;
        if let Some(progress) = guard.get_mut(local_session_id) {
            progress.mark_file_failed(file_id, format!("Upload failed: {} - {}", status, body));
        }
        return;
    }

    tracing::info!("File uploaded: {:?}", file_path);
}