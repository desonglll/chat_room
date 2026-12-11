ALTER TABLE chats ADD COLUMN locked_by TEXT;
ALTER TABLE chats ADD COLUMN lock_scope TEXT;
UPDATE chats SET lock_scope = 'system' WHERE locked_at IS NOT NULL AND lock_scope IS NULL;
