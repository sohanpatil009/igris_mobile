use crate::models::*;
use crate::progress::*;
use axum::{
    extract::{Query, State},
    http::StatusCode,
    response::Json,
    routing::{get, post},
    Router,
};
use futures::StreamExt;
use serde::Deserialize;
use std::path::{Path, PathBuf};
use std::sync::Arc;
use tokio::io::AsyncWriteExt;
use tokio::sync::RwLock;
use uuid::Uuid;

/// Safe filename — strips path separators and `..` to prevent traversal.
fn sanitize_filename(name: &str) -> String {
    let mut safe: String = name
        .chars()
        .filter(|c| !matches!(c, '/' | '\\' | ':' | '\0'))
        .collect();
    while safe.contains("..") {
        safe = safe.replace("..", "");
    }
    if safe.trim().is_empty() {
        safe = "unnamed_file".to_string();
    }
    safe
}

/// Safe relative path — allows forward `/` as subdirectory separator but
/// strips backslash, colon, null, and blocks `..` path traversal.
fn sanitize_relative_path(path: &str) -> String {
    let mut safe: String = path
        .chars()
        .filter(|c| !matches!(c, ':' | '\0'))
        .collect();
    safe = safe.replace('\\', "/");
    while safe.contains("//") {
        safe = safe.replace("//", "/");
    }
    let trimmed = safe.trim_matches('/');
    let segments: Vec<&str> = trimmed
        .split('/')
        .filter(|s| !s.is_empty() && *s != ".")
        .collect();
    let mut clean = Vec::new();
    for seg in segments {
        if seg == ".." {
            clean.pop();
        } else {
            clean.push(seg);
        }
    }
    clean.join("/")
}

/// If `path` exists, append a counter before the extension:
/// `file.txt` → `file (1).txt`, `file (2).txt`, etc.
fn resolve_conflict_path(path: &Path) -> PathBuf {
    if !path.exists() {
        return path.to_path_buf();
    }

    let parent = path.parent().unwrap_or(Path::new("."));
    let stem = path.file_stem().and_then(|s| s.to_str()).unwrap_or("file");
    let ext = path
        .extension()
        .and_then(|s| s.to_str())
        .map(|e| format!(".{}", e))
        .unwrap_or_default();

    for i in 1..1000 {
        let candidate = parent.join(format!("{} ({}){}", stem, i, ext));
        if !candidate.exists() {
            return candidate;
        }
    }
    path.to_path_buf()
}

/// Configuration for the LocalSend receiver. `download_dir` replaces
/// `getApplicationDocumentsDirectory()/IGRIS` from the Dart server — the
/// host app supplies the sandboxed path (Android app storage) via FFI.
#[derive(Clone, Debug)]
pub struct ServerConfig {
    pub identity: DeviceIdentity,
    pub download_dir: PathBuf,
    pub cert_dir: PathBuf,
}

#[derive(Clone)]
pub struct ServerState {
    pub local_device: Arc<RwLock<Device>>,
    pub sessions: Arc<RwLock<Vec<TransferState>>>,
    pub download_dir: Arc<PathBuf>,
}

fn default_download_dir() -> PathBuf {
    std::env::current_dir().unwrap_or_else(|_| PathBuf::from("."))
}

pub fn create_router(state: ServerState) -> Router {
    Router::new()
        .route("/api/localsend/v2/info", get(info_handler))
        .route("/api/localsend/v2/register", post(register_handler))
        .route("/api/localsend/v2/prepare-upload", post(prepare_upload_handler))
        .route("/api/localsend/v2/confirm-upload", post(confirm_upload_handler))
        .route("/api/localsend/v2/upload", post(upload_handler))
        .layer(
            tower::ServiceBuilder::new()
                .layer(axum::extract::DefaultBodyLimit::max(10 * 1024 * 1024 * 1024)),
        )
        .with_state(state)
}

async fn info_handler(State(state): State<ServerState>) -> Json<Device> {
    Json(state.local_device.read().await.clone())
}

