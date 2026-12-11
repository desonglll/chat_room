//! Persistence boundary for a browser-uploaded OSS object.

use anyhow::Result;
use uuid::Uuid;

use crate::attachment_storage::CompletedUploadPart;
use crate::message_store::MessagePlacement;
use crate::models::{StoredMessage, User};
use crate::state::AppState;

impl AppState {
    #[allow(clippy::too_many_arguments)]
    pub async fn store_direct_attachment_message(
        &self,
        upload_id: Uuid,
        room_id: Uuid,
        sender: &User,
        sender_display_name: &str,
        file_name: String,
        mime_type: String,
        size_bytes: i64,
        is_sensitive: bool,
        content: &str,
        placement: MessagePlacement,
        content_hash: String,
        oss_upload_id: Option<&str>,
        parts: &[CompletedUploadPart],
    ) -> Result<StoredMessage> {
        let _guard = self.content_hash_locks().lock(&content_hash).await;
        let existing_key = self.healthy_storage_key(&content_hash).await?;
        let direct_key = self
            .attachment_store()
            .commit_direct(upload_id, &content_hash, size_bytes, oss_upload_id, parts)
            .await?;
        let (storage_key, owns_direct_object) = match existing_key {
            Some(existing) if existing != direct_key => {
                self.attachment_store().remove(&direct_key).await?;
                (existing, false)
            }
            Some(existing) => (existing, false),
            None => (direct_key, true),
        };
        let result = self
            .finalize_attachment_message(
                room_id,
                sender,
                sender_display_name,
                file_name,
                mime_type,
                size_bytes,
                is_sensitive,
                content,
                placement,
                content_hash,
                storage_key.clone(),
            )
            .await;
        if result.is_err() && owns_direct_object {
            let _ = self.attachment_store().remove(&storage_key).await;
        }
        result
    }
}
