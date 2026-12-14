use chrono::{DateTime, Utc};
use serde::{Deserialize, Serialize};
use utoipa::ToSchema;
use uuid::Uuid;

#[derive(Clone, Copy, Debug, Default, Deserialize, Eq, PartialEq, Serialize, ToSchema)]
#[serde(rename_all = "snake_case")]
pub enum PushTransport {
    #[default]
    WebPush,
    Fcm,
    Apns,
}

impl PushTransport {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::WebPush => "web_push",
            Self::Fcm => "fcm",
            Self::Apns => "apns",
        }
    }

    pub fn from_db(value: &str) -> Self {
        match value {
            "fcm" => Self::Fcm,
            "apns" => Self::Apns,
            _ => Self::WebPush,
        }
    }

    pub fn canonical_endpoint(self, token: &str) -> String {
        match self {
            Self::Fcm => format!("fcm:{token}"),
            Self::Apns => format!("apns:{token}"),
            Self::WebPush => token.to_owned(),
        }
    }

    pub fn strip_prefix(self, endpoint: &str) -> &str {
        match self {
            Self::Fcm => endpoint.strip_prefix("fcm:").unwrap_or(endpoint),
            Self::Apns => endpoint.strip_prefix("apns:").unwrap_or(endpoint),
            Self::WebPush => endpoint,
        }
    }
}

#[derive(Debug, Deserialize, ToSchema)]
pub struct SaveNativePushSubscriptionRequest {
    pub transport: PushTransport,
    pub token: String,
    #[serde(default)]
    pub platform: Option<String>,
    #[serde(default)]
    pub detail_level: Option<PushDetailLevel>,
}

#[derive(Debug, Deserialize, ToSchema)]
pub struct UpdateNativePushSubscriptionRequest {
    pub transport: PushTransport,
    pub token: String,
    pub detail_level: PushDetailLevel,
}

#[derive(Debug, Deserialize, ToSchema)]
pub struct NativePushTokenRequest {
    pub transport: PushTransport,
    pub token: String,
}

#[derive(Clone, Copy, Debug, Default, Deserialize, Eq, PartialEq, Serialize, ToSchema)]
#[serde(rename_all = "snake_case")]
pub enum PushDetailLevel {
    #[default]
    Full,
    SenderOnly,
    Minimal,
}

impl PushDetailLevel {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Full => "full",
            Self::SenderOnly => "sender_only",
            Self::Minimal => "minimal",
        }
    }

    pub fn from_db(value: &str) -> Self {
        match value {
            "full" => Self::Full,
            "sender_only" => Self::SenderOnly,
            _ => Self::Minimal,
        }
    }

    pub fn shows_details(self) -> bool {
        self == Self::Full
    }
}

#[derive(Debug, Deserialize, ToSchema)]
pub struct SavePushSubscriptionRequest {
    pub endpoint: String,
    pub keys: PushSubscriptionKeys,
    #[serde(default)]
    pub show_details: bool,
    #[serde(default)]
    pub detail_level: Option<PushDetailLevel>,
}

impl SavePushSubscriptionRequest {
    pub fn resolved_detail_level(&self) -> PushDetailLevel {
        self.detail_level.unwrap_or(if self.show_details {
            PushDetailLevel::Full
        } else {
            PushDetailLevel::Minimal
        })
    }
}

#[derive(Debug, Deserialize, ToSchema)]
pub struct UpdatePushSubscriptionRequest {
    pub endpoint: String,
    pub detail_level: PushDetailLevel,
}

#[derive(Debug, Deserialize, ToSchema)]
pub struct InspectPushSubscriptionRequest {
    pub endpoint: String,
}

#[derive(Debug, Serialize, ToSchema)]
pub struct PushSubscriptionStatus {
    pub subscribed: bool,
    pub detail_level: Option<PushDetailLevel>,
}

#[derive(Debug, Deserialize, Default, ToSchema)]
pub struct TestPushRequest {
    #[serde(default)]
    pub endpoint: Option<String>,
}

#[derive(Debug, Serialize, ToSchema)]
pub struct TestPushResponse {
    pub sent: usize,
    pub failed: usize,
    pub expired: usize,
}

#[derive(Debug, Deserialize, ToSchema)]
pub struct PushSubscriptionKeys {
    pub p256dh: String,
    pub auth: String,
}

#[derive(Debug, Deserialize, ToSchema)]
pub struct DeletePushSubscriptionRequest {
    pub endpoint: String,
}

#[derive(Debug, Serialize, sqlx::FromRow, ToSchema)]
pub struct PushSubscriptionView {
    pub id: String,
    pub show_details: bool,
    pub detail_level: String,
    pub created_at: DateTime<Utc>,
    pub updated_at: DateTime<Utc>,
}

#[derive(Clone, Debug, sqlx::FromRow)]
pub(crate) struct ClaimedPushJob {
    pub id: String,
    pub notification_id: String,
    pub subscription_id: String,
    pub recipient_id: Uuid,
    pub transport: String,
    pub endpoint: String,
    pub p256dh: String,
    pub auth: String,
    pub detail_level: String,
    pub attempts: i32,
}

#[derive(Clone, Debug, sqlx::FromRow)]
pub(crate) struct ClaimedMessagePushJob {
    pub id: String,
    pub message_id: Uuid,
    pub subscription_id: String,
    pub recipient_id: Uuid,
    pub transport: String,
    pub endpoint: String,
    pub p256dh: String,
    pub auth: String,
    pub detail_level: String,
    pub attempts: i32,
}

impl ClaimedMessagePushJob {
    pub fn as_delivery_target(&self) -> ClaimedPushJob {
        ClaimedPushJob {
            id: self.id.clone(),
            notification_id: self.message_id.to_string(),
            subscription_id: self.subscription_id.clone(),
            recipient_id: self.recipient_id,
            transport: self.transport.clone(),
            endpoint: self.endpoint.clone(),
            p256dh: self.p256dh.clone(),
            auth: self.auth.clone(),
            detail_level: self.detail_level.clone(),
            attempts: self.attempts,
        }
    }
}

#[derive(Clone, Debug, sqlx::FromRow)]
pub(crate) struct MessagePushContext {
    pub message_id: Uuid,
    pub room_id: Uuid,
    pub chat_title: String,
    pub is_direct: bool,
    pub sender_label: String,
    pub content: String,
    pub attachment_file_name: Option<String>,
}

#[derive(Clone, Debug, Eq, PartialEq, Serialize)]
pub(crate) struct PushPayload {
    pub title: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub body: Option<String>,
    pub url: String,
    pub tag: String,
    /// TG-508: the chat's sound is «none» — the service worker shows it silently.
    #[serde(skip_serializing_if = "std::ops::Not::not")]
    pub silent: bool,
}
