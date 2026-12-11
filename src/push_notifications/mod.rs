use std::sync::Arc;

use axum::{
    routing::{get, post},
    Router,
};

use crate::state::AppState;

pub mod config;
pub mod delivery;
pub mod handlers;
mod message_jobs;
mod models;
mod payload;
mod sender;
mod store;

pub use config::WebPushConfig;
pub use models::{
    DeletePushSubscriptionRequest, PushDetailLevel, PushSubscriptionKeys, PushSubscriptionView,
    SavePushSubscriptionRequest,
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
        .route("/api/push/test", post(handlers::send_test_push))
}
