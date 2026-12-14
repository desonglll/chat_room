use std::sync::Arc;

use axum::{
    routing::{get, post},
    Router,
};

use crate::state::AppState;

pub mod config;
pub mod delivery;
pub mod handlers;
mod fcm_sender;
mod jwt;
mod message_jobs;
mod models;
pub mod native_handlers;
mod native_sender;
mod payload;
mod sender;
mod store;

pub use config::{ApnsPushConfig, FcmPushConfig, WebPushConfig};
pub use models::{
    DeletePushSubscriptionRequest, PushDetailLevel, PushSubscriptionKeys, PushSubscriptionView,
    PushTransport, SavePushSubscriptionRequest,
};

pub(crate) use sender::ProductionPushSender;

pub(crate) fn routes() -> Router<Arc<AppState>> {
    Router::new()
        .route("/api/push/config", get(handlers::public_config))
        .route(
            "/api/push/subscriptions",
            post(handlers::save_subscription)
                .patch(handlers::update_subscription)
                .delete(handlers::delete_subscription),
        )
        .route(
            "/api/push/subscriptions/inspect",
            post(handlers::inspect_subscription),
        )
        .route(
            "/api/push/native/subscriptions",
            post(native_handlers::save_native_subscription)
                .patch(native_handlers::update_native_subscription)
                .delete(native_handlers::delete_native_subscription),
        )
        .route(
            "/api/push/native/subscriptions/inspect",
            post(native_handlers::inspect_native_subscription),
        )
        .route("/api/push/test", post(handlers::send_test_push))
}
