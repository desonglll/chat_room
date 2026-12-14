ALTER TABLE push_subscriptions
    ADD COLUMN transport TEXT NOT NULL DEFAULT 'web_push'
    CHECK (transport IN ('web_push', 'fcm', 'apns'));

ALTER TABLE push_subscriptions
    ADD COLUMN device_platform TEXT NOT NULL DEFAULT 'web';

CREATE INDEX push_subscriptions_user_transport_idx
    ON push_subscriptions (user_id, transport);
