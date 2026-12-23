-- Lets private prekeys be deleted once nothing can still arrive for them.
--
-- `retired_at` (unix seconds) is set when a newer bundle was published. Keys
-- that exist already start without it, so they get the full grace period too.
ALTER TABLE signal_pre_keys ADD COLUMN retired_at INTEGER;
ALTER TABLE signal_signed_pre_keys ADD COLUMN retired_at INTEGER;
ALTER TABLE signal_kyber_pre_keys ADD COLUMN retired_at INTEGER;

-- One-time Kyber keys are deleted after their first use. For keys created
-- before this migration it is not known whether they are, so they count as
-- reusable and only go once retired.
ALTER TABLE signal_kyber_pre_keys ADD COLUMN one_time INTEGER NOT NULL DEFAULT 0;

-- The sessions opened with a reusable Kyber key. Opening another one with the
-- same base key is a replay.
CREATE TABLE IF NOT EXISTS signal_kyber_base_keys (
    kyber_pre_key_id INTEGER NOT NULL,
    signed_pre_key_id INTEGER NOT NULL,
    base_key BLOB NOT NULL,
    name TEXT NOT NULL,
    PRIMARY KEY (kyber_pre_key_id, signed_pre_key_id, base_key)
);
