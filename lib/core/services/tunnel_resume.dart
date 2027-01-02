/// A single in-memory intent for the current channel. A positive ready event
/// is insufficient on its own: the old player must have finished stopping,
/// the screen must be visible, and any route change must have finished.
enum TunnelResumeAction { wait, play, hold }

class TunnelResume {
  bool _pending = false, _automatic = false;
  bool get pending => _pending;
  bool get wantsPlay => _pending && _automatic;

  bool begin({required bool automatic}) {
    if (_pending) return false;
    _pending = true;
    _automatic = automatic;
    return true;
  }

  void reset() {
    _pending = _automatic = false;
  }

  void requestPlay() {
    if (_pending) _automatic = true;
  }

  void hold() {
    if (_pending) _automatic = false;
  }

  TunnelResumeAction take({
    required bool verified,
    required bool foreground,
    required bool stopped,
    required bool busy,
    bool stopConfirmed = true,
  }) {
    if (!_pending || !verified || !foreground || !stopped || busy) {
      return TunnelResumeAction.wait;
    }
    _pending = false;
    return _automatic && stopConfirmed
        ? TunnelResumeAction.play
        : TunnelResumeAction.hold;
  }
}
