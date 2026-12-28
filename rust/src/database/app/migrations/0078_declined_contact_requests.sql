-- People whose contact request the user declined, and when (Unix seconds).
-- Their new requests are ignored for a while. The row is removed when the user
-- sends them a request.
CREATE TABLE declined_contact_requests (
    contact_id INTEGER NOT NULL PRIMARY KEY REFERENCES contacts(user_id) ON DELETE CASCADE,
    declined_at INTEGER NOT NULL
);
