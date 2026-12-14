-- A muted group still delivers messages, but nothing posted in it raises a
-- notification on this device. Direct chats are muted through their contact
-- (`contacts.notifications_muted`) instead.
ALTER TABLE groups ADD COLUMN notifications_muted INTEGER NOT NULL DEFAULT 0
    CHECK (notifications_muted IN (0, 1));
