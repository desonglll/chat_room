//! Integration tests for group emergency lock:
//! admin 1-click lock, strictly owner-only unlock, and full anti-leak redaction.

use std::sync::Arc;

use axum::http::StatusCode;
use chat_room::{build_app, config::AppConfig, state::AppState};
use futures_util::{SinkExt, StreamExt};
use serde_json::{json, Value};
use tokio::net::TcpListener;
use tokio_tungstenite::{connect_async, tungstenite::Message};
use uuid::Uuid;

struct TestServer {
    base: String,
    task: tokio::task::JoinHandle<()>,
}

impl Drop for TestServer {
    fn drop(&mut self) {
        self.task.abort();
    }
}

async fn start_server() -> TestServer {
    let state = Arc::new(
        AppState::new_with_config(&AppConfig::default())
            .await
            .unwrap(),
    );
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    let task = tokio::spawn(async move {
        axum::serve(listener, build_app(state)).await.unwrap();
    });
    TestServer {
        base: format!("http://{addr}"),
        task,
    }
}

async fn register(client: &reqwest::Client, base: &str, username: &str) -> (String, Uuid) {
    let body: Value = client
        .post(format!("{base}/api/users/register"))
        .json(&json!({ "username": username, "password": "password123" }))
        .send()
        .await
        .unwrap()
        .json()
        .await
        .unwrap();
    (
        body["token"].as_str().unwrap().to_owned(),
        body["user"]["id"].as_str().unwrap().parse().unwrap(),
    )
}

async fn connect_ws(
    base: &str,
    room_id: Uuid,
    token: &str,
) -> (
    tokio_tungstenite::WebSocketStream<tokio_tungstenite::MaybeTlsStream<tokio::net::TcpStream>>,
    Value,
) {
    let ws_url = format!("{}/ws/{room_id}", base.replace("http://", "ws://"));
    let (mut socket, _) = connect_async(ws_url).await.unwrap();
    socket
        .send(Message::Text(
            json!({ "type": "join", "token": token }).to_string(),
        ))
        .await
        .unwrap();
    let frame = socket.next().await.unwrap().unwrap().into_text().unwrap();
    (socket, serde_json::from_str(&frame).unwrap())
}

#[tokio::test]
async fn group_admin_locks_with_full_redaction_and_only_owner_can_unlock() {
    let server = start_server().await;
    let client = reqwest::Client::new();
    let (owner_token, _) = register(&client, &server.base, "lock_owner").await;
    let (admin_token, admin_id) = register(&client, &server.base, "lock_admin").await;
    let (member_token, _) = register(&client, &server.base, "lock_member").await;

    let chat: Value = client
        .post(format!("{}/api/chats", server.base))
        .bearer_auth(&owner_token)
        .json(&json!({ "title": "Secret HQ", "join_policy": "open" }))
        .send()
        .await
        .unwrap()
        .json()
        .await
        .unwrap();
    let room_id: Uuid = chat["id"].as_str().unwrap().parse().unwrap();

    for tok in [&admin_token, &member_token] {
        assert_eq!(
            client
                .post(format!("{}/api/chats/{room_id}/join-requests", server.base))
                .bearer_auth(tok)
                .json(&json!({}))
                .send()
                .await
                .unwrap()
                .status(),
            StatusCode::OK
        );
    }
    assert_eq!(
        client
            .patch(format!(
                "{}/api/chats/{room_id}/members/{admin_id}",
                server.base
            ))
            .bearer_auth(&owner_token)
            .json(&json!({ "action": "set_role", "role": "admin" }))
            .send()
            .await
            .unwrap()
            .status(),
        StatusCode::OK
    );

    let (mut owner_ws, auth) = connect_ws(&server.base, room_id, &owner_token).await;
    assert_eq!(auth["type"], "auth_ok");
    owner_ws
        .send(Message::Text(
            json!({ "type": "message", "content": "top-secret-alpha-code" }).to_string(),
        ))
        .await
        .unwrap();
    let _ = owner_ws.next().await;

    // Regular member cannot lock
    assert_eq!(
        client
            .put(format!("{}/api/chats/{room_id}/lock", server.base))
            .bearer_auth(&member_token)
            .json(&json!({ "locked": true }))
            .send()
            .await
            .unwrap()
            .status(),
        StatusCode::FORBIDDEN
    );

    // Group admin CAN lock with 1 click
    let locked: Value = client
        .put(format!("{}/api/chats/{room_id}/lock", server.base))
        .bearer_auth(&admin_token)
        .json(&json!({ "locked": true }))
        .send()
        .await
        .unwrap()
        .json()
        .await
        .unwrap();
    assert_eq!(locked["locked"], true);
    assert_eq!(locked["lock_scope"], "group");
    assert_eq!(locked["can_unlock"], false);

    // Every read/search surface is blocked while locked
    for path in [
        format!("/api/chats/{room_id}/messages"),
        format!("/api/chats/{room_id}/messages/search?q=alpha"),
        format!("/api/chats/{room_id}/files"),
        format!("/api/chats/{room_id}/pins"),
    ] {
        assert_eq!(
            client
                .get(format!("{}{path}", server.base))
                .bearer_auth(&member_token)
                .send()
                .await
                .unwrap()
                .status(),
            StatusCode::LOCKED,
            "expected 423 Locked for {path}"
        );
    }

    let global_search: Value = client
        .get(format!("{}/api/messages/search?q=alpha", server.base))
        .bearer_auth(&member_token)
        .send()
        .await
        .unwrap()
        .json()
        .await
        .unwrap();
    assert_eq!(global_search["items"].as_array().unwrap().len(), 0);

    // Conversation summary keeps row so owner can unlock, but redacts last_message & unread_count
    let convs: Value = client
        .get(format!("{}/api/conversations", server.base))
        .bearer_auth(&owner_token)
        .send()
        .await
        .unwrap()
        .json()
        .await
        .unwrap();
    let row = convs
        .as_array()
        .unwrap()
        .iter()
        .find(|c| c["room_id"] == room_id.to_string())
        .unwrap();
    assert_eq!(row["is_locked"], true);
    assert_eq!(row["lock_scope"], "group");
    assert!(row["last_message"].is_null());
    assert_eq!(row["unread_count"], 0);

    let (_, rejected) = connect_ws(&server.base, room_id, &member_token).await;
    assert_eq!(rejected["type"], "auth_fail");
    assert_eq!(rejected["reason"], "room locked");

    // Admin who locked it CANNOT unlock; member CANNOT unlock
    for tok in [&admin_token, &member_token] {
        assert_eq!(
            client
                .put(format!("{}/api/chats/{room_id}/lock", server.base))
                .bearer_auth(tok)
                .json(&json!({ "locked": false }))
                .send()
                .await
                .unwrap()
                .status(),
            StatusCode::FORBIDDEN
        );
    }

    // ONLY group owner can unlock, restoring full history intact
    let unlocked: Value = client
        .put(format!("{}/api/chats/{room_id}/lock", server.base))
        .bearer_auth(&owner_token)
        .json(&json!({ "locked": false }))
        .send()
        .await
        .unwrap()
        .json()
        .await
        .unwrap();
    assert_eq!(unlocked["locked"], false);

    let history: Value = client
        .get(format!("{}/api/chats/{room_id}/messages", server.base))
        .bearer_auth(&member_token)
        .send()
        .await
        .unwrap()
        .json()
        .await
        .unwrap();
    assert!(history.to_string().contains("top-secret-alpha-code"));
}
