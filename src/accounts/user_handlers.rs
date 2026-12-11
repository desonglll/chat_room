//! Registration, login, and session endpoints.

use axum::{
    extract::{ConnectInfo, Path, State},
    http::{HeaderMap, StatusCode},
    response::{IntoResponse, Response},
    Json,
};
use std::net::SocketAddr;

use crate::models::{
    AuthRequest, ChangePasswordRequest, DeleteAccountRequest, UpdateProfileRequest, User,
    VerifyPasswordRequest,
};
use crate::security::AuthAction;
use crate::state::SharedState;

pub(crate) use super::credentials::{
    avatar_session_cookie_header, bearer_token, optional_avatar_viewer_token, optional_bearer_token,
};
use super::{
    auth_limits::require_auth_capacity,
    credentials::{
        hash_password, normalize_credentials, password_matches, MAX_PASSWORD_CHARS,
        MIN_PASSWORD_CHARS,
    },
    sessions::SessionMetadata,
};

const MAX_DISPLAY_NAME_CHARS: usize = 48;
const MAX_SIGNATURE_CHARS: usize = 160;
const MAX_HOMEPAGE_CHARS: usize = 240;

/// Authenticate an account and issue a new login session.
#[utoipa::path(
    post,
    path = "/api/users/login",
    request_body = AuthRequest,
    responses(
        (status = 200, description = "Login succeeded", body = crate::models::AuthSession),
        (status = 400, description = "Invalid username or password format"),
        (status = 401, description = "Incorrect username or password"),
        (status = 428, description = "Password accepted; the account requires its 2FA password (TG-506)", body = super::two_factor::TwoFactorChallenge),
        (status = 429, description = "Too many login attempts")
    )
)]
pub async fn login(
    State(state): State<SharedState>,
    peer: Option<ConnectInfo<SocketAddr>>,
    headers: HeaderMap,
    Json(request): Json<AuthRequest>,
) -> Result<Response, StatusCode> {
    let (username, password) = normalize_credentials(request.username, request.password)?;
    require_auth_capacity(&state, &headers, peer, AuthAction::Login, &username).await?;
    let Some((user, password_hash)) = state.user_credentials(&username).await.map_err(|error| {
        tracing::error!("load login credentials failed: {}", error);
        StatusCode::INTERNAL_SERVER_ERROR
    })?
    else {
        hash_password(password).await?;
        return Err(StatusCode::UNAUTHORIZED);
    };
    if !password_matches(password, password_hash).await {
        return Err(StatusCode::UNAUTHORIZED);
    }
    // TG-506: an account with 2FA gets a pending token (428), never a session, here.
    if let Some(challenge) = super::two_factor::challenge_response(&state, &user).await? {
        return Ok(challenge);
    }
    let metadata = SessionMetadata::from_request(&headers, peer, state.trust_proxy_headers());
    state
        .create_session_with_metadata(user, metadata)
        .await
        .map(|session| {
            let cookie = avatar_session_cookie_header(session.token);
            let mut resp = Json(session).into_response();
            if let Some(value) = cookie {
                resp.headers_mut()
                    .append(axum::http::header::SET_COOKIE, value);
            }
            resp
        })
        .map_err(|error| {
            tracing::error!("create login session failed: {}", error);
            StatusCode::INTERNAL_SERVER_ERROR
        })
}

/// Return the account represented by the bearer session token.
#[utoipa::path(
    get,
    path = "/api/users/me",
    responses(
        (status = 200, description = "Current account", body = User),
        (status = 401, description = "Missing or expired session")
    )
)]
pub async fn me(
    State(state): State<SharedState>,
    headers: HeaderMap,
) -> Result<Response, StatusCode> {
    let token = bearer_token(&headers)?;
    let user = state
        .session_user(token)
        .await
        .map_err(|error| {
            tracing::error!("load current session failed: {}", error);
            StatusCode::INTERNAL_SERVER_ERROR
        })?
        .ok_or(StatusCode::UNAUTHORIZED)?;
    let mut resp = Json(user).into_response();
    if let Some(value) = avatar_session_cookie_header(token) {
        resp.headers_mut()
            .append(axum::http::header::SET_COOKIE, value);
    }
    Ok(resp)
}

/// Return another account's public profile (for the message/member "view profile" card).
#[utoipa::path(
    get,
    path = "/api/users/{id}",
    responses(
        (status = 200, description = "Public profile", body = User),
        (status = 401, description = "Missing or expired session"),
        (status = 404, description = "User not found")
    )
)]
pub async fn get_user(
    State(state): State<SharedState>,
    headers: HeaderMap,
    Path(user_id): Path<uuid::Uuid>,
) -> Result<Json<User>, StatusCode> {
    let token = bearer_token(&headers)?;
    let viewer = state
        .session_user(token)
        .await
        .map_err(|error| {
            tracing::error!("validate session for public profile failed: {error}");
            StatusCode::INTERNAL_SERVER_ERROR
        })?
        .ok_or(StatusCode::UNAUTHORIZED)?;
    let mut user = state
        .user_by_id(user_id)
        .await
        .map_err(|error| {
            tracing::error!("load user profile failed: {}", error);
            StatusCode::INTERNAL_SERVER_ERROR
        })?
        .ok_or(StatusCode::NOT_FOUND)?;
    if user.avatar_emoji.starts_with("/api/")
        && !state
            .profile_photo_visible(user.id, Some(viewer.id))
            .await
            .unwrap_or(false)
    {
        user.avatar_emoji.clear();
    }
    Ok(Json(user))
}

