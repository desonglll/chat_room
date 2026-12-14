//! Integration tests for transparent real-time presence, online/activity timestamps, and live typing preview.

use std::sync::Arc;
use std::time::Duration;

use chat_room::{build_app, state::AppState};
use futures_util::{SinkExt, StreamExt};
use reqwest::StatusCode;
use serde_json::{json, Value};
use tokio::net::TcpListener;
use tokio_tungstenite::{connect_async, tungstenite::Message};

async fn api(client: &reqwest::Client, method: reqwest::Method, url: &str, token: Option<&str>, body: Option<Value>) -> (StatusCode, Value) {
    let mut req = client.request(method, url);
    if let Some(t) = token {
        req = req.bearer_auth(t);
    }
    if let Some(b) = body {
        req = req.json(&b);
    }
    let resp = req.send().await.unwrap();
    let status = resp.status();
    let json_val = resp.json::<Value>().await.unwrap_or(Value::Null);
    (status, json_val)
}

#[tokio::test]
async fn transparent_online_presence_timestamps_and_live_typing_preview() {
    let state = Arc::new(AppState::new().await.unwrap());
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let base = format!("http://{}", listener.local_addr().unwrap());
    let app = build_app(state.clone());
    let _server = tokio::spawn(async move { axum::serve(listener, app).await.unwrap() });
    let client = reqwest::Client::new();

    // Register Alice and Bob
    let (st, alice) = api(&client, reqwest::Method::POST, &format!("{base}/api/users/register"), None,
        Some(json!({ "username": "alice_p", "password": "Password123!" }))).await;
    assert_eq!(st, StatusCode::CREATED);
    let alice_tok = alice["token"].as_str().unwrap().to_owned();
    let alice_id = alice["user"]["id"].as_str().unwrap().to_owned();

    let (st, bob) = api(&client, reqwest::Method::POST, &format!("{base}/api/users/register"), None,
        Some(json!({ "username": "bob_p", "password": "Password123!" }))).await;
    assert_eq!(st, StatusCode::CREATED);
    let bob_tok = bob["token"].as_str().unwrap().to_owned();
    let bob_id = bob["user"]["id"].as_str().unwrap().to_owned();

    // Alice creates group & adds Bob
    let (st, chat) = api(&client, reqwest::Method::POST, &format!("{base}/api/chats"), Some(&alice_tok),
        Some(json!({ "title": "透明测试群", "chat_type": "group" }))).await;
    assert_eq!(st, StatusCode::CREATED);
    let room_id = chat["id"].as_str().unwrap().to_owned();

    // Alice invites Bob directly as an active member
    let (st, _) = api(
        &client,
        reqwest::Method::POST,
        &format!("{base}/api/chats/{room_id}/invitations"),
        Some(&alice_tok),
        Some(json!({ "username": "bob_p", "direct": true })),
    )
    .await;
    assert!(st.is_success());

    // 1. Bob connects ONLY to /ws/account (not in the room yet) -> must appear online_elsewhere with connected_at!
    let acct_url = format!("{}/ws/account", base.replace("http://", "ws://"));
    let (mut bob_acct_ws, _) = connect_async(acct_url).await.unwrap();
    bob_acct_ws.send(Message::Text(json!({ "token": bob_tok }).to_string().into())).await.unwrap();
    tokio::time::sleep(Duration::from_millis(120)).await;

    let (st, pres1) = api(&client, reqwest::Method::GET, &format!("{base}/api/chats/{room_id}/presence"), Some(&alice_tok), None).await;
    assert_eq!(st, StatusCode::OK);
    let bob_entry = pres1["members"].as_array().unwrap().iter().find(|m| m["user_id"] == bob_id).unwrap();
    assert_eq!(bob_entry["state"], "online_elsewhere");
    assert!(bob_entry["connected_at"].is_string());
    assert!(bob_entry["last_active_at"].is_string());

    // 2. Both Alice and Bob join room WS -> Bob moves to in_room and streams live typing content!
    let room_ws_url = format!("{}/ws/{room_id}", base.replace("http://", "ws://"));
    let (mut alice_ws, _) = connect_async(&room_ws_url).await.unwrap();
    alice_ws.send(Message::Text(json!({ "type": "join", "token": alice_tok }).to_string().into())).await.unwrap();
    loop {
        if let Message::Text(t) = tokio::time::timeout(Duration::from_secs(3), alice_ws.next()).await.unwrap().unwrap().unwrap() {
            if serde_json::from_str::<Value>(&t).unwrap()["type"] == "history_complete" { break; }
        }
    }

    let (mut bob_ws, _) = connect_async(&room_ws_url).await.unwrap();
    bob_ws.send(Message::Text(json!({ "type": "join", "token": bob_tok }).to_string().into())).await.unwrap();
    loop {
        if let Message::Text(t) = tokio::time::timeout(Duration::from_secs(3), bob_ws.next()).await.unwrap().unwrap().unwrap() {
            if serde_json::from_str::<Value>(&t).unwrap()["type"] == "history_complete" { break; }
        }
    }

    // Bob types live draft content
    bob_ws.send(Message::Text(json!({ "type": "typing", "action": "typing", "content": "今晚去吃火锅吗？" }).to_string().into())).await.unwrap();

    // Alice receives the exact live typing content over WS
    let mut saw_live_content = false;
    for _ in 0..10 {
        if let Ok(Some(Ok(Message::Text(t)))) = tokio::time::timeout(Duration::from_secs(2), alice_ws.next()).await {
            let v: Value = serde_json::from_str(&t).unwrap();
            if v["type"] == "typing" && v["user_id"] == bob_id && v["content"] == "今晚去吃火锅吗？" {
                saw_live_content = true;
                break;
            }
        }
    }
    assert!(saw_live_content, "Alice must receive Bob's real-time input box content");

    // GET /api/chats/:id/presence reflects both in_room with timestamps AND Bob's live typing content
    let (st, pres2) = api(&client, reqwest::Method::GET, &format!("{base}/api/chats/{room_id}/presence"), Some(&alice_tok), None).await;
    assert_eq!(st, StatusCode::OK);
    assert_eq!(pres2["online_in_room_count"], 2);
    let bob_room = pres2["members"].as_array().unwrap().iter().find(|m| m["user_id"] == bob_id).unwrap();
    assert_eq!(bob_room["state"], "in_room");
    assert_eq!(bob_room["typing_content"], "今晚去吃火锅吗？");
    assert!(bob_room["connected_at"].is_string());
    assert!(bob_room["last_active_at"].is_string());

    // Bob sends message -> typing preview clears immediately
    bob_ws.send(Message::Text(json!({ "type": "message", "content": "今晚去吃火锅吗？" }).to_string().into())).await.unwrap();
    tokio::time::sleep(Duration::from_millis(120)).await;
    let (st, pres3) = api(&client, reqwest::Method::GET, &format!("{base}/api/chats/{room_id}/presence"), Some(&alice_tok), None).await;
    assert_eq!(st, StatusCode::OK);
    let bob_after = pres3["members"].as_array().unwrap().iter().find(|m| m["user_id"] == bob_id).unwrap();
    assert!(bob_after["typing_content"].is_null());
    let alice_after = pres3["members"].as_array().unwrap().iter().find(|m| m["user_id"] == alice_id).unwrap();
    assert_eq!(alice_after["state"], "in_room");
}
