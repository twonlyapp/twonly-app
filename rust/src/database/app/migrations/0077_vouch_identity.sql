-- A vouch is about one identity key, learned from one announcement. Without
-- recording both, replacing an announced user's key moved every existing vouch
-- to the new key, and withdrawing a vouch missed users who had re-announced.
ALTER TABLE user_discovery_user_relations ADD COLUMN public_id INTEGER;
ALTER TABLE user_discovery_user_relations ADD COLUMN public_key BLOB;

-- Orders what a contact said about one user across that user's announcements.
ALTER TABLE user_discovery_user_relations
    ADD COLUMN promotion_version INTEGER NOT NULL DEFAULT 0;
ALTER TABLE user_discovery_other_promotions
    ADD COLUMN promotion_version INTEGER NOT NULL DEFAULT 0;

-- Builds up to 0.9.3 skipped recalls but still recorded their version, so any
-- vouch held now may have been withdrawn without a trace. Senders do not repeat
-- a recall to someone asking from scratch: existing vouches keep no key and so
-- stop counting, those waiting for their announcement are cleared, and the
-- replayed promotions restore the ones that still stand.
UPDATE contacts SET user_discovery_version = NULL
WHERE user_id IN (
    SELECT from_contact_id FROM user_discovery_user_relations
    WHERE public_key_verified_timestamp IS NOT NULL
      AND from_contact_id != announced_user_id
    UNION
    SELECT from_contact_id FROM user_discovery_other_promotions
    WHERE public_key_verified_timestamp IS NOT NULL
);
UPDATE user_discovery_other_promotions SET public_key_verified_timestamp = NULL;

DROP VIEW valid_discovery_verifications;
CREATE VIEW valid_discovery_verifications AS
SELECT ur.* FROM user_discovery_user_relations ur
JOIN user_discovery_announced_users announced
  ON announced.announced_user_id = ur.announced_user_id
WHERE ur.announced_user_id != ur.from_contact_id
  AND ur.public_key_verified_timestamp IS NOT NULL
  AND length(ur.public_key) > 0
  AND announced.session_identity_key = ur.public_key
  AND EXISTS (
      SELECT 1 FROM direct_key_verifications verifier
      JOIN contacts c ON c.user_id = verifier.contact_id
      WHERE verifier.contact_id = ur.from_contact_id
        AND c.blocked = 0 AND c.deleted_by_user = 0 AND c.account_deleted = 0
  );

-- Sharing a contact used to count as vouching for them, although the sender
-- never said they had verified the key. Rows written before the sender stated
-- it, including those a legacy import adds later, keep the default and do not
-- count.
ALTER TABLE key_verifications ADD COLUMN attested INTEGER NOT NULL DEFAULT 0
    CHECK (attested IN (0, 1));

DROP VIEW valid_key_verifications;
CREATE VIEW valid_key_verifications AS
SELECT * FROM direct_key_verifications
UNION ALL
SELECT kv.* FROM key_verifications kv
WHERE kv.type = 'contactSharedByVerified'
  AND kv.attested = 1
  AND kv.verified_by != kv.contact_id
  AND EXISTS (
      SELECT 1 FROM direct_key_verifications verifier
      JOIN contacts c ON c.user_id = verifier.contact_id
      WHERE verifier.contact_id = kv.verified_by
        AND c.blocked = 0 AND c.deleted_by_user = 0 AND c.account_deleted = 0
  )
  AND kv.verification_id = (
      SELECT MIN(other.verification_id) FROM key_verifications other
      WHERE other.contact_id = kv.contact_id AND other.type = kv.type
        AND other.verified_by = kv.verified_by AND other.attested = 1
  );
