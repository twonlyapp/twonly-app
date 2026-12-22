/// Month labels are formatted by Flutter in the reader's locale/time zone.
#[derive(Debug, Clone)]

pub struct MockGalleryItem {
    pub media_id: String,
    pub created_at: i64,
    pub month: String,
}

/// A media message in the mock media chat, received from the mock contact or
/// sent by the user, for trying out the media viewers and the send states.
/// The image file itself is written by Flutter, which knows where media files
/// live.
#[derive(Debug, Clone)]
pub struct MockMediaMessage {
    pub media_id: String,
    pub message_id: String,
    pub created_at: i64,
    /// The memories month label; only stored media shows in memories.
    pub month: String,
    /// Part of the sender's story instead of a snap sent to the chat.
    pub is_story: bool,
    /// Already opened and saved in the chat, so it shows there as an image.
    /// Otherwise it waits unopened, as if just downloaded.
    pub stored: bool,
    /// Sent by the user to the mock contact instead of received from it.
    pub outgoing: bool,
    /// For sent media only: how far its upload got, such as `uploaded` or
    /// `uploadLimitReached`. Mock media is never really uploaded, so it keeps
    /// this state.
    pub upload_state: Option<String>,
}
