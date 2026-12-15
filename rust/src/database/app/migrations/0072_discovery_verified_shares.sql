-- Shares known to rebuild the announced user's announcement (an encoded
-- `VerifiedAnnouncementShares`). A promotion naming an announced user is only
-- believed when its share fits these: anyone who has seen the public id could
-- otherwise claim to know the user.
ALTER TABLE user_discovery_announced_users ADD COLUMN verified_shares BLOB;

-- Direct contacts re-send their announcement once asked from scratch, which
-- fills the column for them and re-checks the promotions already held.
UPDATE contacts SET user_discovery_version = NULL
WHERE user_id IN (SELECT announced_user_id FROM user_discovery_announced_users);
