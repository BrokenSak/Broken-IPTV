/// Whether a video is open in the player right now.
///
/// The cross-device sync uses it as a veto: nothing may compete with a running
/// stream for the connection. The pending changes go up when the player closes,
/// or when the app is left (there the stream is stopped, and on a TV box the
/// process may never come back).
///
/// A plain flag rather than a provider: the player sets it from initState /
/// dispose, and nothing needs to rebuild when it changes.
class PlaybackActivity {
  static bool active = false;
}
