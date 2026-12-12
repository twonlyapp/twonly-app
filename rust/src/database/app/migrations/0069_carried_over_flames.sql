-- A streak carried over from another app, such as Snapchat. Set once per
-- direct chat, on whichever side imported it and on the peer that received
-- the forced sync, so neither side can import a second time.
ALTER TABLE groups ADD COLUMN carried_over_days INTEGER;
