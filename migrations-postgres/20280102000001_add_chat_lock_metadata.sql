ALTER TABLE chats ADD COLUMN IF NOT EXISTS locked_by UUID REFERENCES users(id) ON DELETE SET NULL;
ALTER TABLE chats ADD COLUMN IF NOT EXISTS lock_scope TEXT;
UPDATE chats SET lock_scope = 'system' WHERE locked_at IS NOT NULL AND lock_scope IS NULL;
