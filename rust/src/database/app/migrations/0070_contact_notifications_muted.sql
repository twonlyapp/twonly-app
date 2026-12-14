-- A muted contact still delivers messages, but nothing they send raises a
-- notification on this device. Only this device knows; the contact is not
-- told.
ALTER TABLE contacts ADD COLUMN notifications_muted INTEGER NOT NULL DEFAULT 0
    CHECK (notifications_muted IN (0, 1));
