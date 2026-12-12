-- A story row stays out of its chat until somebody saves it; from then on it
-- shows in the chat like any other message. Saving it is therefore a change
-- to the chat, on the side that saved it and on the side that posted it, and
-- brings back the chat if it was archived or hidden, as a new message does
-- (see chat_message_unarchive). Receiving or reacting to a story does not.
CREATE TRIGGER saved_story_unarchive
AFTER UPDATE OF media_stored ON messages
WHEN NEW.is_story = 1 AND NEW.media_stored = 1 AND OLD.media_stored = 0
BEGIN
    UPDATE groups
    SET archived = 0, deleted_content = 0
    WHERE group_id = NEW.group_id
      AND (archived = 1 OR deleted_content = 1);
END;
