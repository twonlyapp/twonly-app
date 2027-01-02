-- The group server has to be asked again once it is reachable: the last answer
-- was missing, or came from a proxy in front of it.
ALTER TABLE groups ADD COLUMN refresh_pending INTEGER NOT NULL DEFAULT 0
    CHECK (refresh_pending IN (0, 1));

-- The version this user left the group with. NULL again once the server's list
-- was seen without them, so that only then a list naming them counts.
ALTER TABLE groups ADD COLUMN left_in_version INTEGER;

-- How many keys may change the group that belong to none of its admins.
ALTER TABLE groups ADD COLUMN unknown_admin_keys INTEGER NOT NULL DEFAULT 0;

-- The version a member's goodbye names, which tells whose departure it is.
ALTER TABLE group_members ADD COLUMN left_in_version INTEGER;

-- A proxy answering 404 while the server restarted made apps mark groups as
-- left. Each of them is checked once.
UPDATE groups SET refresh_pending = 1 WHERE left_group = 1 AND is_direct_chat = 0;
