//! Room-isolated Hybrid RAG engine:
//! Lexical CJK+English TF-IDF scoring + optional Qdrant dense vector retrieval,
//! fused via Reciprocal Rank Fusion (RRF) and expanded with ±2 conversation-window context.

use std::collections::{HashMap, HashSet};
use std::time::Instant;

use chrono::{DateTime, Utc};
use sqlx::FromRow;
use uuid::Uuid;

use super::memory_engine::load_memory_snapshot;
use super::models::{HybridAskCitation, HybridAskResponse};
use crate::state::{with_pool, AppState};

const RRF_K: f64 = 60.0;

#[derive(Clone, Debug, FromRow)]
pub(crate) struct RoomMsgRow {
    pub id: Uuid,
    pub sender: String,
    pub content: String,
    pub created_at: DateTime<Utc>,
}

pub(crate) async fn fetch_room_messages(
    state: &AppState,
    room_id: Uuid,
    limit: i64,
) -> Result<Vec<RoomMsgRow>, sqlx::Error> {
    with_pool!(state, |pool| {
        sqlx::query_as(
            "SELECT id, sender, content, created_at FROM ( \
                SELECT id, sender, content, created_at FROM messages \
                WHERE room_id = $1 AND recalled_at IS NULL AND TRIM(content) <> '' \
                ORDER BY created_at DESC, id DESC LIMIT $2 \
             ) sub ORDER BY created_at ASC, id ASC",
        )
        .bind(room_id)
        .bind(limit)
        .fetch_all(pool)
        .await
    })
}

/// Tokenize mixed English & CJK text into normalized search terms + CJK bigrams.
pub(crate) fn tokenize_multilingual(text: &str) -> Vec<String> {
    let lower = text.to_lowercase();
    let mut terms = Vec::new();
    let mut ascii_buf = String::new();
    let mut cjk_chars: Vec<char> = Vec::new();

    for ch in lower.chars() {
        if ch.is_ascii_alphanumeric() || ch == '_' || ch == '-' {
            if !cjk_chars.is_empty() {
                push_cjk_terms(&cjk_chars, &mut terms);
                cjk_chars.clear();
            }
            ascii_buf.push(ch);
        } else if is_cjk(ch) {
            if ascii_buf.len() >= 2 {
                terms.push(std::mem::take(&mut ascii_buf));
            } else {
                ascii_buf.clear();
            }
            cjk_chars.push(ch);
        } else {
            if ascii_buf.len() >= 2 {
                terms.push(std::mem::take(&mut ascii_buf));
            } else {
                ascii_buf.clear();
            }
            if !cjk_chars.is_empty() {
                push_cjk_terms(&cjk_chars, &mut terms);
                cjk_chars.clear();
            }
        }
    }
    if ascii_buf.len() >= 2 {
        terms.push(ascii_buf);
    }
    if !cjk_chars.is_empty() {
        push_cjk_terms(&cjk_chars, &mut terms);
    }
    terms
}

fn push_cjk_terms(chars: &[char], out: &mut Vec<String>) {
    if chars.len() == 1 {
        out.push(chars[0].to_string());
        return;
    }
    for pair in chars.windows(2) {
        let mut s = String::with_capacity(6);
        s.push(pair[0]);
        s.push(pair[1]);
        out.push(s);
    }
}

fn is_cjk(ch: char) -> bool {
    matches!(ch as u32, 0x4E00..=0x9FFF | 0x3400..=0x4DBF | 0x3040..=0x30FF)
}

