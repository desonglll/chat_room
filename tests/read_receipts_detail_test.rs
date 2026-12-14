use std::sync::Arc;
use std::time::Duration;

use chat_room::{build_app, state::AppState};
use futures_util::{SinkExt, StreamExt};
use tokio::net::TcpListener;
use tokio_tungstenite::{connect_async, tungstenite::Message};
use uuid::Uuid;

mod support;
use support::session_token;

type Socket =
    tokio_tungstenite::WebSocketStream<tokio_tungstenite::MaybeTlsStream<tokio::net::TcpStream>>;

struct TestServer {
    base: String,
    _state: Arc<AppState>,
    task: tokio::task::JoinHandle<()>,
}

impl Drop for TestServer {
    fn drop(&mut self) {
        self.task.abort();
    }
}

async fn start_server() -> TestServer {
    let state = Arc::new(AppState::new().await.unwrap());
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let address = listener.local_addr().unwrap();
    let app = build_app(state.clone());
    let task = tokio::spawn(async move { axum::serve(listener, app).await.unwrap() });
    TestServer {
        base: format!("http://{address}"),
        _state: state,
        task,
    }
}

async fn connect_ws(base: &str, chat_id: Uuid, token: &str) -> Socket {
    let ws_url = format!("{}/ws/{chat_id}", base.replace("http://", "ws://"));
    let (mut ws, _) = connect_async(ws_url).await.unwrap();
    let auth = serde_json::json!({ "type": "join", "token": token }).to_string();
    ws.send(Message::Text(auth.into())).await.unwrap();
    loop {
        let frame = tokio::time::timeout(Duration::from_secs(3), ws.next())
            .await
            .unwrap()
            .unwrap()
            .unwrap();
        if let Message::Text(text) = frame {
            let value: serde_json::Value = serde_json::from_str(&text).unwrap();
            if value["type"] == "history_complete" {
                break;
            }
        }
    }
    ws
}

async fn recv_type(ws: &mut Socket, kind: &str) -> serde_json::Value {
    let deadline = tokio::time::Instant::now() + Duration::from_secs(3);
    loop {
        let remaining = deadline.saturating_duration_since(tokio::time::Instant::now());
        let frame = tokio::time::timeout(remaining, ws.next())
            .await
            .unwrap()
            .unwrap()
            .unwrap();
        if let Message::Text(text) = frame {
            let value: serde_json::Value = serde_json::from_str(&text).unwrap();
            if value["type"] == kind {
                return value;
            }
        }
    }
}

#[tokio::test]
async fn group_message_reads_reports_exact_read_by_and_unread_by() {
    let server = start_server().await;
    let client = reqwest::Client::new();

    let alice_token = session_token(&server.base, "alice_rd").await;
    let bob_token = session_token(&server.base, "bob_rd").await;
    let carol_token = session_token(&server.base, "carol_rd").await;
    let outsider_token = session_token(&server.base, "outsider_rd").await;

    let chat: serde_json::Value = client
        .post(format!("{}/api/chats", server.base))
        .bearer_auth(&alice_token)
        .json(&serde_json::json!({ "name": "Read Detail Group", "password": "", "join_policy": "open" }))
        .send()
        .await
        .unwrap()
        .json()
        .await
        .unwrap();
    let chat_id = Uuid::parse_str(chat["id"].as_str().unwrap()).unwrap();

    for token in [&bob_token, &carol_token] {
        let resp = client
            .post(format!("{}/api/chats/{chat_id}/join-requests", server.base))
            .bearer_auth(token)
            .json(&serde_json::json!({ "password": "" }))
            .send()
            .await
            .unwrap();
        assert!(resp.status().is_success(), "join status: {}", resp.status());
    }

    let mut alice_ws = connect_ws(&server.base, chat_id, &alice_token).await;
    let mut bob_ws = connect_ws(&server.base, chat_id, &bob_token).await;

    let send_frame = serde_json::json!({
        "type": "message",
        "content": "Hello team"
    })
    .to_string();
    alice_ws.send(Message::Text(send_frame.into())).await.unwrap();
    let broadcast = recv_type(&mut alice_ws, "broadcast").await;
    let msg_id = broadcast["message_id"].as_str().unwrap().to_string();

    // Initially neither Bob nor Carol has read it.
    let before: serde_json::Value = client
        .get(format!("{}/api/chats/{chat_id}/messages/{msg_id}/reads", server.base))
        .bearer_auth(&alice_token)
        .send()
        .await
        .unwrap()
        .json()
        .await
        .unwrap();
    assert_eq!(before["total_recipients"], 2);
    assert_eq!(before["read_count"], 0);
    assert_eq!(before["read_by"].as_array().unwrap().len(), 0);
    assert_eq!(before["unread_by"].as_array().unwrap().len(), 2);

    // Bob marks message read over WS; Alice receives live read_receipt with read_at.
    let read_frame = serde_json::json!({ "type": "read", "message_id": msg_id }).to_string();
    bob_ws.send(Message::Text(read_frame.into())).await.unwrap();
    let live_receipt = recv_type(&mut alice_ws, "read_receipt").await;
    assert_eq!(live_receipt["username"], "bob_rd");
    assert_eq!(live_receipt["message_id"], msg_id);
    assert!(live_receipt["read_at"].as_str().is_some());

    let after: serde_json::Value = client
        .get(format!("{}/api/chats/{chat_id}/messages/{msg_id}/reads", server.base))
        .bearer_auth(&alice_token)
        .send()
        .await
        .unwrap()
        .json()
        .await
        .unwrap();
    assert_eq!(after["total_recipients"], 2);
    assert_eq!(after["read_count"], 1);
    assert_eq!(after["read_by"][0]["username"], "bob_rd");
    assert!(after["read_by"][0]["read_at"].as_str().is_some());
    assert_eq!(after["unread_by"].as_array().unwrap().len(), 1);
    assert_eq!(after["unread_by"][0]["username"], "carol_rd");

    // Non-member cannot read receipts.
    let forbidden = client
        .get(format!("{}/api/chats/{chat_id}/messages/{msg_id}/reads", server.base))
        .bearer_auth(&outsider_token)
        .send()
        .await
        .unwrap();
    assert_eq!(forbidden.status(), reqwest::StatusCode::FORBIDDEN);
}
