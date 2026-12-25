-- When the newest of our own messages this member has opened was sent. The
-- chat's deletion timer removes opened messages together with their
-- `openedAt` actions, so without this nothing would show later that a member
-- opened newer messages and left an older one unopened.
ALTER TABLE group_members ADD COLUMN newest_opened_message_at INTEGER;

UPDATE group_members
SET newest_opened_message_at = (
    SELECT MAX(m.created_at)
    FROM message_actions a
    JOIN messages m ON m.message_id = a.message_id
    WHERE a.contact_id = group_members.contact_id
        AND a.type = 'openedAt'
        AND m.group_id = group_members.group_id
        AND m.sender_id IS NULL
        AND m.is_story = 0
        AND m.is_widget_media = 0
);
