use axum::{
    routing::{delete, get, post, put},
    Router,
};

use crate::{ai, ai_governance, audit, state::SharedState};

pub(crate) mod access;
pub mod ai_models;
mod backup_export;
mod backup_http;
mod backup_restore;
mod backup_transfer;
pub mod backups;
pub mod chats;
pub mod indexes;
pub mod metrics;
pub mod services;
pub mod system_admins;
pub mod system_lock;
pub mod telemetry;
pub mod users;

pub fn routes() -> Router<SharedState> {
    Router::new()
        .route("/api/admin/overview", get(metrics::overview))
        .route(
            "/api/admin/platform-telemetry",
            get(telemetry::platform_telemetry),
        )
        .route("/api/admin/users", get(users::list_users))
        .route("/api/admin/users/:user_id/status", put(users::update_user_status))
        .route(
            "/api/admin/users/:user_id/sessions",
            delete(users::revoke_user_sessions),
        )
        .route("/api/admin/chats", get(chats::list_chats))
        .route("/api/admin/chats/:chat_id", delete(chats::soft_delete_chat))
        .route("/api/admin/chats/:chat_id/restore", post(chats::restore_chat))
        .route("/api/admin/access", get(access::access))
        .route("/api/admin/system-admins", get(system_admins::list))
        .route(
            "/api/admin/system-admins/:user_id",
            put(system_admins::grant).delete(system_admins::revoke),
        )
        .route(
            "/api/admin/registration-invites",
            get(users::list_invites).post(system_admins::create_invite),
        )
        .route(
            "/api/admin/registration-invites/:invite_id",
            delete(users::revoke_invite),
        )
        .route("/api/admin/vector/probe", post(services::probe_vector_search))
        .route(
            "/api/admin/ai-gateway",
            get(ai::gateway_handlers::get_gateway).put(ai::gateway_handlers::update_gateway),
        )
        .route(
            "/api/admin/ai-gateway/test",
            post(ai::gateway_handlers::test_gateway),
        )
        .route(
            "/api/admin/ai-gateway/models",
            post(ai::gateway_handlers::fetch_gateway_models),
        )
        .route("/api/admin/ai-models", get(ai_models::list).post(ai_models::create))
        .route(
            "/api/admin/ai-models/:id",
            put(ai_models::update).delete(ai_models::delete),
        )
        .route(
            "/api/admin/ai-governance",
            get(ai_governance::handlers::admin_settings)
                .patch(ai_governance::handlers::update_admin_settings),
        )
        .route("/api/admin/ai-usage", get(ai_governance::handlers::admin_usage))
        .route("/api/admin/maintenance/purge", post(metrics::purge))
        .merge(indexes::routes())
        .merge(backups::routes())
        .merge(audit::routes())
        .route("/api/admin/chat-lock", put(system_lock::update))
        .route(
            "/api/admin/room-locks/:room_id",
            get(system_lock::chat_status).put(system_lock::update_chat),
        )
}
