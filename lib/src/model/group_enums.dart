const int defaultDeleteMessagesAfterMilliseconds = 1000 * 60 * 60 * 24;

/// The timer of a chat whose messages are never deleted automatically.
///
/// It is an ordinary duration of 100 years rather than a special value such
/// as 0: the deletion queries and app versions that predate this option then
/// keep every message, where 0 would delete them at once.
const int unlimitedDeleteMessagesAfterMilliseconds =
    100 * 365 * Duration.millisecondsPerDay;

bool isUnlimitedChatDeletion(int milliseconds) =>
    milliseconds >= unlimitedDeleteMessagesAfterMilliseconds;

// Persisted enum names must stay compatible with the Rust database.

enum MemberState { normal, admin, leftGroup }

enum GroupActionType {
  createdGroup,
  removedMember,
  addMember,
  leftGroup,
  promoteToAdmin,
  demoteToMember,
  updatedGroupName,
  changeDisplayMaxTime,
  updatedContactUsername,
  updatedContactDisplayName,
  unknownAdminKey,
}