/// Score room messages lexically using BM25-inspired TF-IDF + phrase match + mild recency boost.
pub(crate) fn lexical_rank(messages: &[RoomMsgRow], query: &str) -> Vec<(usize, f64)> {
    let q_terms = tokenize_multilingual(query);
    if q_terms.is_empty() || messages.is_empty() {
        return Vec::new();
    }
    let q_unique: HashSet<&str> = q_terms.iter().map(String::as_str).collect();
    let q_lower = query.trim().to_lowercase();
    let total_docs = messages.len() as f64;

    let mut doc_freq: HashMap<&str, usize> = HashMap::new();
    let doc_tokens: Vec<Vec<String>> = messages
        .iter()
        .map(|m| {
            let toks = tokenize_multilingual(&format!("{} {}", m.sender, m.content));
            let unique: HashSet<&str> = toks.iter().map(String::as_str).collect();
            for term in &q_unique {
                if unique.contains(*term) {
                    *doc_freq.entry(*term).or_insert(0) += 1;
                }
            }
            toks
        })
        .collect();

    let avg_len = (doc_tokens.iter().map(Vec::len).sum::<usize>() as f64 / total_docs).max(1.0);
    let mut scored = Vec::new();

    for (idx, toks) in doc_tokens.iter().enumerate() {
        if toks.is_empty() {
            continue;
        }
        let mut tf_map: HashMap<&str, usize> = HashMap::new();
        for tok in toks {
            if q_unique.contains(tok.as_str()) {
                *tf_map.entry(tok.as_str()).or_insert(0) += 1;
            }
        }
        if tf_map.is_empty() {
            continue;
        }
        let doc_len = toks.len() as f64;
        let mut score = 0.0;
        for (term, tf) in tf_map {
            let df = *doc_freq.get(term).unwrap_or(&1) as f64;
            let idf = ((total_docs - df + 0.5) / (df + 0.5) + 1.0).ln().max(0.1);
            let k1 = 1.2;
            let b = 0.75;
            let tf_f = tf as f64;
            score += idf * (tf_f * (k1 + 1.0)) / (tf_f + k1 * (1.0 - b + b * (doc_len / avg_len)));
        }
        if q_lower.chars().count() >= 3 && messages[idx].content.to_lowercase().contains(&q_lower) {
            score += 2.5;
        }
        let recency = 0.05 * ((idx + 1) as f64 / total_docs);
        scored.push((idx, score + recency));
    }

    scored.sort_by(|a, b| b.1.total_cmp(&a.1));
    scored
}

