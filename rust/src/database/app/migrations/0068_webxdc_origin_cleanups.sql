-- Origins whose web storage the platform layer still has to clear.
--
-- An app may keep its whole state in localStorage or IndexedDB, which no
-- database delete reaches. Instances also disappear without Flutter running:
-- an unplayed game expiring in a background run, a cleared chat, a deleted
-- group. Every such delete leaves its origin here until Flutter has cleared it.
CREATE TABLE webxdc_origin_cleanups (
    origin_token TEXT NOT NULL PRIMARY KEY
);

CREATE TRIGGER webxdc_origin_cleanup
AFTER DELETE ON webxdc_instances
BEGIN
    INSERT OR IGNORE INTO webxdc_origin_cleanups(origin_token)
    VALUES (OLD.origin_token);
END;
