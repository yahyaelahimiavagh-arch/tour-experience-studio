import '../domain.dart';

/// Conservative receive authorization. Connection alone is not permission.
/// An invalid status closes the local listening gate until a fresh authenticated
/// status arrives. A revoked/closed gate can never be revived.
class ListenerGate {
  bool answerAccepted = false, foreground = true, locallyMuted = false;
  bool _authorized = false, _hostMuted = false, _closed = false;
  ConnectionStatus _connection = ConnectionStatus.connecting;
  bool get listening => !_closed && foreground && answerAccepted &&
    _authorized && !_hostMuted && !locallyMuted && _connection == ConnectionStatus.connected;

  void connection(ConnectionStatus value) {
    if (_connection != value) _authorized = false;
    _connection = value;
  }
  void confirm({required bool answered, required ConnectionStatus connection, required bool muted}) {
    if (_closed) return;
    _authorized = answered && connection == ConnectionStatus.connected;
    _hostMuted = muted;
  }
  void statusLost() { _authorized = false; }
  void close() { _closed = true; _authorized = false; }
}

/// One explicit foreground attempt; a later resume does not revive an
/// in-flight operation invalidated by true background or disposal.
class PilotStartGate {
  int _generation = 0;
  bool _foreground = true, _disposed = false;
  int begin() {
    if (!_foreground || _disposed) throw StateError('Not in foreground');
    return ++_generation;
  }
  void foreground(bool value, {bool invalidate = true}) {
    _foreground = value;
    if (!value && invalidate) _generation++;
  }
  bool allows(int generation) => !_disposed && _foreground && _generation == generation;
  void cancel() { _generation++; }
  void dispose() { _disposed = true; _generation++; }
}
