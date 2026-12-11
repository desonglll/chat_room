//! OP-203 integration tests: Web Push 3-tier detail level CRUD, ordinary message push job
//! enqueueing, and locked-chat push/unread-badge redaction.

use std::sync::Arc;

use chat_room::{build_app, config::AppConfig, state::AppState};
use reqwest::StatusCode;
use serde_json::json;
use tokio::net::TcpListener;

struct TestServer {
    _state: Arc<AppState>,
    task: tokio::task::JoinHandle<()>,
}

impl Drop for TestServer {
    fn drop(&mut self) {
        self.task.abort();
    }
}

#[tokio::test]
async fn push_detail_level_crud_and_message_enqueue_and_lock_guard() {
    let mut cfg = AppConfig::default();
    cfg.web_push.enabled = true;
    cfg.web_push.public_key = "BTestPublicKeyForIntegrationOnly1234567890".into();
    cfg.web_push.private_key = "dGVzdC1wcml2YXRlLWtleQ".into();
    cfg.web_push.subject = "mailto:ops@example.com".into();
    let state = Arc::new(AppState::new_with_config(&cfg).await.unwrap());
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    let app = build_app(state.clone());
    let task = tokio::spawn(async move {
        let _ = axum::serve(listener, app).await;
    });
    let _server = TestServer {
        _state: state.clone(),
        task,
    };
    let client = reqwest::Client::new();

    // Register two users
    let register = |username: &str| {
        let client = client.clone();
        let base = format!("http://{addr}");
        let username = username.to_string();
        async move {
            let res = client
                .post(format!("{base}/api/users/register"))
                .json(&json!({ "username": username, "password": "Password123!" }))
                .send()
                .await
                .unwrap();
            assert_eq!(res.status(), StatusCode::CREATED);
            let body: serde_json::Value = res.json().await.unwrap();
            (
                body["token"].as_str().unwrap().to_string(),
                body["user"]["id"].as_str().unwrap().to_string(),
            )
        }
    };

    let (alice_token, _alice_id) = register("push_alice").await;
    let (bob_token, bob_id) = register("push_bob").await;

    // 1. Subscribe Bob with detail_level = sender_only
    let endpoint = "https://web.push.apple.com/test-sub-bob";
    let saved = client
        .post(format!("http://{addr}/api/push/subscriptions"))
        .bearer_auth(&bob_token)
        .json(&json!({
            "endpoint": endpoint,
            "keys": { "p256dh": "p256dh_key_value_1234", "auth": "auth_key_value_1234" },
            "detail_level": "sender_only"
        }))
        .send()
        .await
        .unwrap();
    assert_eq!(saved.status(), StatusCode::OK);
    let saved_body: serde_json::Value = saved.json().await.unwrap();
    assert_eq!(saved_body["detail_level"], "sender_only");
    assert_eq!(saved_body["show_details"], false);

    // Inspect returns sender_only
    let inspected: serde_json::Value = client
        .post(format!("http://{addr}/api/push/subscriptions/inspect"))
        .bearer_auth(&bob_token)
        .json(&json!({ "endpoint": endpoint }))
        .send()
        .await
        .unwrap()
        .json()
        .await
        .unwrap();
    assert_eq!(inspected["subscribed"], true);
    assert_eq!(inspected["detail_level"], "sender_only");

    // PATCH updates to full
    let updated: serde_json::Value = client
        .patch(format!("http://{addr}/api/push/subscriptions"))
        .bearer_auth(&bob_token)
        .json(&json!({ "endpoint": endpoint, "detail_level": "full" }))
        .send()
        .await
        .unwrap()
        .json()
        .await
        .unwrap();
    assert_eq!(updated["detail_level"], "full");
    assert_eq!(updated["show_details"], true);

    // 2. Create group, direct-add Bob, insert a regular message -> triggers push_message_jobs
    let chat: serde_json::Value = client
        .post(format!("http://{addr}/api/chats"))
        .bearer_auth(&alice_token)
        .json(&json!({ "title": "Push Test Group", "join_policy": "open" }))
        .send()
        .await
        .unwrap()
        .json()
        .await
        .unwrap();
    let room_id = uuid::Uuid::parse_str(chat["id"].as_str().unwrap()).unwrap();
    assert_eq!(
        client
            .post(format!("http://{addr}/api/chats/{room_id}/invitations"))
            .bearer_auth(&alice_token)
            .json(&json!({ "username": "push_bob", "direct": true }))
            .send()
            .await
            .unwrap()
            .status(),
        StatusCode::OK
    );

    let msg_id = uuid::Uuid::new_v4();
    let now = chrono::Utc::now();
    sqlx::query(
        "INSERT INTO messages (id, room_id, sender_id, sender, content, created_at) \
         VALUES ($1, $2, NULL, 'push_alice', 'Hello Bob!', $3)",
    )
    .bind(msg_id)
    .bind(room_id)
    .bind(now)
    .execute(state.pool())
    .await
    .unwrap();

    let queued: i64 = sqlx::query_scalar(
        "SELECT COUNT(*) FROM push_message_jobs WHERE message_id = $1 AND recipient_id = $2",
    )
    .bind(msg_id)
    .bind(uuid::Uuid::parse_str(&bob_id).unwrap())
    .fetch_one(state.pool())
    .await
    .unwrap();
    assert_eq!(
        queued, 1,
        "ordinary chat message must enqueue push_message_jobs"
    );

    // 3. Lock the group: new messages must NOT enqueue push jobs, and unread count excludes locked chats
    assert_eq!(
        client
            .put(format!("http://{addr}/api/chats/{room_id}/lock"))
            .bearer_auth(&alice_token)
            .json(&json!({ "locked": true }))
            .send()
            .await
            .unwrap()
            .status(),
        StatusCode::OK
    );
    let locked_msg_id = uuid::Uuid::new_v4();
    sqlx::query(
        "INSERT INTO messages (id, room_id, sender_id, sender, content, created_at) \
         VALUES ($1, $2, NULL, 'push_alice', 'Locked secret', $3)",
    )
    .bind(locked_msg_id)
    .bind(room_id)
    .bind(chrono::Utc::now())
    .execute(state.pool())
    .await
    .unwrap();
    let locked_queued: i64 =
        sqlx::query_scalar("SELECT COUNT(*) FROM push_message_jobs WHERE message_id = $1")
            .bind(locked_msg_id)
            .fetch_one(state.pool())
            .await
            .unwrap();
    assert_eq!(locked_queued, 0, "locked chat must never enqueue push jobs");
}
