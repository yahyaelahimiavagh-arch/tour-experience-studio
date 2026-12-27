enum SessionRole { director, contributor, guest }

enum SessionMode { localNetwork, online }

enum SessionStatus { created, active, ending, ended }

enum ConnectionStatus { disconnected, connecting, connected, reconnecting, failed }

enum CueStatus { idle, detected, pendingApproval, active, completed, skipped }

enum MediaSourceStatus { requested, approved, available, onAir, stopped, revoked }

enum SessionAction {
  subscribe,
  manageSession,
  controlCue,
  approveSource,
  selectProgram,
  requestCamera,
}

/// A local UI capability hint only. Actual publishing authorization must
/// be validated by the future session authority.
bool rolePermits(SessionRole role, SessionAction action) {
  return switch (role) {
    SessionRole.director => true,
    SessionRole.contributor =>
      action == SessionAction.subscribe || action == SessionAction.requestCamera,
    SessionRole.guest => action == SessionAction.subscribe,
  };
}

String roleLabel(SessionRole role) => switch (role) {
  SessionRole.director => 'Director',
  SessionRole.contributor => 'Assistant',
  SessionRole.guest => 'Guest',
};
