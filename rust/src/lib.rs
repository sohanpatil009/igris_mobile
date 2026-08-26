//! IGRIS Mobile — LocalSend v2.0 file transfer (Rust port of the Dart
//! `localsend_client.dart` / `localsend_server.dart` / `models.dart` logic,
//! matching the desktop `igris-ecosystem/src/fastswap/` implementation).
//!
//! The crate is a pure library with no Dart/Flutter dependencies. The host
//! app supplies identity + paths (`DeviceIdentity`, `ServerConfig`) and can
//! drive approval/cancellation through the registries below, or via
//! `flutter_rust_bridge` later.

pub mod client;
pub mod models;
pub mod progress;
pub mod server;
pub mod tls;

pub use client::TransferClient;
pub use models::*;
pub use progress::*;
pub use server::{RunningServer, ServerConfig, ServerState};

use std::collections::HashMap;
use std::sync::Arc;
use tokio::sync::RwLock;

static GLOBAL_PROGRESS_TRACKER: once_cell::sync::Lazy<ProgressTracker> =
    once_cell::sync::Lazy::new(progress::create_progress_tracker);

/// Global progress tracker shared by client and server (UI access point,
/// same role as the Flutter store feeding progress bars).
pub fn get_progress_tracker() -> ProgressTracker {
    Arc::clone(&GLOBAL_PROGRESS_TRACKER)
}

/// A transfer awaiting the user's accept/deny decision (`IncomingTransfer`
/// in the Dart server).
#[derive(Clone, Debug)]
pub struct PendingTransfer {
    pub session_id: String,
    pub sender_name: String,
    pub sender_device: String,
    pub file_count: usize,
    pub total_size: u64,
    pub files: Vec<String>,
    /// When this entry was created — stale entries (confirm-upload never
    /// arrived) are pruned after `PENDING_TTL`.
    pub created_at: std::time::Instant,
    /// True once the sender's `confirm-upload` request is blocked waiting for
    /// our decision. Only awaiting transfers are shown in the accept popup.
    pub awaiting_approval: bool,
}

const PENDING_TTL: std::time::Duration = std::time::Duration::from_secs(120);

static PENDING_TRANSFERS: once_cell::sync::Lazy<Arc<RwLock<Vec<PendingTransfer>>>> =
    once_cell::sync::Lazy::new(|| Arc::new(RwLock::new(Vec::new())));

static APPROVED_SESSIONS: once_cell::sync::Lazy<Arc<RwLock<Vec<String>>>> =
    once_cell::sync::Lazy::new(|| Arc::new(RwLock::new(Vec::new())));

type ApprovalNotifierMap = HashMap<String, Arc<tokio::sync::Notify>>;
type CancellationRegistry = HashMap<String, tokio::sync::watch::Sender<bool>>;

static APPROVAL_NOTIFIERS: once_cell::sync::Lazy<Arc<RwLock<ApprovalNotifierMap>>> =
    once_cell::sync::Lazy::new(|| Arc::new(RwLock::new(HashMap::new())));

static CANCELLATION_REGISTRY: once_cell::sync::Lazy<Arc<RwLock<CancellationRegistry>>> =
    once_cell::sync::Lazy::new(|| Arc::new(RwLock::new(HashMap::new())));

/// Register a watch for approval on a session. The returned `Notify` fires
/// when `approve_transfer` or `deny_transfer` is called.
pub async fn register_approval_watch(session_id: &str) -> Arc<tokio::sync::Notify> {
    let mut map = APPROVAL_NOTIFIERS.write().await;
    let n = Arc::new(tokio::sync::Notify::new());
    map.insert(session_id.to_string(), n.clone());
    n
}

/// Register a cancellation sender for a session. The sender should drop
/// the returned `Receiver` when the transfer completes so the entry is
/// cleaned up.
pub async fn register_cancellation(session_id: &str, tx: tokio::sync::watch::Sender<bool>) {
    CANCELLATION_REGISTRY
        .write()
        .await
        .insert(session_id.to_string(), tx);
}

/// Unregister a cancellation sender (called when transfer completes naturally).
pub async fn unregister_cancellation(session_id: &str) {
    CANCELLATION_REGISTRY.write().await.remove(session_id);
}

/// Notify all watchers that a transfer should be cancelled.
pub async fn notify_cancellation(session_id: &str) {
    if let Some(tx) = CANCELLATION_REGISTRY.write().await.remove(session_id) {
        let _ = tx.send(true);
    }
}

/// Add pending transfer for approval.
pub async fn add_pending_transfer(transfer: PendingTransfer) {
    let mut pending = PENDING_TRANSFERS.write().await;
    prune_stale_locked(&mut pending);
    pending.push(transfer);
}

fn prune_stale_locked(pending: &mut Vec<PendingTransfer>) {
    let now = std::time::Instant::now();
    pending.retain(|t| t.awaiting_approval || now.duration_since(t.created_at) < PENDING_TTL);
}

/// Mark the transfer as actively awaiting approval (sender's confirm-upload
/// is blocked on our decision). Called by the server's confirm handler.
pub async fn mark_awaiting(session_id: &str) {
    let mut pending = PENDING_TRANSFERS.write().await;
    if let Some(t) = pending.iter_mut().find(|t| t.session_id == session_id) {
        t.awaiting_approval = true;
    }
}

/// Get all pending transfers (pruning stale entries first).
pub async fn get_pending_transfers() -> Vec<PendingTransfer> {
    let mut pending = PENDING_TRANSFERS.write().await;
    prune_stale_locked(&mut pending);
    pending.clone()
}

