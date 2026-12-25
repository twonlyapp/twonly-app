-- Whether the member's live typing announcement (`last_type_indicator`) is a
-- voice message being recorded rather than text being typed.
ALTER TABLE group_members ADD COLUMN recording_audio INTEGER NOT NULL DEFAULT 0
    CHECK (recording_audio IN (0, 1));
