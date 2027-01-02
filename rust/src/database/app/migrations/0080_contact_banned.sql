-- The server refused a message because this contact is banned, or named them
-- when asked about open contact requests. Unlike account_deleted this can end:
-- the next message that gets through clears it.
ALTER TABLE contacts ADD COLUMN banned INTEGER NOT NULL DEFAULT 0
    CHECK (banned IN (0, 1));
