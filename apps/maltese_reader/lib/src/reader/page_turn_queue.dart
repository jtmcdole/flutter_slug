import 'dart:math' as math;

/// Spring parameters for a page-turn settle animation.
final class TurnSpringProfile {
  /// Creates a critically damped spring profile.
  const TurnSpringProfile({
    required this.stiffness,
    required this.dampingRatio,
    required this.minVelocity,
  });

  /// Spring stiffness coefficient (`280..3000`).
  final double stiffness;

  /// Damping ratio (`1.0` = critically damped, zero bounce).
  final double dampingRatio;

  /// Minimum normalized launch velocity along curl progress `t`.
  final double minVelocity;
}

/// Outcome returned by [PageTurnQueue.requestTurn] describing what the
/// animation controller should do next.
enum TurnRequestAction {
  /// Turn cannot proceed (already at book start/end boundary).
  ignored,

  /// Start a fresh animated turn from `progress ~ 0` to `1.0`.
  startNew,

  /// An active turn in the same direction is already running; accelerate it
  /// toward `1.0` and dequeue the newly queued step(s) upon completion.
  accelerateCurrent,

  /// Reversed an in-flight completing turn back toward `0.0` (cancel to origin).
  reverseCurrentToZero,

  /// Cancelled one pending queued turn without altering the active turn.
  decrementedQueue,
}

/// Pure-Dart state machine managing rapid page-turn queuing, direction
/// reversal, and progressive spring acceleration for both 1-up and 2-up modes.
final class PageTurnQueue {
  /// Creates a rapid page-turn queue.
  PageTurnQueue({
    this.maxQueuedTurns = 4,
    this.rapidWindowMs = 600,
    this.maxStreak = 4,
  });

  /// Maximum turns buffered behind the currently animating turn.
  final int maxQueuedTurns;

  /// Time window in milliseconds within which consecutive inputs escalate speed.
  final int rapidWindowMs;

  /// Maximum streak acceleration tier (`0..4`).
  final int maxStreak;

  int _queuedDelta = 0;

  /// Pending turns waiting behind the currently animating turn.
  /// Positive = forward turns, negative = backward turns.
  int get queuedDelta => _queuedDelta;

  int _streak = 0;

  /// Current consecutive rapid-input streak count.
  int get streak => _streak;

  int? _lastInputMs;
  bool? _lastDirectionBackward;

  /// Critically damped spring profiles indexed by speed level `0..4`.
  static const List<TurnSpringProfile> _profiles = [
    TurnSpringProfile(stiffness: 280.0, dampingRatio: 1.0, minVelocity: 2.4),
    TurnSpringProfile(stiffness: 650.0, dampingRatio: 1.0, minVelocity: 5.0),
    TurnSpringProfile(stiffness: 1200.0, dampingRatio: 1.0, minVelocity: 8.0),
    TurnSpringProfile(stiffness: 2000.0, dampingRatio: 1.0, minVelocity: 11.5),
    TurnSpringProfile(stiffness: 3000.0, dampingRatio: 1.0, minVelocity: 15.0),
  ];

  /// Current acceleration tier in `[0 .. maxStreak]`.
  int get speedLevel => math.max(_streak, _queuedDelta.abs()).clamp(0, 4);

  /// Active spring profile matching the current rapid-turn pace.
  TurnSpringProfile get currentProfile => _profiles[speedLevel];

  /// Effective logical index accounting for an in-flight completing turn plus
  /// any queued turns.
  int projectedIndex({
    required int currentIndex,
    required bool activeCompletingTurn,
    required bool activeBackward,
  }) {
    final activeDelta = activeCompletingTurn ? (activeBackward ? -1 : 1) : 0;
    return currentIndex + activeDelta + _queuedDelta;
  }

  /// Records a directional turn request (keyboard arrow, wheel, or `<` / `>`).
  TurnRequestAction requestTurn({
    required bool backward,
    required int currentIndex,
    required int maxIndex,
    required bool isAnimating,
    required bool activeCompletingTurn,
    required bool activeBackward,
    required int nowMs,
  }) {
    if (maxIndex <= 0) return .ignored;

    final step = backward ? -1 : 1;

    if (isAnimating && activeCompletingTurn) {
      final activeStep = activeBackward ? -1 : 1;
      if (step == activeStep) {
        final projected = projectedIndex(
          currentIndex: currentIndex,
          activeCompletingTurn: true,
          activeBackward: activeBackward,
        );
        final nextProjected = projected + step;
        if (nextProjected < 0 || nextProjected > maxIndex) {
          return .ignored;
        }
        if (_queuedDelta.abs() < maxQueuedTurns) {
          _queuedDelta += step;
        }
        _bumpStreak(backward: backward, nowMs: nowMs);
        return .accelerateCurrent;
      }

      if (_queuedDelta != 0 && _queuedDelta.sign == activeStep) {
        _queuedDelta -= activeStep;
        _streak = 0;
        _lastInputMs = nowMs;
        _lastDirectionBackward = backward;
        return .decrementedQueue;
      }
      _queuedDelta = 0;
      _streak = 0;
      _lastInputMs = nowMs;
      _lastDirectionBackward = backward;
      return .reverseCurrentToZero;
    }

    final nextIndex = currentIndex + step;
    if (nextIndex < 0 || nextIndex > maxIndex) {
      return .ignored;
    }

    _queuedDelta = 0;
    _bumpStreak(backward: backward, nowMs: nowMs);
    return .startNew;
  }

  /// Pops the next queued turn direction (`true` = backward, `false` = forward)
  /// once an active turn finishes, or `null` when empty or at boundaries.
  bool? dequeueNext({required int currentIndex, required int maxIndex}) {
    if (_queuedDelta == 0) return null;
    final backward = _queuedDelta < 0;
    final step = backward ? -1 : 1;
    final nextIndex = currentIndex + step;
    if (nextIndex < 0 || nextIndex > maxIndex) {
      _queuedDelta = 0;
      return null;
    }
    _queuedDelta -= step;
    return backward;
  }

  /// Records a manual drag release completing a turn so rapid successive swipes
  /// also benefit from progressive spring acceleration.
  void noteSwipeCompletion({required bool backward, required int nowMs}) {
    _queuedDelta = 0;
    _bumpStreak(backward: backward, nowMs: nowMs);
  }

  /// Clears any pending queued turns (e.g. when mode changes or drag starts).
  void clearQueue() {
    _queuedDelta = 0;
  }

  /// Resets both queue and streak completely.
  void reset() {
    _queuedDelta = 0;
    _streak = 0;
    _lastInputMs = null;
    _lastDirectionBackward = null;
  }

  void _bumpStreak({required bool backward, required int nowMs}) {
    final prevMs = _lastInputMs;
    if (prevMs != null &&
        _lastDirectionBackward == backward &&
        (nowMs - prevMs) <= rapidWindowMs) {
      _streak = math.min(maxStreak, _streak + 1);
    } else {
      _streak = 0;
    }
    _lastInputMs = nowMs;
    _lastDirectionBackward = backward;
  }
}
