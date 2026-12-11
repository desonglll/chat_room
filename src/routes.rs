//! HTTP and WebSocket route registration.

use std::sync::Arc;

use axum::{
    routing::{get, post, put},
    Router,
};

use crate::{
    account_ws, admin, admin_ai_models, admin_backups, admin_metrics, admin_services,
    admin_system_admins, admin_system_lock, ai, ai_extractions, ai_governance, ai_threads,
    attachment_handlers, attachment_upload_handlers, audit, avatar_handlers, chats, config,
    conversations, favorites, forward_handlers, message_global_search, notifications,
    observability, push_notifications, registration, sessions, social, state::AppState,
    user_handlers, ws,
};

pub(crate) fn api_routes(
    multipart_body_limit: usize,
    chunk_body_limit: usize,
) -> Router<Arc<AppState>> {
    Router::new()
        .merge(observability::routes())
        .merge(crate::stickers::routes())
        .merge(crate::messages::polls::routes())
        .merge(crate::attachments::voice::routes(multipart_body_limit))
        .merge(crate::attachments::video_note::routes(multipart_body_limit))
        .merge(crate::messages::scheduled::routes())
        .merge(crate::messages::albums::routes())
        .merge(chats::routes::canonical(multipart_body_limit))
        .merge(chats::invite_links::routes())
        .route("/api/config", get(config::public_config))
        .route(
            "/api/link-preview",
            get(crate::messages::link_previews::handlers::get_link_preview),
        )
        .route(
            "/api/link-previews/images/:key",
            get(crate::messages::link_previews::images::get_link_preview_image),
        )
        .route(
            "/api/messages/search",
            get(message_global_search::handlers::search_visible_messages),
        )
        .route(
            "/api/ai/threads",
            get(ai_threads::handlers::list_threads).post(ai_threads::handlers::create_thread),
        )
        .route("/api/ai/models", get(ai::model_handlers::list_models))
        .route(
            "/api/ai/threads/:id",
            axum::routing::patch(ai_threads::handlers::update_thread)
                .delete(ai_threads::handlers::delete_thread),
        )
        .route(
            "/api/ai/threads/:id/messages",
            get(ai_threads::handlers::list_messages),
        )
        .route(
            "/api/ai/threads/:id/runs",
            axum::routing::post(ai_threads::runs::create_run),
        )
        .route(
            "/api/ai/threads/:id/catch-up",
            axum::routing::post(ai_threads::catch_up::create_catch_up),
        )
        .route("/api/ai/runs/:id", get(ai_threads::runs::get_run))
        .route(
            "/api/ai/extractions/:id",
            get(ai_extractions::handlers::get),
        )
        .route(
            "/api/ai/extraction-candidates/:id",
            axum::routing::patch(ai_extractions::handlers::update_candidate),
        )
        .route(
            "/api/ai/runs/:id/events",
            get(ai_threads::events::stream_run_events),
        )
        .route(
            "/api/attachments/:id",
            get(attachment_handlers::download_attachment),
        )
        .route(
            "/api/attachments/:id/thumbnail",
            get(crate::attachments::thumbnails::download_thumbnail),
        )
        .route(
            "/api/attachments/uploads/:id/chunks",
            axum::routing::put(attachment_upload_handlers::upload_chunk)
                .layer(axum::extract::DefaultBodyLimit::max(chunk_body_limit)),
        )
        .route(
            "/api/attachments/uploads/:id/complete",
            axum::routing::post(attachment_upload_handlers::complete_upload),
        )
        .route(
            "/api/attachments/uploads/:id",
            axum::routing::delete(attachment_upload_handlers::cancel_upload),
        )
        .route("/api/users/register", post(registration::register))
        .route("/api/users/login", post(user_handlers::login))
        .route(
            "/api/users/me",
            get(user_handlers::me)
                .patch(user_handlers::update_me)
                .delete(user_handlers::delete_account),
        )
        .route(
            "/api/users/me/password",
            put(user_handlers::change_password),
        )
        .merge(sessions::routes())
        .merge(crate::accounts::username::routes())
        .merge(crate::accounts::privacy::routes())
        .merge(crate::accounts::two_factor::routes())
        .merge(crate::accounts::appearance_handlers::routes())
        .route(
            "/api/users/me/avatar",
            axum::routing::post(avatar_handlers::upload_avatar).layer(
                axum::extract::DefaultBodyLimit::max(
                    avatar_handlers::MAX_AVATAR_BYTES + avatar_handlers::MULTIPART_OVERHEAD_BYTES,
                ),
            ),
        )
        .route(
            "/api/users/:id/avatars",
            get(crate::accounts::avatar_history::list_avatars),
        )
        .route(
            "/api/users/:id/avatars/:avatar_id",
            get(crate::accounts::avatar_history::download_history_avatar),
        )
        .route(
            "/api/users/me/avatars/:avatar_id",
            axum::routing::delete(crate::accounts::avatar_history::delete_avatar),
        )
        .route(
            "/api/users/me/avatars/:avatar_id/main",
            axum::routing::put(crate::accounts::avatar_history::set_main),
        )
        .route(
            "/api/users/me/notification-settings",
            get(crate::notifications::exception_handlers::get_settings),
        )
        .route(
            "/api/users/me/notification-settings/defaults/:scope",
            axum::routing::put(crate::notifications::exception_handlers::put_defaults),
        )
        .route(
            "/api/users/me/folders",
            get(crate::chats::folders::list_folders).post(crate::chats::folders::create_folder),
        )
        .route(
            "/api/users/me/folders/order",
            axum::routing::put(crate::chats::folders::reorder_folders),
        )
        .route(
            "/api/users/me/folders/:id",
            axum::routing::put(crate::chats::folders::update_folder)
                .delete(crate::chats::folders::delete_folder),
        )
        .route(
            "/api/users/me/verify-password",
            axum::routing::post(user_handlers::verify_password),
        )
        .route("/api/users/search", get(social::handlers::search_users))
        .route(
            "/api/users/:id/avatar",
            get(avatar_handlers::download_avatar),
        )
        .route("/api/users/:id", get(user_handlers::get_user))
        .route(
            "/api/friend-requests",
            get(social::handlers::list_friend_requests)
                .post(social::handlers::create_friend_request),
        )
        .route(
            "/api/friend-requests/:user_id",
            axum::routing::patch(social::handlers::update_friend_request)
                .delete(social::handlers::cancel_friend_request),
        )
        .route("/api/friends", get(social::handlers::list_friends))
        .route(
            "/api/friends/statuses",
            get(social::status_handlers::friend_statuses),
        )
        .route(
            "/api/friends/:user_id/remark",
            axum::routing::put(social::handlers::update_friend_remark),
        )
        .route(
            "/api/friends/:user_id",
            axum::routing::delete(social::handlers::delete_friend),
        )
        .route("/api/blocks", get(social::handlers::list_blocks))
        .route(
            "/api/blocks/:user_id",
            axum::routing::put(social::handlers::block_user).delete(social::handlers::unblock_user),
        )
        .route(
            "/api/public-usernames/:username/check",
            get(chats::public_handles::check_username),
        )
        .route(
            "/api/public/:username",
            get(chats::public_handles::public_preview),
        )
        .route(
            "/api/public/:username/join",
            axum::routing::post(chats::public_handles::join_public),
        )
        .route(
            "/api/translation",
            get(crate::messages::contacts::translation_availability),
        )
        .route(
            "/api/messages/:id/translate",
            axum::routing::post(crate::messages::contacts::translate_message),
        )
        .route(
            "/api/direct-chats",
            axum::routing::post(chats::private_chat_handlers::start_direct_chat),
        )
        .route(
            "/api/conversations",
            get(conversations::handlers::list_conversations),
        )
        .route(
            "/api/conversations/:room_id/alias",
            axum::routing::put(conversations::handlers::update_conversation_alias),
        )
        .route(
            "/api/conversations/:room_id/preferences",
            get(conversations::handlers::get_conversation_preferences)
                .patch(conversations::handlers::update_conversation_preferences),
        )
        .route("/api/notifications", get(notifications::handlers::list))
        .route(
            "/api/notifications/unread-count",
            get(notifications::handlers::unread_count),
        )
        .route(
            "/api/notifications/read-all",
            axum::routing::post(notifications::handlers::mark_all_read),
        )
        .route(
            "/api/notifications/:id/read",
            axum::routing::post(notifications::handlers::mark_read),
        )
        .route(
            "/api/push/config",
            get(push_notifications::handlers::public_config),
        )
        .route(
            "/api/push/subscriptions",
            axum::routing::post(push_notifications::handlers::save_subscription)
                .delete(push_notifications::handlers::delete_subscription),
        )
        .route(
            "/api/messages/forward",
            axum::routing::post(forward_handlers::forward_messages),
        )
        .route(
            "/api/favorites",
            get(favorites::handlers::list_favorites).post(favorites::handlers::create_favorite),
        )
        .route(
            "/api/favorites/messages",
            axum::routing::post(favorites::handlers::favorite_messages),
        )
        .route(
            "/api/favorites/attachments",
            axum::routing::post(favorites::handlers::upload_favorite_attachment)
                .layer(axum::extract::DefaultBodyLimit::max(multipart_body_limit)),
        )
        .route(
            "/api/favorites/:id",
            axum::routing::put(favorites::handlers::update_favorite)
                .delete(favorites::handlers::delete_favorite),
        )
        .route(
            "/api/favorites/:id/collaborators",
            get(favorites::handlers::list_collaborators)
                .post(favorites::handlers::add_collaborator),
        )
        .route(
            "/api/favorites/:id/collaborators/:user_id",
            axum::routing::delete(favorites::handlers::remove_collaborator),
        )
        .route(
            "/api/favorites/:id/forward",
            axum::routing::post(favorites::handlers::forward_favorite),
        )
        .route(
            "/api/users/logout",
            axum::routing::post(user_handlers::logout),
        )
        .route("/api/admin/overview", get(admin_metrics::overview))
        .route("/api/admin/access", get(crate::admin::access::access))
        .route("/api/admin/system-admins", get(admin_system_admins::list))
        .route(
            "/api/admin/system-admins/:user_id",
            axum::routing::put(admin_system_admins::grant).delete(admin_system_admins::revoke),
        )
        .route(
            "/api/admin/registration-invites",
            axum::routing::post(admin_system_admins::create_invite),
        )
        .route(
            "/api/admin/vector/probe",
            axum::routing::post(admin_services::probe_vector_search),
        )
        .route(
            "/api/admin/ai-models",
            get(admin_ai_models::list).post(admin_ai_models::create),
        )
        .route(
            "/api/admin/ai-models/:id",
            axum::routing::put(admin_ai_models::update).delete(admin_ai_models::delete),
        )
        .route(
            "/api/admin/ai-governance",
            get(ai_governance::handlers::admin_settings)
                .patch(ai_governance::handlers::update_admin_settings),
        )
        .route(
            "/api/admin/ai-usage",
            get(ai_governance::handlers::admin_usage),
        )
        .route(
            "/api/admin/maintenance/purge",
            axum::routing::post(admin_metrics::purge),
        )
        .merge(admin::indexes::routes())
        .merge(admin_backups::routes())
        .merge(audit::routes())
        .route(
            "/api/admin/chat-lock",
            axum::routing::put(admin_system_lock::update),
        )
        .route(
            "/api/admin/room-locks/:room_id",
            get(admin_system_lock::chat_status).put(admin_system_lock::update_chat),
        )
        .route("/ws/account", get(account_ws::account_ws_handler))
        .route("/ws/:room_id", get(ws::ws_handler))
}
