import 'dart:math';

/// Explicit voice call state machine (state machine first, waveform orb second).
enum VoiceCallState {
  idle,
  connecting,
  listening,
  thinking,
  speaking,
  cooldown429,
  error,
}

/// Manages call states, safe barge-in transitions, and one-pole amplitude
/// smoothing (28 stable waveform bars at 10–30 Hz without layout jumping).
class VoiceWaveformFilter {
  VoiceWaveformFilter({this.barCount = 28, this.alpha = 0.35})
      : _bars = List<double>.filled(barCount, 0.0, growable: true);

  final int barCount;
  final double alpha;
  double _smoothed = 0.0;
  final List<double> _bars;

  double get level => _smoothed;
  List<double> get bars => List<double>.unmodifiable(_bars);

  double pushSample(double rawLevel, VoiceCallState state) {
    final reactive =
        state == VoiceCallState.listening || state == VoiceCallState.speaking;
    if (!reactive) {
      _smoothed = 0.0;
      _bars.add(0.0);
      if (_bars.length > barCount) {
        _bars.removeAt(0);
      }
      return 0.0;
    }
    final clamped = rawLevel.clamp(0.0, 1.0);
    _smoothed = _smoothed + (clamped - _smoothed) * alpha;
    _bars.add(_smoothed);
    if (_bars.length > barCount) {
      _bars.removeAt(0);
    }
    return _smoothed;
  }

  void clear() {
    _smoothed = 0.0;
    _bars
      ..clear()
      ..addAll(List<double>.filled(barCount, 0.0));
  }

  double pseudoSpeakingPulse(double phase) =>
      (0.35 + 0.45 * sin(phase * 3.1).abs()).clamp(0.0, 1.0);
}
