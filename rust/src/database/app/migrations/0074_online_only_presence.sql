-- An online-only envelope, a typing indicator for example, is sent once and
-- then forgotten: it is never retried, never handed to the background outbox,
-- and its receipt is deleted whatever the outcome of that one attempt.
ALTER TABLE receipts ADD COLUMN online_only INTEGER NOT NULL DEFAULT 0
    CHECK (online_only IN (0, 1));

-- The sender's own timestamp, in milliseconds, of the member's last chat-open
-- or typing announcement. For an online-only announcement `last_chat_opened`
-- and `last_type_indicator` hold when it arrived here, which is what decides
-- how long it is shown, so they cannot be compared with the sender's clock.
-- This column only orders the sender's announcements against each other, so a
-- close that was overtaken by a newer open cannot hide it again.
ALTER TABLE group_members ADD COLUMN last_presence_sent_at INTEGER;
