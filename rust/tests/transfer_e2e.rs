use igris_filetransfer::client::TransferClient;
use igris_filetransfer::models::{Device, DeviceIdentity};
use igris_filetransfer::progress::create_progress_tracker;
use igris_filetransfer::server::{start_server, ServerConfig};
use igris_filetransfer::{approve_transfer, get_pending_transfers};

#[tokio::test]
async fn full_transfer_round_trip() {
    let tmp = tempfile::tempdir().unwrap();
    let download_dir = tmp.path().join("downloads");
    let cert_dir = tmp.path().join("certs");
    tokio::fs::create_dir_all(&download_dir).await.unwrap();

    let source = tmp.path().join("payload.txt");
    let content = b"hello igris file transfer over the wire";
    tokio::fs::write(&source, content).await.unwrap();

    let identity = DeviceIdentity {
        device_id: "test-device-ffi".into(),
        alias: "test-phone".into(),
        device_model: "android".into(),
    };

    let server = start_server(ServerConfig {
        identity: identity.clone(),
        download_dir: download_dir.clone(),
        cert_dir,
    })
    .await
    .expect("server should start");

    let tracker = create_progress_tracker();
    let client = TransferClient::new(identity.clone(), tracker).expect("client should build");

    let target = Device::new_mobile(
        &DeviceIdentity {
            device_id: "peer".into(),
            alias: "peer".into(),
            device_model: "desktop".into(),
        },
        "127.0.0.1".into(),
        53318,
    );

    let send = {
        let source = source.clone();
        tokio::spawn(async move {
            client
                .send_files(&target, &[(source, "payload.txt".to_string())], None, None)
                .await
        })
    };

    // Approve the pending transfer as soon as it appears
    let deadline = std::time::Instant::now() + std::time::Duration::from_secs(60);
    let approved_session = loop {
        let pending = get_pending_transfers().await;
        if let Some(t) = pending
            .iter()
            .find(|t| t.sender_name == "test-phone" && t.file_count == 1)
        {
            let session = t.session_id.clone();
            approve_transfer(&session).await;
            break session;
        }
        if std::time::Instant::now() > deadline {
            panic!("pending transfer never appeared");
        }
        tokio::time::sleep(std::time::Duration::from_millis(50)).await;
    };

    let result = send.await.expect("send task panicked");
    assert!(result.is_ok(), "send_files failed: {:?}", result.err());

    let saved = download_dir.join("payload.txt");
    let saved_bytes = tokio::fs::read(&saved).await.expect("file should be saved");
    assert_eq!(saved_bytes, content, "received file content must match");

    // Server side progress tracker saw the transfer complete
    let tracker = igris_filetransfer::get_progress_tracker();
    let guard = tracker.read().await;
    let progress = guard
        .get(&approved_session)
        .expect("progress entry should exist for session");
    assert!(
        progress.files[0].bytes_sent == content.len() as u64,
        "server-side progress must reach the full size"
    );
    drop(guard);

    drop(server);
}