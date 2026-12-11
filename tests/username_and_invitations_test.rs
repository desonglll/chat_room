//! Integration tests for username rename, exact `@username` lookup, and group invitations inbox.

use std::sync::Arc;

use axum::http::StatusCode;
use chat_room::{build_app, config::AppConfig, state::AppState};
use serde_json::{json, Value};
use tokio::net::TcpListener;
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

async fn register(client: &reqwest::Client, base: &str, username: &str) -> String {
    let body: Value = client
        .post(format!("{base}/api/users/register"))
        .json(&json!({ "username": username, "password": "password123" }))
        .send()
        .await
        .unwrap()
        .json()
        .await
        .unwrap();
    body["token"].as_str().unwrap().to_owned()
}

#[tokio::test]
async fn username_rename_lookup_and_invitations_inbox_work_end_to_end() {
    let server = start_server().await;
    let client = reqwest::Client::new();
    let alice_token = register(&client, &server.base, "alice_old").await;
    let bob_token = register(&client, &server.base, "bob_friend").await;

    let check_reserved: Value = client
        .get(format!(
            "{}/api/users/username/check?username=admin",
            server.base
        ))
        .bearer_auth(&alice_token)
        .send()
        .await
        .unwrap()
        .json()
        .await
        .unwrap();
    assert_eq!(check_reserved["available"], false);
    assert_eq!(check_reserved["reason"], "reserved");

    assert_eq!(
        client
            .put(format!("{}/api/users/me/username", server.base))
            .bearer_auth(&alice_token)
            .json(&json!({ "username": "bob_friend" }))
            .send()
            .await
            .unwrap()
            .status(),
        StatusCode::CONFLICT
    );

    let renamed: Value = client
        .put(format!("{}/api/users/me/username", server.base))
        .bearer_auth(&alice_token)
        .json(&json!({ "username": "@alice_new" }))
        .send()
        .await
        .unwrap()
        .json()
        .await
        .unwrap();
    assert_eq!(renamed["username"], "alice_new");

    assert_eq!(
        client
            .post(format!("{}/api/users/login", server.base))
            .json(&json!({ "username": "alice_new", "password": "password123" }))
            .send()
            .await
            .unwrap()
            .status(),
        StatusCode::OK
    );

    let self_lookup: Value = client
        .get(format!("{}/api/users/by-username/alice_new", server.base))
        .bearer_auth(&alice_token)
        .send()
        .await
        .unwrap()
        .json()
        .await
        .unwrap();
    assert_eq!(self_lookup["relationship"], "self");

    let chat: Value = client
        .post(format!("{}/api/chats", server.base))
        .bearer_auth(&alice_token)
        .json(&json!({
            "title": "Invite Inbox Group",
            "description": "Line 1\nLine 2",
            "join_policy": "approval"
        }))
        .send()
        .await
        .unwrap()
        .json()
        .await
        .unwrap();
    let room_id: Uuid = chat["id"].as_str().unwrap().parse().unwrap();

    let inv: Value = client
        .post(format!("{}/api/chats/{room_id}/invitations", server.base))
        .bearer_auth(&alice_token)
        .json(&json!({ "username": "@bob_friend" }))
        .send()
        .await
        .unwrap()
        .json()
        .await
        .unwrap();
    assert_eq!(inv["status"], "invited");

    let inbox: Value = client
        .get(format!("{}/api/users/me/invitations", server.base))
        .bearer_auth(&bob_token)
        .send()
        .await
        .unwrap()
        .json()
        .await
        .unwrap();
    assert_eq!(inbox.as_array().unwrap().len(), 1);
    assert_eq!(inbox[0]["room_id"], room_id.to_string());

    assert_eq!(
        client
            .delete(format!(
                "{}/api/users/me/invitations/{room_id}",
                server.base
            ))
            .bearer_auth(&bob_token)
            .send()
            .await
            .unwrap()
            .status(),
        StatusCode::NO_CONTENT
    );

    let direct: Value = client
        .post(format!("{}/api/chats/{room_id}/invitations", server.base))
        .bearer_auth(&alice_token)
        .json(&json!({ "username": "@bob_friend", "direct": true }))
        .send()
        .await
        .unwrap()
        .json()
        .await
        .unwrap();
    assert_eq!(direct["status"], "active");
}