/// Update editable fields on the current account.
#[utoipa::path(
    patch,
    path = "/api/users/me",
    request_body = UpdateProfileRequest,
    responses(
        (status = 200, description = "Profile updated", body = User),
        (status = 400, description = "Invalid profile value"),
        (status = 401, description = "Missing or expired session")
    )
)]
pub async fn update_me(
    State(state): State<SharedState>,
    headers: HeaderMap,
    Json(request): Json<UpdateProfileRequest>,
) -> Result<Json<User>, StatusCode> {
    let replaces_image = request
        .avatar_emoji
        .as_ref()
        .is_some_and(|avatar| !avatar.trim().starts_with("/api/users/"));
    let token = bearer_token(&headers)?;
    let current = state
        .session_user(token)
        .await
        .map_err(|error| {
            tracing::error!("load current session for profile update failed: {}", error);
            StatusCode::INTERNAL_SERVER_ERROR
        })?
        .ok_or(StatusCode::UNAUTHORIZED)?;
    let avatar_emoji = request
        .avatar_emoji
        .as_deref()
        .unwrap_or(&current.avatar_emoji)
        .trim();
    let valid_avatar = avatar_emoji == current.avatar_emoji
        || (avatar_emoji.chars().count() <= 8 && !avatar_emoji.chars().any(char::is_control));
    if !valid_avatar {
        return Err(StatusCode::BAD_REQUEST);
    }
    let display_name = request
        .display_name
        .as_deref()
        .unwrap_or(&current.display_name)
        .trim();
    let signature = request
        .signature
        .as_deref()
        .unwrap_or(&current.signature)
        .trim();
    let homepage = request
        .homepage
        .as_deref()
        .unwrap_or(&current.homepage)
        .trim();
    let valid_homepage =
        homepage.is_empty() || homepage.starts_with("https://") || homepage.starts_with("http://");
    if display_name.chars().count() > MAX_DISPLAY_NAME_CHARS
        || display_name.chars().any(char::is_control)
        || signature.chars().count() > MAX_SIGNATURE_CHARS
        || signature.chars().any(char::is_control)
        || homepage.chars().count() > MAX_HOMEPAGE_CHARS
        || homepage.chars().any(char::is_control)
        || !valid_homepage
    {
        return Err(StatusCode::BAD_REQUEST);
    }
    let updated = state
        .update_user_profile(current.id, avatar_emoji, display_name, signature, homepage)
        .await
        .map_err(|error| {
            tracing::error!("update user avatar failed: {}", error);
            StatusCode::INTERNAL_SERVER_ERROR
        })?
        .ok_or(StatusCode::UNAUTHORIZED)?;
    if replaces_image {
        if let Some(storage_key) =
            state
                .delete_user_avatar_file(current.id)
                .await
                .map_err(|error| {
                    tracing::error!("remove avatar metadata failed: {error}");
                    StatusCode::INTERNAL_SERVER_ERROR
                })?
        {
            if let Err(error) = state.attachment_store().remove(&storage_key).await {
                tracing::warn!("remove avatar file failed: {error:#}");
            }
        }
    }
    state.publish_member_profile(&updated).await;
    Ok(Json(updated))
}

pub async fn change_password(
    State(state): State<SharedState>,
    headers: HeaderMap,
    Json(request): Json<ChangePasswordRequest>,
) -> Result<StatusCode, StatusCode> {
    let token = bearer_token(&headers)?;
    let current = state
        .session_user(token)
        .await
        .map_err(|_| StatusCode::INTERNAL_SERVER_ERROR)?
        .ok_or(StatusCode::UNAUTHORIZED)?;
    let new_length = request.new_password.chars().count();
    if !(MIN_PASSWORD_CHARS..=MAX_PASSWORD_CHARS).contains(&new_length) {
        return Err(StatusCode::BAD_REQUEST);
    }
    let Some((_, password_hash)) = state
        .user_credentials(&current.username)
        .await
        .map_err(|_| StatusCode::INTERNAL_SERVER_ERROR)?
    else {
        return Err(StatusCode::UNAUTHORIZED);
    };
    if !password_matches(request.current_password, password_hash).await {
        return Err(StatusCode::UNAUTHORIZED);
    }
    let password_hash = hash_password(request.new_password).await?;
    state
        .update_user_password(current.id, &password_hash, token)
        .await
        .map_err(|error| {
            tracing::error!("change account password failed: {error}");
            StatusCode::INTERNAL_SERVER_ERROR
        })?;
    Ok(StatusCode::NO_CONTENT)
}