pub(crate) async fn answer_room_question(
    state: &AppState,
    user_id: Uuid,
    room_id: Uuid,
    room_title: &str,
    question: &str,
    top_k: usize,
) -> Result<HybridAskResponse, String> {
    let gw = state.ai_gateway_snapshot();
    let assistant = gw
        .assistant
        .ok_or_else(|| "AI 网关未启用或未配置 API Key".to_string())?;
    let started = Instant::now();
    let top_k = top_k.clamp(3, 12);

    let messages = fetch_room_messages(state, room_id, 1_500)
        .await
        .map_err(|e| format!("读取会话消息失败: {e}"))?;
    let memory = load_memory_snapshot(state, room_id).await.ok().flatten();

    let id_to_idx: HashMap<Uuid, usize> = messages
        .iter()
        .enumerate()
        .map(|(i, m)| (m.id, i))
        .collect();

    let lex_hits = lexical_rank(&messages, question);
    let mut rrf_scores: HashMap<usize, f64> = HashMap::new();
    for (rank, (idx, _)) in lex_hits.iter().take(30).enumerate() {
        *rrf_scores.entry(*idx).or_insert(0.0) += 1.0 / (RRF_K + (rank as f64) + 1.0);
    }

    let mut used_vector = false;
    if let Some(index) = state.message_index() {
        let empty = HashSet::new();
        if let Ok(vec_hits) = index.related_messages(room_id, question, &empty).await {
            if !vec_hits.is_empty() {
                used_vector = true;
                for (rank, hit) in vec_hits.into_iter().enumerate() {
                    if let Some(&idx) = id_to_idx.get(&hit.id) {
                        *rrf_scores.entry(idx).or_insert(0.0) +=
                            1.15 / (RRF_K + (rank as f64) + 1.0);
                    }
                }
            }
        }
    }

    let mut fused: Vec<(usize, f64)> = rrf_scores.into_iter().collect();
    fused.sort_by(|a, b| b.1.total_cmp(&a.1));

    // If query had no lexical/vector match (e.g. "总结最近聊了什么"), fall back to latest messages.
    if fused.is_empty() && !messages.is_empty() {
        let start = messages.len().saturating_sub(top_k);
        for (rank, idx) in (start..messages.len()).rev().enumerate() {
            fused.push((idx, 1.0 / (RRF_K + rank as f64 + 1.0)));
        }
    }
    fused.truncate(top_k);

    let mut citations = Vec::with_capacity(fused.len());
    let mut evidence_blocks = Vec::with_capacity(fused.len());
    for (i, (idx, score)) in fused.iter().enumerate() {
        let label = format!("S{}", i + 1);
        let center = &messages[*idx];
        citations.push(HybridAskCitation {
            label: label.clone(),
            message_id: center.id,
            sender: center.sender.clone(),
            snippet: center.content.chars().take(180).collect(),
            created_at: center.created_at,
            score: (*score * 1000.0).round() / 1000.0,
        });
        let win_start = idx.saturating_sub(2);
        let win_end = (*idx + 2).min(messages.len().saturating_sub(1));
        let mut block = format!("[{label}] 命中消息与上下文窗口:\n");
        for j in win_start..=win_end {
            let m = &messages[j];
            let marker = if j == *idx { ">> " } else { "   " };
            let ts = m.created_at.format("%m-%d %H:%M");
            let body: String = m.content.chars().take(300).collect();
            block.push_str(&format!("{marker}[{ts}] {}: {body}\n", m.sender));
        }
        evidence_blocks.push(block);
    }

    let memory_section = memory
        .as_ref()
        .map(|snap| {
            format!(
                "【会话长期滚动记忆】\n摘要: {}\n氛围: {} ({})\n",
                snap.summary, snap.mood_label, snap.mood_summary
            )
        })
        .unwrap_or_default();

    let system_prompt = format!(
        "你是 EchoChat 会话智能分析师。请严格基于提供的当前会话「{room_title}」记忆与检索证据回答用户问题。\n\
         规则：\n\
         1. 使用与用户问题相同的语言（默认简体中文），回答清晰、结构化、直击重点。\n\
         2. 引用具体事实时务必在句末标注证据编号，如 [S1]、[S2]。\n\
         3. 如果证据中没有相关信息，请明确说明，绝不编造。\n{}",
        gw.settings.system_prompt_extra
    );
    let user_prompt = format!(
        "{memory_section}\n【检索到的上下文证据】\n{}\n【用户问题】\n{question}",
        if evidence_blocks.is_empty() {
            "（当前会话暂无消息记录）".to_string()
        } else {
            evidence_blocks.join("\n")
        }
    );

    let model_name = assistant.active_model_name(false).to_owned();
    let result = assistant.complete_text(&system_prompt, &user_prompt, false).await;
    let latency_ms = started.elapsed().as_millis() as u64;

    match result {
        Ok((answer, usage)) => {
            state
                .record_direct_ai_usage(
                    Some(user_id),
                    Some(room_id),
                    "hybrid_ask",
                    &gw.settings.provider,
                    &model_name,
                    "completed",
                    usage.input_tokens,
                    usage.output_tokens,
                    latency_ms as i64,
                )
                .await;
            Ok(HybridAskResponse {
                answer,
                citations,
                retrieval_mode: if used_vector {
                    "hybrid_rrf".into()
                } else {
                    "lexical_window".into()
                },
                memory_used: memory.is_some(),
                model_used: model_name,
                latency_ms,
            })
        }
        Err(err) => {
            state
                .record_direct_ai_usage(
                    Some(user_id),
                    Some(room_id),
                    "hybrid_ask",
                    &gw.settings.provider,
                    &model_name,
                    "failed",
                    0,
                    0,
                    latency_ms as i64,
                )
                .await;
            Err(format!("AI 回答失败: {err}"))
        }
    }
}
