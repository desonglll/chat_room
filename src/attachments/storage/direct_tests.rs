use std::time::Duration;

use opendal::{services, Operator};
use sha2::{Digest, Sha256};

use super::*;

async fn direct_store() -> (AttachmentStore, Operator) {
    let root = super::super::test_directory();
    let staging = root.join(".staging");
    tokio::fs::create_dir_all(&staging).await.unwrap();
    let remote_root = super::super::test_directory();
    tokio::fs::create_dir_all(&remote_root).await.unwrap();
    let operator =
        Operator::new(services::Fs::default().root(remote_root.to_str().expect("UTF-8 test path")))
            .unwrap();
    let store = AttachmentStore {
        root,
        staging,
        abandoned_upload_age: Duration::from_secs(3600),
        oss: Some(operator.clone()),
        oss_signer: Some(
            super::super::oss_v4::OssV4Signer::from_config(&crate::config::OssConfig {
                endpoint: "https://oss-cn-shanghai.aliyuncs.com".into(),
                bucket: "test-attachments".into(),
                ..Default::default()
            })
            .unwrap(),
        ),
        http_client: reqwest::Client::new(),
        local_mirror_enabled: true,
        direct_upload_expiry: Some(Duration::from_secs(900)),
        direct_download_expiry: None,
        download_redirect_cache_secs: 300,
        multipart_threshold_bytes: 32 * 1024 * 1024,
        multipart_part_size_bytes: 8 * 1024 * 1024,
        oss_operation_timeout: Duration::from_secs(5),
    };
    (store, operator)
}

#[tokio::test]
async fn direct_object_is_hashed_before_local_publication() {
    let (store, remote) = direct_store().await;
    let upload_id = Uuid::new_v4();
    let bytes = b"verified direct object";
    let storage_key = temp_upload_key(upload_id);
    remote
        .write(&object_key(&storage_key), bytes.to_vec())
        .await
        .unwrap();
    let hash = hex::encode(Sha256::digest(bytes));
    let committed = store
        .commit_direct(upload_id, &hash, bytes.len() as i64, None, &[])
        .await
        .unwrap();
    assert_eq!(committed, blob_key(&hash));
    assert_eq!(
        tokio::fs::read(store.path(&committed)).await.unwrap(),
        bytes
    );
    assert!(remote.exists(&object_key(&committed)).await.unwrap());
    assert!(!remote.exists(&object_key(&storage_key)).await.unwrap());
}

#[tokio::test]
async fn direct_object_with_false_hash_is_deleted() {
    let (store, remote) = direct_store().await;
    let upload_id = Uuid::new_v4();
    let storage_key = temp_upload_key(upload_id);
    remote
        .write(&object_key(&storage_key), b"tampered".to_vec())
        .await
        .unwrap();
    assert!(store
        .commit_direct(upload_id, &"0".repeat(64), 8, None, &[])
        .await
        .is_err());
    assert!(!remote.exists(&object_key(&storage_key)).await.unwrap());
    assert!(!remote
        .exists(&object_key(&blob_key(&"0".repeat(64))))
        .await
        .unwrap());
}