/// Verify the current account password without issuing another login session.
#[utoipa::path(
    post,
    path = "/api/users/me/verify-password",
    request_body = VerifyPasswordRequest,
    responses(
        (status = 204, description = "Password verified"),
        (status = 400, description = "Invalid password format"),
        (status = 401, description = "Incorrect password or expired session"),
        (status = 429, description = "Too many password verification attempts")
    )
)]
pub async fn verify_password(
    State(state): State<SharedState>,
    peer: Option<ConnectInfo<SocketAddr>>,
    headers: HeaderMap,
    Json(request): Json<VerifyPasswordRequest>,
) -> Result<StatusCode, StatusCode> {
    if request.current_password.chars().count() > MAX_PASSWORD_CHARS {
        return Err(StatusCode::BAD_REQUEST);
    }
    let token = bearer_token(&headers)?;
    let current = state
        .session_user(token)
        .await
        .map_err(|_| StatusCode::INTERNAL_SERVER_ERROR)?
        .ok_or(StatusCode::UNAUTHORIZED)?;
    require_auth_capacity(
        &state,
        &headers,
        peer,
        AuthAction::VerifyPassword,
        &current.id.to_string(),
    )
    .await?;
    let Some((_, password_hash)) = state
        .user_credentials(&current.username)
        .await
        .map_err(|_| StatusCode::INTERNAL_SERVER_ERROR)?
    else {
        return Err(StatusCode::UNAUTHORIZED);
    };
    if !password_matches(request.current_password, password_hash).await {
        return Err(StatusCode::UNAUTHORIZED);
    }
    Ok(StatusCode::NO_CONTENT)
}

#[utoipa::path(
    delete,
    path = "/api/users/me",
    request_body = DeleteAccountRequest,
    responses(
        (status = 204, description = "Account deleted"),
        (status = 401, description = "Incorrect password or expired session"),
        (status = 409, description = "System administrators must have their role revoked first")
    )
)]
pub async fn delete_account(
    State(state): State<SharedState>,
    headers: HeaderMap,
    Json(request): Json<DeleteAccountRequest>,
) -> Result<StatusCode, StatusCode> {
    let token = bearer_token(&headers)?;
    let current = state
        .session_user(token)
        .await
        .map_err(|_| StatusCode::INTERNAL_SERVER_ERROR)?
        .ok_or(StatusCode::UNAUTHORIZED)?;
    let Some((_, password_hash)) = state
        .user_credentials(&current.username)
        .await
        .map_err(|_| StatusCode::INTERNAL_SERVER_ERROR)?
    else {
        return Err(StatusCode::UNAUTHORIZED);
    };
    if !password_matches(request.current_password, password_hash).await {
        return Err(StatusCode::UNAUTHORIZED);
    }
    if state.is_system_admin(current.id).await.map_err(|error| {
        tracing::error!("check administrator before account deletion failed: {error}");
        StatusCode::INTERNAL_SERVER_ERROR
    })? {
        return Err(StatusCode::CONFLICT);
    }

    for chat in state.list_chats(None).await {
        if chat.creator_user_id == Some(current.id) {
            state
                .delete_chat(chat.id, &chat.password_hash)
                .await
                .map_err(|_| StatusCode::INTERNAL_SERVER_ERROR)?;
        }
    }
    let avatar = state.avatar_file(current.id).await.map_err(|error| {
        tracing::error!("load avatar before account deletion failed: {error}");
        StatusCode::INTERNAL_SERVER_ERROR
    })?;
    let favorite_attachment_ids =
        state
            .favorite_attachment_ids(current.id)
            .await
            .map_err(|error| {
                tracing::error!(
                    "load favorite attachments before account deletion failed: {error}"
                );
                StatusCode::INTERNAL_SERVER_ERROR
            })?;
    let direct_room_ids = state.delete_user(current.id).await.map_err(|error| {
        tracing::error!("delete account failed: {error}");
        StatusCode::INTERNAL_SERVER_ERROR
    })?;
    if let Some(avatar) = avatar {
        if let Err(error) = state.attachment_store().remove(&avatar.storage_key).await {
            tracing::warn!("remove deleted account avatar failed: {error:#}");
        }
    }
    for attachment_id in favorite_attachment_ids {
        if let Err(error) = state
            .recompute_attachment_orphan_status(attachment_id)
            .await
        {
            tracing::warn!(%attachment_id, "recompute deleted favorite attachment failed: {error}");
        }
    }
    for room_id in direct_room_ids {
        state
            .remove_cached_chat(room_id, "direct conversation closed")
            .await;
    }
    Ok(StatusCode::NO_CONTENT)
}

/// Revoke the current bearer session.
#[utoipa::path(
    post,
    path = "/api/users/logout",
    responses(
        (status = 204, description = "Session revoked"),
        (status = 401, description = "Missing or expired session")
    )
)]
pub async fn logout(
    State(state): State<SharedState>,
    headers: HeaderMap,
) -> Result<StatusCode, StatusCode> {
    let token = bearer_token(&headers)?;
    state
        .delete_session(token)
        .await
        .map_err(|error| {
            tracing::error!("delete session failed: {}", error);
            StatusCode::INTERNAL_SERVER_ERROR
        })?
        .then_some(StatusCode::NO_CONTENT)
        .ok_or(StatusCode::UNAUTHORIZED)
}
