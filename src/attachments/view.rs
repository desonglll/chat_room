//! The client's view of a stored attachment. Its URLs are capability URLs: the download and,
//! for raster images, the TG-1302 thumbnail share one access key, so they are built together
//! here instead of at every row-to-payload conversion.

use axum::{
    body::Body,
    http::{
        header::{CACHE_CONTROL, LOCATION},
        HeaderValue, Response, StatusCode,
    },
};
use uuid::Uuid;

use crate::models::Attachment;

/// Build a `302 Found` redirect to a short-lived presigned OSS URL with bounded
/// private caching so Range requests (e.g. video scrubbing) do not thrash the DB
/// while post-recall revocation remains bounded.
pub(crate) fn presigned_redirect_response(url: String, cache_secs: u64) -> Response<Body> {
    let mut response = Response::new(Body::empty());
    *response.status_mut() = StatusCode::FOUND;
    let headers = response.headers_mut();
    if let Ok(location) = HeaderValue::from_str(&url) {
        headers.insert(LOCATION, location);
    }
    let cc = if cache_secs == 0 {
        HeaderValue::from_static("private, no-store")
    } else {
        HeaderValue::from_str(&format!("private, max-age={cache_secs}"))
            .unwrap_or_else(|_| HeaderValue::from_static("private, max-age=300"))
    };
    headers.insert(CACHE_CONTROL, cc);
    headers.insert(
        "x-content-type-options",
        HeaderValue::from_static("nosniff"),
    );
    response
}

pub(crate) struct AttachmentRow {
    pub id: Uuid,
    pub access_key: Uuid,
    pub file_name: String,
    pub mime_type: String,
    pub size_bytes: i64,
    pub is_sensitive: bool,
}

impl AttachmentRow {
    pub(crate) fn into_attachment(self) -> Attachment {
        let Self {
            id,
            access_key,
            file_name,
            mime_type,
            size_bytes,
            is_sensitive,
        } = self;
        Attachment {
            id,
            thumbnail_url: super::thumbnails::thumbnail_url(id, &mime_type, access_key),
            download_url: format!("/api/attachments/{id}?key={access_key}"),
            file_name,
            mime_type,
            size_bytes,
            is_sensitive,
        }
    }
}