async fn register_handler(
    State(state): State<ServerState>,
    Json(_request): Json<RegisterRequest>,
) -> Json<RegisterResponse> {
    let device = state.local_device.read().await;
    Json(RegisterResponse {
        alias: device.alias.clone(),
        version: "2.0".to_string(),
        device_model: device.device_model.clone(),
        device_type: device.device_type.clone(),
        fingerprint: device.id.clone(),
    })
}

async fn prepare_upload_handler(
    State(state): State<ServerState>,
    Json(request): Json<PrepareUploadRequest>,
) -> Result<Json<PrepareUploadResponse>, StatusCode> {
    tracing::info!("Preparing upload from {}", request.info.alias);
    tracing::info!("Files to receive: {}", request.files.len());

    let session_id = Uuid::new_v4().to_string();
    let mut file_responses = Vec::new();

    for file in &request.files {
        file_responses.push(FileResponse {
            id: file.id.clone(),
            token: Uuid::new_v4().to_string(),
        });
    }

    let safe_files: Vec<_> = request
        .files
        .iter()
        .map(|f| FileInfo {
            file_name: sanitize_filename(&f.file_name),
            relative_path: sanitize_relative_path(&f.relative_path),
            ..f.clone()
        })
        .collect();

    crate::add_pending_transfer(crate::PendingTransfer {
        session_id: session_id.clone(),
        sender_name: request.info.alias.clone(),
        sender_device: request.info.device_model.clone(),
        file_count: safe_files.len(),
        total_size: safe_files.iter().map(|f| f.size).sum(),
        files: safe_files.iter().map(|f| f.file_name.clone()).collect(),
        created_at: std::time::Instant::now(),
        awaiting_approval: false,
    })
    .await;
    tracing::info!("Added pending transfer for approval: {}", session_id);

    let transfer_state = TransferState {
        session_id: session_id.clone(),
        files: safe_files
            .iter()
            .map(|f| {
                let save_path = if f.relative_path.is_empty() {
                    PathBuf::from(&f.file_name)
                } else {
                    PathBuf::from(&f.relative_path).join(&f.file_name)
                };
                FileTransfer {
                    id: f.id.clone(),
                    name: f.file_name.clone(),
                    path: save_path,
                    size: f.size,
                    transferred: 0,
                    token: file_responses
                        .iter()
                        .find(|fr| fr.id == f.id)
                        .map(|fr| fr.token.clone()),
                }
            })
            .collect(),
        total_size: safe_files.iter().map(|f| f.size).sum(),
        transferred: 0,
        status: TransferStatus::Preparing,
        confirmed: false,
        created_at: std::time::Instant::now(),
    };

    state.sessions.write().await.push(transfer_state);

    Ok(Json(PrepareUploadResponse {
        session_id,
        files: file_responses,
    }))
}

async fn confirm_upload_handler(
    State(state): State<ServerState>,
    Json(request): Json<ConfirmUploadRequest>,
) -> Result<Json<ConfirmUploadResponse>, StatusCode> {
    tracing::info!("Confirming upload for session: {}", request.session_id);

    let notify = crate::register_approval_watch(&request.session_id).await;
    crate::mark_awaiting(&request.session_id).await;

    // Skip the wait if the user already accepted (accept can land before this
    // request arrives — the click and the HTTP request race).
    if !crate::is_transfer_approved(&request.session_id).await {
        let max_wait = std::time::Duration::from_secs(60);

        tracing::info!("Waiting for user approval...");

        let notified = tokio::time::timeout(max_wait, notify.notified()).await;

        if notified.is_err() {
            tracing::warn!("Timeout waiting for approval: {}", request.session_id);
            crate::deny_transfer(&request.session_id).await;
            return Err(StatusCode::REQUEST_TIMEOUT);
        }
    }

    let is_approved = crate::is_transfer_approved(&request.session_id).await;

    if !is_approved {
        tracing::warn!("Transfer denied by user: {}", request.session_id);
        return Err(StatusCode::FORBIDDEN);
    }

    tracing::info!("Transfer approved by user");

    let mut sessions = state.sessions.write().await;
    let session = sessions
        .iter_mut()
        .find(|s| s.session_id == request.session_id)
        .ok_or_else(|| {
            tracing::error!("Session not found: {}", request.session_id);
            StatusCode::NOT_FOUND
        })?;

    session.confirmed = true;
    session.status = TransferStatus::Transferring;

    let file_progresses: Vec<FileProgress> = session
        .files
        .iter()
        .map(|f| FileProgress::new(f.id.clone(), f.name.clone(), f.size))
        .collect();

    let transfer_progress = TransferProgress::new(request.session_id.clone(), file_progresses);
    let tracker = crate::get_progress_tracker();
    tracker
        .write()
        .await
        .insert(request.session_id.clone(), transfer_progress);

    tracing::info!(
        "Upload confirmed for session: {} - Progress tracking initialized",
        request.session_id
    );

    crate::clear_approved(&request.session_id).await;

    Ok(Json(ConfirmUploadResponse {
        status: "ready".to_string(),
    }))
}

