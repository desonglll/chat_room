//! Production-grade AI Intelligence suite:
//! - Room-isolated Hybrid RAG (Lexical BM25 + optional Vector + RRF + ±2 window)
//! - Rolling Hierarchical Conversation Memory (`chat_memory_snapshots`)
//! - Two-Stage Signal-Gated Proactive Insight & Topic Engine (`chat_ai_insights` + WS push)
//! - Fast-Model Smart Composer Assist (smart replies, topic starters, tone rewrites)

use axum::{
    routing::{get, post},
    Router,
};

use crate::state::SharedState;

pub mod composer_assist;
pub mod handlers;
pub mod hybrid_rag;
pub mod insight_store;
pub mod memory_engine;
pub mod models;
pub mod proactive_engine;

pub fn routes() -> Router<SharedState> {
    Router::new()
        .route("/api/chats/:id/ai/status", get(handlers::chat_ai_status))
        .route("/api/chats/:id/ai/analysis", get(handlers::get_analysis))
        .route(
            "/api/chats/:id/ai/analysis/refresh",
            post(handlers::post_refresh_analysis),
        )
        .route("/api/chats/:id/ai/ask", post(handlers::post_hybrid_ask))
        .route("/api/chats/:id/ai/insights", get(handlers::get_insights))
        .route(
            "/api/chats/:id/ai/insights/generate",
            post(handlers::post_generate_insight),
        )
        .route(
            "/api/chats/:id/ai/insights/:insight_id/dismiss",
            post(handlers::post_dismiss_insight),
        )
        .route(
            "/api/chats/:id/ai/composer-assist",
            post(handlers::post_composer_assist),
        )
}
