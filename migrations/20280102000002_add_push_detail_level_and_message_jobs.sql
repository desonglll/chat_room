ALTER TABLE push_subscriptions
    ADD COLUMN detail_level TEXT NOT NULL DEFAULT 'full'
    CHECK (detail_level IN ('full', 'sender_only', 'minimal'));

UPDATE push_subscriptions
SET detail_level = CASE WHEN show_details = 1 THEN 'full' ELSE 'minimal' END;

CREATE TABLE push_message_jobs (
    id TEXT PRIMARY KEY NOT NULL,
    message_id TEXT NOT NULL REFERENCES messages (id) ON DELETE CASCADE,
    recipient_id TEXT NOT NULL REFERENCES users (id) ON DELETE CASCADE,
    subscription_id TEXT NOT NULL REFERENCES push_subscriptions (id) ON DELETE CASCADE,
    attempts INTEGER NOT NULL DEFAULT 0,
    next_attempt_at TEXT NOT NULL,
    claimed_at TEXT,
    claim_token TEXT,
    created_at TEXT NOT NULL,
    UNIQUE (message_id, subscription_id)
);

CREATE INDEX push_message_jobs_ready_idx
    ON push_message_jobs (next_attempt_at, claimed_at, created_at);

CREATE TRIGGER push_message_job_insert
AFTER INSERT ON messages
WHEN NEW.recalled_at IS NULL
BEGIN
    INSERT INTO push_message_jobs (
        id, message_id, recipient_id, subscription_id, next_attempt_at, created_at
    )
    SELECT NEW.id || ':' || subscription.id,
           NEW.id,
           member.user_id,
           subscription.id,
           NEW.created_at,
           NEW.created_at
    FROM chats AS chat
    JOIN chat_members AS member
      ON member.room_id = chat.id AND member.status = 'active'
    JOIN push_subscriptions AS subscription
      ON subscription.user_id = member.user_id
    WHERE chat.id = NEW.room_id
      AND chat.deleted_at IS NULL
      AND chat.locked_at IS NULL
      AND (NEW.sender_id IS NULL OR member.user_id <> NEW.sender_id)
    ON CONFLICT(message_id, subscription_id) DO NOTHING;
END;

CREATE TRIGGER push_message_subscription_account_change
BEFORE UPDATE OF user_id ON push_subscriptions
WHEN OLD.user_id <> NEW.user_id
BEGIN
    DELETE FROM push_message_jobs WHERE subscription_id = OLD.id;
END;