#[derive(Deserialize)]
struct UploadQuery {
    #[serde(rename = "sessionId")]
    session_id: String,
    #[serde(rename = "fileId")]
    file_id: String,
    token: String,
}

async fn upload_handler(
    State(state): State<ServerState>,
    Query(query): Query<UploadQuery>,
    body: axum::body::Body,
) -> Result<StatusCode, StatusCode> {
    tracing::info!("Receiving file: {}", query.file_id);

    let relative_path;
    let file_name;
    let file_size;
    let expected_token;
    {
        let sessions = state.sessions.read().await;
        let session = sessions
            .iter()
            .find(|s| s.session_id == query.session_id)
            .ok_or_else(|| {
                tracing::error!("Session not found: {}", query.session_id);
                StatusCode::NOT_FOUND
            })?;

        if !session.confirmed {
            tracing::error!("Session not confirmed: {}", query.session_id);
            return Err(StatusCode::PRECONDITION_FAILED);
        }

        let file = session
            .files
            .iter()
            .find(|f| f.id == query.file_id)
            .ok_or_else(|| {
                tracing::error!("File not found in session: {}", query.file_id);
                StatusCode::NOT_FOUND
            })?;

        expected_token = file.token.clone();
        relative_path = file.path.clone();
        file_name = file.name.clone();
        file_size = file.size;
    }

    if let Some(ref expected) = expected_token {
        if expected != &query.token {
            tracing::error!("Invalid token for file {}", query.file_id);
            return Err(StatusCode::UNAUTHORIZED);
        }
    }

    let download_dir = state.download_dir.as_path();

    let has_subdir = relative_path
        .parent()
        .map(|p| !p.as_os_str().is_empty())
        .unwrap_or(false);
    let save_path = if has_subdir {
        let dir = download_dir.join(relative_path.parent().unwrap());
        tokio::fs::create_dir_all(&dir)
            .await
            .map_err(|e| {
                tracing::error!("Failed to create directory {:?}: {}", dir, e);
                StatusCode::INTERNAL_SERVER_ERROR
            })?;
        dir.join(relative_path.file_name().unwrap())
    } else {
        download_dir.join(&file_name)
    };
    let file_path = resolve_conflict_path(&save_path);
    tracing::info!("Saving file to: {:?}", file_path);

    let mut file = tokio::fs::File::create(&file_path)
        .await
        .map_err(|e| {
            tracing::error!("Failed to create file: {}", e);
            StatusCode::INTERNAL_SERVER_ERROR
        })?;

    let mut stream = body.into_data_stream();
    let mut total_bytes: u64 = 0;
    let tracker = crate::get_progress_tracker();

    while let Some(chunk_result) = stream.next().await {
        let chunk = chunk_result.map_err(|_| StatusCode::INTERNAL_SERVER_ERROR)?;
        file.write_all(&chunk).await.map_err(|e| {
            tracing::error!("Failed to write chunk: {}", e);
            StatusCode::INTERNAL_SERVER_ERROR
        })?;
        total_bytes += chunk.len() as u64;

        {
            let mut guard = tracker.write().await;
            if let Some(p) = guard.get_mut(&query.session_id) {
                p.update_file_progress(&query.file_id, total_bytes);
            }
        }
    }

    file.flush().await.map_err(|e| {
        tracing::error!("Failed to flush file: {}", e);
        StatusCode::INTERNAL_SERVER_ERROR
    })?;

    {
        let mut guard = tracker.write().await;
        if let Some(p) = guard.get_mut(&query.session_id) {
            p.mark_file_completed(&query.file_id);
        }
    }

    if total_bytes != file_size {
        tracing::warn!(
            "File size mismatch for {}: expected {}, written {}",
            file_name,
            file_size,
            total_bytes
        );
    }

    tracing::info!("File saved: {:?} ({} bytes)", file_path, total_bytes);
    Ok(StatusCode::OK)
}

