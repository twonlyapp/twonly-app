-- The webxdc app the member has on screen, as named by their last presence
-- announcement. Only current for as long as `last_chat_opened` is: both are
-- set by the same announcement and expire together.
ALTER TABLE group_members ADD COLUMN open_webxdc_instance TEXT;
