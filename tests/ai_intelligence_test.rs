//! End-to-end HTTP + WS integration tests for Runtime AI Gateway, Expanded Admin Console, and AI Intelligence.

use std::sync::Arc;
use std::time::Duration;

use axum::{routing::{get, post}, Json, Router};
use chat_room::{build_app, config::AppConfig, state::AppState};
use futures_util::{SinkExt, StreamExt};
use reqwest::StatusCode;
use serde_json::{json, Value};
use tokio::net::TcpListener;
use tokio_tungstenite::{connect_async, tungstenite::Message};
use uuid::Uuid;

async fn spawn_mock_llm_gateway() -> String {
    let mock_app = Router::new()
        .route("/v1/models", get(|| async {
            Json(json!({ "data": [{ "id": "mock-pro" }, { "id": "mock-fast" }] }))
        }))
        .route("/v1/chat/completions", post(|Json(body): Json<Value>| async move {
            let sys = body["messages"][0]["content"].as_str().unwrap_or("");
            let content = if sys.contains("health probe") {
                "OK".to_string()
            } else if sys.contains("滚动分层记忆") {
                json!({
                    "summary": "团队正在规划本周五上线的 AI 看板与混合检索能力。",
                    "topics": [{"topic": "AI 看板上线", "weight": 0.95, "summary": "确认周五发布"}],
                    "decisions": [{"title": "使用 Ant Design 构建后台", "detail": "懒加载不增首屏", "source_message_ids": []}],
                    "open_questions": [{"question": "Embedding 先用词法兜底？", "asked_by": "admin", "source_message_id": null}],
                    "action_items": [{"title": "完成联调与发布", "assignee": "bob", "urgency": "high", "source_message_id": null}],
                    "mood_label": "collaborative",
                    "mood_summary": "讨论高效务实。"
                }).to_string()
            } else if sys.contains("主动对话助理") {
                json!({
                    "kind": "unanswered_question",
                    "title": "关于周五发布的待确认项",
                    "body": "建议明确灰度比例和向量兜底方案。",
                    "suggested_prompts": ["灰度比例定在 20% 怎么样？", "先用词法混合模式兜底吗？"],
                    "source_message_ids": [],
                    "confidence": 0.9
                }).to_string()
            } else if sys.contains("输入框实时润色") {
                json!({
                    "rewritten_draft": "各位好，我们计划于本周五正式发布新版 AI 看板，请确认各自进度。",
                    "suggestions": ["周五发布 AI 看板，请确认进度。", "周五准备上线新版 AI 看板～"],
                    "rationale": "语气更专业且信息完整"
                }).to_string()
            } else if sys.contains("输入框智能回复") || sys.contains("话题激发") {
                json!({
                    "suggestions": ["后端接口已就绪。", "周五前完成联调。", "监控阈值也一起定下？"],
                    "rewritten_draft": null,
                    "rationale": "紧扣发布进度"
                }).to_string()
            } else {
                "根据群聊记录，团队决定本周五上线 Ant Design 后台与 Hybrid RAG [S1]。".to_string()
            };
            Json(json!({
                "id": "chatcmpl-mock",
                "object": "chat.completion",
                "model": body["model"].as_str().unwrap_or("mock-pro"),
                "choices": [{ "index": 0, "message": { "role": "assistant", "content": content }, "finish_reason": "stop" }],
                "usage": { "prompt_tokens": 120, "completion_tokens": 45, "total_tokens": 165 }
            }))
        }));
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    tokio::spawn(async move { axum::serve(listener, mock_app).await.unwrap() });
    format!("http://{addr}/v1")
}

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
async fn admin_console_and_ai_intelligence_end_to_end() {
    let gateway_url = spawn_mock_llm_gateway().await;
    let mut cfg = AppConfig::default();
    cfg.admin.usernames = vec!["admin_user".into()];
    let state = Arc::new(AppState::new_with_config(&cfg).await.unwrap());
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let base = format!("http://{}", listener.local_addr().unwrap());
    let app = build_app(state.clone());
    let _server = tokio::spawn(async move { axum::serve(listener, app).await.unwrap() });
    let client = reqwest::Client::new();

    let (st, admin_auth) = api(&client, reqwest::Method::POST, &format!("{base}/api/users/register"), None,
        Some(json!({ "username": "admin_user", "password": "Password123!" }))).await;
    assert_eq!(st, StatusCode::CREATED);
    let admin_token = admin_auth["token"].as_str().unwrap().to_owned();
    let _admin_id = Uuid::parse_str(admin_auth["user"]["id"].as_str().unwrap()).unwrap();
    state.bootstrap_system_admin("admin_user").await.unwrap();

    let (st, bob_auth) = api(&client, reqwest::Method::POST, &format!("{base}/api/users/register"), None,
        Some(json!({ "username": "bob_user", "password": "Password123!" }))).await;
    assert_eq!(st, StatusCode::CREATED);
    let bob_token = bob_auth["token"].as_str().unwrap().to_owned();
    let bob_id = Uuid::parse_str(bob_auth["user"]["id"].as_str().unwrap()).unwrap();

    // Non-admin blocked
    assert_eq!(api(&client, reqwest::Method::GET, &format!("{base}/api/admin/ai-gateway"), Some(&bob_token), None).await.0, StatusCode::FORBIDDEN);

    // Hot-reload AI gateway & secret masking
    let (st, gw) = api(&client, reqwest::Method::PUT, &format!("{base}/api/admin/ai-gateway"), Some(&admin_token), Some(json!({
        "enabled": true, "provider": "openai_compatible", "base_url": gateway_url,
        "api_key": "sk-secret-key-9999", "chat_model": "mock-pro", "fast_model": "mock-fast",
        "proactive_enabled": true, "composer_assist_enabled": true
    }))).await;
    assert_eq!(st, StatusCode::OK);
    assert_eq!(gw["status"], "ready");
    assert_eq!(gw["api_key_masked"], "sk-****9999");
    assert!(!gw.to_string().contains("sk-secret-key-9999"));

    // Probe & /models
    let (st, probe) = api(&client, reqwest::Method::POST, &format!("{base}/api/admin/ai-gateway/test"), Some(&admin_token), Some(json!({}))).await;
    assert_eq!(st, StatusCode::OK);
    assert_eq!(probe["ok"], true);
    let (st, models) = api(&client, reqwest::Method::POST, &format!("{base}/api/admin/ai-gateway/models"), Some(&admin_token), Some(json!({}))).await;
    assert_eq!(st, StatusCode::OK);
    assert_eq!(models["models"].as_array().unwrap().len(), 2);

    // Create group chat and send messages via real WS
    let (st, chat) = api(&client, reqwest::Method::POST, &format!("{base}/api/chats"), Some(&admin_token),
        Some(json!({ "title": "AI研发群", "chat_type": "group" }))).await;
    assert_eq!(st, StatusCode::CREATED);
    let room_id = chat["id"].as_str().unwrap();

    let ws_url = format!("{}/ws/{room_id}", base.replace("http://", "ws://"));
    let (mut ws, _) = connect_async(ws_url).await.unwrap();
    ws.send(Message::Text(json!({ "type": "join", "token": admin_token }).to_string().into())).await.unwrap();
    loop {
        if let Message::Text(t) = tokio::time::timeout(Duration::from_secs(3), ws.next()).await.unwrap().unwrap().unwrap() {
            if serde_json::from_str::<Value>(&t).unwrap()["type"] == "history_complete" { break; }
        }
    }
    for text in [
        "这周五上线 Ant Design 后台管理看板和 Hybrid RAG。",
        "向量模型没配 Qdrant 时用词法混合模式兜底有没有问题？",
        "输入框建议走 fast_model 保证响应够快。",
    ] {
        ws.send(Message::Text(json!({ "type": "message", "content": text }).to_string().into())).await.unwrap();
        let _ = tokio::time::timeout(Duration::from_secs(3), ws.next()).await.unwrap();
    }

    // Rolling memory analysis
    let (st, analysis) = api(&client, reqwest::Method::POST, &format!("{base}/api/chats/{room_id}/ai/analysis/refresh"), Some(&admin_token), None).await;
    assert_eq!(st, StatusCode::OK);
    assert_eq!(analysis["mood_label"], "collaborative");
    assert_eq!(analysis["decisions"].as_array().unwrap().len(), 1);

    // Hybrid RAG Q&A with clickable citations
    let (st, ask) = api(&client, reqwest::Method::POST, &format!("{base}/api/chats/{room_id}/ai/ask"), Some(&admin_token),
        Some(json!({ "question": "周五上线什么内容？" }))).await;
    assert_eq!(st, StatusCode::OK);
    assert!(ask["answer"].as_str().unwrap().contains("Ant Design"));
    assert!(!ask["citations"].as_array().unwrap().is_empty());

    // Proactive insight generates & broadcasts WS ai_insight frame
    let (st, insight) = api(&client, reqwest::Method::POST, &format!("{base}/api/chats/{room_id}/ai/insights/generate"), Some(&admin_token), None).await;
    assert_eq!(st, StatusCode::OK);
    let mut saw_ws_insight = false;
    for _ in 0..16 {
        if let Ok(Some(Ok(Message::Text(t)))) = tokio::time::timeout(Duration::from_secs(2), ws.next()).await {
            if serde_json::from_str::<Value>(&t).unwrap()["type"] == "ai_insight" {
                saw_ws_insight = true;
                break;
            }
        }
    }
    assert!(saw_ws_insight, "expected real-time ai_insight WebSocket broadcast");
    let iid = insight["id"].as_str().unwrap();
    assert_eq!(api(&client, reqwest::Method::POST, &format!("{base}/api/chats/{room_id}/ai/insights/{iid}/dismiss"), Some(&admin_token), None).await.0, StatusCode::NO_CONTENT);

    // Smart Composer Assist (smart_reply + rewrite)
    let (st, assist) = api(&client, reqwest::Method::POST, &format!("{base}/api/chats/{room_id}/ai/composer-assist"), Some(&admin_token),
        Some(json!({ "mode": "smart_reply" }))).await;
    assert_eq!(st, StatusCode::OK);
    assert_eq!(assist["suggestions"].as_array().unwrap().len(), 3);
    let (st, rewrite) = api(&client, reqwest::Method::POST, &format!("{base}/api/chats/{room_id}/ai/composer-assist"), Some(&admin_token),
        Some(json!({ "mode": "rewrite", "draft": "周五发新版看板，各自确认下", "tone": "professional" }))).await;
    assert_eq!(st, StatusCode::OK);
    assert!(rewrite["rewritten_draft"].as_str().unwrap().contains("本周五"));

    // Room isolation check
    assert_eq!(api(&client, reqwest::Method::POST, &format!("{base}/api/chats/{room_id}/ai/ask"), Some(&bob_token),
        Some(json!({ "question": "偷看" }))).await.0, StatusCode::FORBIDDEN);

    // Admin users, suspend revokes session, telemetry & AI usage by feature
    let (st, users_page) = api(&client, reqwest::Method::GET, &format!("{base}/api/admin/users"), Some(&admin_token), None).await;
    assert_eq!(st, StatusCode::OK);
    assert_eq!(users_page["total"], 2);
    assert_eq!(api(&client, reqwest::Method::PUT, &format!("{base}/api/admin/users/{bob_id}/status"), Some(&admin_token),
        Some(json!({ "disabled": true, "reason": "violation" }))).await.0, StatusCode::NO_CONTENT);
    assert_eq!(api(&client, reqwest::Method::GET, &format!("{base}/api/users/me"), Some(&bob_token), None).await.0, StatusCode::UNAUTHORIZED);

    let (st, telemetry) = api(&client, reqwest::Method::GET, &format!("{base}/api/admin/platform-telemetry"), Some(&admin_token), None).await;
    assert_eq!(st, StatusCode::OK);
    assert!(telemetry["ai_summary"]["total_runs_24h"].as_i64().unwrap() >= 4);
    assert_eq!(telemetry["activity_7d"].as_array().unwrap().len(), 7);

    let (st, usage) = api(&client, reqwest::Method::GET, &format!("{base}/api/admin/ai-usage?group_by=feature"), Some(&admin_token), None).await;
    assert_eq!(st, StatusCode::OK);
    assert!(!usage["items"].as_array().unwrap().is_empty());
}
