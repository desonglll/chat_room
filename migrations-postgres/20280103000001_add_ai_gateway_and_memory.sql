ALTER TABLE users ADD COLUMN disabled_at TIMESTAMPTZ;
ALTER TABLE users ADD COLUMN disabled_reason TEXT NOT NULL DEFAULT '';

CREATE TABLE ai_gateway_settings (
    id SMALLINT PRIMARY KEY CHECK (id = 1),
    enabled BOOLEAN NOT NULL DEFAULT FALSE,
    provider TEXT NOT NULL DEFAULT 'openai_compatible'
        CHECK (provider IN ('openai', 'anthropic', 'gemini', 'openai_compatible')),
    base_url TEXT NOT NULL DEFAULT '',
    api_key TEXT NOT NULL DEFAULT '',
    chat_model TEXT NOT NULL DEFAULT '',
    fast_model TEXT NOT NULL DEFAULT '',
    vision_model TEXT NOT NULL DEFAULT '',
    embedding_model TEXT NOT NULL DEFAULT '',
    embedding_base_url TEXT NOT NULL DEFAULT '',
    embedding_api_key TEXT NOT NULL DEFAULT '',
    proactive_enabled BOOLEAN NOT NULL DEFAULT TRUE,
    proactive_cooldown_secs BIGINT NOT NULL DEFAULT 180 CHECK (proactive_cooldown_secs >= 15),
    proactive_min_messages BIGINT NOT NULL DEFAULT 6 CHECK (proactive_min_messages >= 2),
    composer_assist_enabled BOOLEAN NOT NULL DEFAULT TRUE,
    max_context_messages BIGINT NOT NULL DEFAULT 40 CHECK (max_context_messages BETWEEN 10 AND 200),
    request_timeout_secs BIGINT NOT NULL DEFAULT 60 CHECK (request_timeout_secs BETWEEN 5 AND 300),
    system_prompt_extra TEXT NOT NULL DEFAULT '',
    updated_by UUID REFERENCES users (id) ON DELETE SET NULL,
    updated_at TIMESTAMPTZ NOT NULL
);

INSERT INTO ai_gateway_settings (id, updated_at) VALUES (1, CURRENT_TIMESTAMP);

CREATE TABLE chat_memory_snapshots (
    room_id UUID PRIMARY KEY REFERENCES chats (id) ON DELETE CASCADE,
    summary TEXT NOT NULL DEFAULT '',
    topics_json TEXT NOT NULL DEFAULT '[]',
    decisions_json TEXT NOT NULL DEFAULT '[]',
    open_questions_json TEXT NOT NULL DEFAULT '[]',
    action_items_json TEXT NOT NULL DEFAULT '[]',
    mood_label TEXT NOT NULL DEFAULT 'neutral',
    mood_summary TEXT NOT NULL DEFAULT '',
    through_message_id UUID,
    message_count_analyzed BIGINT NOT NULL DEFAULT 0,
    model_used TEXT NOT NULL DEFAULT '',
    updated_at TIMESTAMPTZ NOT NULL
);

CREATE TABLE chat_ai_insights (
    id UUID PRIMARY KEY,
    room_id UUID NOT NULL REFERENCES chats (id) ON DELETE CASCADE,
    kind TEXT NOT NULL CHECK (kind IN (
        'topic_nudge', 'unanswered_question', 'summary_digest', 'debate_synthesis', 'icebreaker'
    )),
    title TEXT NOT NULL,
    body TEXT NOT NULL,
    suggested_prompts_json TEXT NOT NULL DEFAULT '[]',
    source_message_ids_json TEXT NOT NULL DEFAULT '[]',
    confidence DOUBLE PRECISION NOT NULL DEFAULT 0.75,
    status TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'dismissed', 'acted')),
    triggered_by TEXT NOT NULL DEFAULT 'auto',
    created_at TIMESTAMPTZ NOT NULL,
    dismissed_at TIMESTAMPTZ
);

CREATE INDEX chat_ai_insights_room_status_idx
    ON chat_ai_insights (room_id, status, created_at DESC);