/// Approve a transfer (the UI's Accept button).
pub async fn approve_transfer(session_id: &str) {
    let mut approved = APPROVED_SESSIONS.write().await;
    approved.push(session_id.to_string());

    let mut pending = PENDING_TRANSFERS.write().await;
    pending.retain(|t| t.session_id != session_id);

    if let Some(notify) = APPROVAL_NOTIFIERS.write().await.remove(session_id) {
        notify.notify_one();
    }
}

/// Deny a transfer (the UI's Deny button).
pub async fn deny_transfer(session_id: &str) {
    let mut pending = PENDING_TRANSFERS.write().await;
    pending.retain(|t| t.session_id != session_id);

    if let Some(notify) = APPROVAL_NOTIFIERS.write().await.remove(session_id) {
        notify.notify_one();
    }
}

/// Check if transfer is approved.
pub async fn is_transfer_approved(session_id: &str) -> bool {
    let approved = APPROVED_SESSIONS.read().await;
    approved.contains(&session_id.to_string())
}

/// Drop the approval marker once the confirm handshake has consumed it.
pub async fn clear_approved(session_id: &str) {
    APPROVED_SESSIONS
        .write()
        .await
        .retain(|s| s != session_id);
}

#[cfg(test)]
mod tests {
    use super::*;

    #[tokio::test]
    async fn test_approve_transfer_notifies_watcher() {
        let session_id = "test-session-1";
        let notify = register_approval_watch(session_id).await;

        let notified = {
            let notify = notify.clone();
            let sid = session_id.to_string();
            tokio::spawn(async move {
                notify.notified().await;
                is_transfer_approved(&sid).await
            })
        };

        tokio::time::sleep(tokio::time::Duration::from_millis(50)).await;

        approve_transfer(session_id).await;

        let approved = tokio::time::timeout(std::time::Duration::from_secs(1), notified)
            .await
            .expect("timeout waiting for notification")
            .expect("task panicked");

        assert!(approved, "transfer should be approved");
    }

    #[tokio::test]
    async fn test_deny_transfer_notifies_watcher() {
        let session_id = "test-session-2";
        let notify = register_approval_watch(session_id).await;

        let notified = {
            let notify = notify.clone();
            let sid = session_id.to_string();
            tokio::spawn(async move {
                notify.notified().await;
                is_transfer_approved(&sid).await
            })
        };

        tokio::time::sleep(tokio::time::Duration::from_millis(50)).await;

        deny_transfer(session_id).await;

        let approved = tokio::time::timeout(std::time::Duration::from_secs(1), notified)
            .await
            .expect("timeout waiting for notification")
            .expect("task panicked");

        assert!(!approved, "transfer should not be approved after denial");
    }

    #[tokio::test]
    async fn test_approve_then_check_pending_removed() {
        let session_id = "test-session-3";

        let pending = PendingTransfer {
            session_id: session_id.to_string(),
            sender_name: "TestSender".into(),
            sender_device: "TestDevice".into(),
            file_count: 2,
            total_size: 1024,
            files: vec!["a.txt".into(), "b.txt".into()],
            created_at: std::time::Instant::now(),
            awaiting_approval: false,
        };
        add_pending_transfer(pending).await;

        approve_transfer(session_id).await;

        let pending_list = get_pending_transfers().await;
        assert!(
            !pending_list.iter().any(|t| t.session_id == session_id),
            "approved transfer should be removed from pending"
        );
    }

    #[tokio::test]
    async fn test_stale_pending_is_pruned() {
        let session_id = "test-session-stale";
        let mut pending = PendingTransfer {
            session_id: session_id.to_string(),
            sender_name: "Ghost".into(),
            sender_device: "GhostDevice".into(),
            file_count: 1,
            total_size: 42,
            files: vec!["ghost.txt".into()],
            created_at: std::time::Instant::now(),
            awaiting_approval: false,
        };
        pending.created_at =
            std::time::Instant::now() - std::time::Duration::from_secs(PENDING_TTL.as_secs() + 1);
        add_pending_transfer(pending).await;

        let pending_list = get_pending_transfers().await;
        assert!(
            pending_list.iter().all(|t| t.session_id != session_id),
            "stale (never-confirmed) pending transfer should be pruned"
        );
    }

    #[tokio::test]
    async fn test_awaiting_pending_never_pruned() {
        let session_id = "test-session-awaiting";
        let pending = PendingTransfer {
            session_id: session_id.to_string(),
            sender_name: "Sender".into(),
            sender_device: "SenderDevice".into(),
            file_count: 1,
            total_size: 42,
            files: vec!["a.txt".into()],
            created_at: std::time::Instant::now(),
            awaiting_approval: false,
        };
        add_pending_transfer(pending).await;
        mark_awaiting(session_id).await;

        let mut pending_list = get_pending_transfers().await;
        let entry = pending_list
            .iter_mut()
            .find(|t| t.session_id == session_id)
            .expect("awaiting transfer should still be listed");
        entry.created_at =
            std::time::Instant::now() - std::time::Duration::from_secs(PENDING_TTL.as_secs() + 1);

        let pending_list = get_pending_transfers().await;
        assert!(
            pending_list
                .iter()
                .any(|t| t.session_id == session_id && t.awaiting_approval),
            "awaiting transfer must not be pruned while the user is deciding"
        );
    }

    #[tokio::test]
    async fn test_approval_before_confirm_is_visible() {
        let session_id = "test-session-early-accept";
        approve_transfer(session_id).await;

        assert!(
            is_transfer_approved(session_id).await,
            "approval must survive until the confirm handler consumes it"
        );

        register_approval_watch(session_id).await;

        clear_approved(session_id).await;
        assert!(
            !is_transfer_approved(session_id).await,
            "approval marker should be cleared after the confirm handshake"
        );
    }
}