/// A running LocalSend server pair. Dropping it aborts both listeners.
pub struct RunningServer {
    pub http_port: u16,
    pub tls_port: u16,
    pub local_device: Arc<RwLock<Device>>,
    handles: Vec<tokio::task::JoinHandle<()>>,
}

impl Drop for RunningServer {
    fn drop(&mut self) {
        for handle in self.handles.drain(..) {
            handle.abort();
        }
    }
}

/// Starts HTTP + TLS proxy listeners next to each other. Both servers run in
/// background tasks owned by the returned `RunningServer`.
pub async fn start_server(config: ServerConfig) -> Result<RunningServer, anyhow::Error> {
    let identity = config.identity.clone();
    let download_dir = if config.download_dir.as_os_str().is_empty() {
        default_download_dir()
    } else {
        config.download_dir
    };

    let local_device = Device::new_mobile(&identity, String::new(), 0);
    let device = Arc::new(RwLock::new(local_device.clone()));
    let state = ServerState {
        local_device: device.clone(),
        sessions: Arc::new(RwLock::new(Vec::new())),
        download_dir: Arc::new(download_dir),
    };

    let app = create_router(state.clone());

    let cleanup_sessions = state.sessions.clone();
    let mut handles = Vec::new();
    handles.push(tokio::spawn(async move {
        loop {
            tokio::time::sleep(std::time::Duration::from_secs(300)).await;
            let tracker = crate::get_progress_tracker();
            let tracker_guard = tracker.read().await;
            let mut sessions = cleanup_sessions.write().await;
            let before = sessions.len();
            sessions.retain(|s| {
                match s.status {
                    TransferStatus::Preparing => {
                        s.created_at.elapsed() < std::time::Duration::from_secs(120)
                    }
                    TransferStatus::Transferring => tracker_guard
                        .get(&s.session_id)
                        .map(|p| !(p.is_complete() || p.is_cancelled))
                        .unwrap_or(false),
                    _ => false,
                }
            });
            drop(tracker_guard);
            if before != sessions.len() {
                tracing::info!("Cleaned up {} stale sessions", before - sessions.len());
            }
        }
    }));

    let mut bound = None;

    for try_port in crate::models::FASTSWAP_HTTP_PORT..(crate::models::FASTSWAP_HTTP_PORT + 10) {
        let addr = format!("0.0.0.0:{}", try_port);
        match tokio::net::TcpListener::bind(&addr).await {
            Ok(listener) => {
                let server_port = try_port;
                let tls_proxy_port = if server_port == crate::models::FASTSWAP_HTTP_PORT {
                    crate::models::FASTSWAP_TLS_PORT
                } else {
                    server_port + 1
                };

                {
                    let mut dev = device.write().await;
                    dev.port = tls_proxy_port;
                }

                tracing::info!(
                    "Server started on HTTP port {}, TLS port {}",
                    server_port,
                    tls_proxy_port
                );

                let tls_cfg = crate::tls::get_or_create_tls_config(&config.cert_dir)
                    .map_err(|e| anyhow::anyhow!("TLS init error: {}", e))?
                    .server_config;

                let proxy_handle = tokio::spawn(async move {
                    if let Err(e) =
                        crate::tls::start_tls_proxy(tls_proxy_port, server_port, tls_cfg).await
                    {
                        tracing::error!("TLS proxy error: {}", e);
                    }
                });

                let app = app.clone();
                let serve_handle = tokio::spawn(async move {
                    if let Err(e) = axum::serve(listener, app).await {
                        tracing::error!("Server error: {}", e);
                    }
                });

                bound = Some((server_port, tls_proxy_port, serve_handle, proxy_handle));
                break;
            }
            Err(_) => {
                if try_port == crate::models::FASTSWAP_HTTP_PORT {
                    tracing::warn!(
                        "Port {} in use, trying alternatives...",
                        crate::models::FASTSWAP_HTTP_PORT
                    );
                }
                continue;
            }
        }
    }

    let (http_port, tls_port, serve_handle, proxy_handle) = match bound {
        Some(b) => b,
        None => {
            anyhow::bail!(
                "Could not bind to any port in range {}-{}",
                crate::models::FASTSWAP_HTTP_PORT,
                crate::models::FASTSWAP_HTTP_PORT + 9
            )
        }
    };

    handles.push(serve_handle);
    handles.push(proxy_handle);

    {
        let mut dev = device.write().await;
        dev.port = tls_port;
        tracing::info!("Device: {} fingerprint {} on TLS {}", dev.alias, dev.id, tls_port);
    }

    Ok(RunningServer {
        http_port,
        tls_port,
        local_device: device,
        handles,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_sanitize_filename_removes_path_separators() {
        assert_eq!(sanitize_filename("hello/world.txt"), "helloworld.txt");
        assert_eq!(sanitize_filename("hello\\world.txt"), "helloworld.txt");
    }

    #[test]
    fn test_sanitize_filename_removes_dotdot() {
        assert_eq!(sanitize_filename("../../etc/passwd"), "etcpasswd");
        assert_eq!(sanitize_filename("foo/../bar"), "foobar");
    }

    #[test]
    fn test_sanitize_filename_removes_null() {
        assert_eq!(sanitize_filename("bad\0file.txt"), "badfile.txt");
    }

    #[test]
    fn test_sanitize_filename_allows_normal() {
        assert_eq!(sanitize_filename("normal-file.txt"), "normal-file.txt");
        assert_eq!(sanitize_filename("photo_2024.jpg"), "photo_2024.jpg");
    }

    #[test]
    fn test_sanitize_filename_empty_falls_back() {
        assert_eq!(sanitize_filename(""), "unnamed_file");
        assert_eq!(sanitize_filename("   "), "unnamed_file");
    }

    #[test]
    fn test_sanitize_filename_removes_colon() {
        assert_eq!(sanitize_filename("C:\\\\Windows\\file.txt"), "CWindowsfile.txt");
    }

    #[test]
    fn test_sanitize_relative_path_blocks_traversal() {
        assert_eq!(sanitize_relative_path("../../etc/passwd"), "etc/passwd");
        assert_eq!(sanitize_relative_path("a/../../b/c"), "b/c");
    }

    #[test]
    fn test_sanitize_relative_path_normalizes_separators() {
        assert_eq!(sanitize_relative_path("a\\b\\c.txt"), "a/b/c.txt");
        assert_eq!(sanitize_relative_path("a//b"), "a/b");
        assert_eq!(sanitize_relative_path("/a/b/"), "a/b");
    }

    #[test]
    fn test_sanitize_relative_path_removes_dot_segments() {
        assert_eq!(sanitize_relative_path("a/./b"), "a/b");
    }

    #[test]
    fn test_resolve_conflict_path_no_conflict() {
        let tmp = std::env::temp_dir().join("__fastswap_test_unique_abc.txt");
        let _ = std::fs::remove_file(&tmp);
        let resolved = resolve_conflict_path(&tmp);
        assert_eq!(resolved, tmp);
    }

    #[tokio::test]
    async fn test_resolve_conflict_path_appends_counter() {
        let dir = tempfile::tempdir().unwrap();
        let original = dir.path().join("file.txt");
        tokio::fs::write(&original, b"x").await.unwrap();
        let resolved = resolve_conflict_path(&original);
        assert_eq!(resolved, dir.path().join("file (1).txt"));
        assert!(!resolved.exists());
    }
}