import '../../core/models/room_models.dart';

enum SyncActionType {
  none,
  smoothSpeedUp,
  smoothSlowDown,
  hardSeek,
}

class SyncDecision {
  final SyncActionType action;
  final double targetPositionSec;
  final double driftSec;
  final double targetRate;

  const SyncDecision({
    required this.action,
    required this.targetPositionSec,
    required this.driftSec,
    required this.targetRate,
  });
}

/// Pure Smooth Drift Correction algorithm.
///
/// - |drift| < 0.3s      -> keep normal 1.0x speed (avoid micro-jitter).
/// - 0.3s..2.5s behind   -> gently accelerate to 1.05x to catch up smoothly.
/// - 0.3s..2.5s ahead    -> gently decelerate to 0.95x to let others catch up.
/// - |drift| > 2.5s      -> perform a direct seek to the target timestamp.
class SmoothSyncEngine {
  static const double deadbandSec = 0.30;
  static const double hardSeekThresholdSec = 2.50;
  static const double catchUpRate = 1.05;
  static const double slowDownRate = 0.95;

  /// Projects where the room's playback should be right now in seconds.
  static double computeTargetPositionSec(
    PlaybackStateModel remoteState,
    int estimatedServerNowMs,
  ) {
    if (!remoteState.isPlaying) {
      return remoteState.positionSec;
    }
    final elapsedSec =
        ((estimatedServerNowMs - remoteState.updatedAtMs) / 1000.0)
            .clamp(0.0, 36000.0);
    return remoteState.positionSec + elapsedSec;
  }

  /// Evaluates the local player position against the room's projected position.
  static SyncDecision evaluate({
    required double localPositionSec,
    required PlaybackStateModel remoteState,
    required int estimatedServerNowMs,
  }) {
    final targetPos = computeTargetPositionSec(remoteState, estimatedServerNowMs);
    // Positive drift means local player is behind the room.
    final drift = targetPos - localPositionSec;
    final absDrift = drift.abs();

    if (!remoteState.isPlaying) {
      if (absDrift > 0.5) {
        return SyncDecision(
          action: SyncActionType.hardSeek,
          targetPositionSec: targetPos,
          driftSec: drift,
          targetRate: 1.0,
        );
      }
      return SyncDecision(
        action: SyncActionType.none,
        targetPositionSec: targetPos,
        driftSec: drift,
        targetRate: 1.0,
      );
    }

    if (absDrift < deadbandSec) {
      return SyncDecision(
        action: SyncActionType.none,
        targetPositionSec: targetPos,
        driftSec: drift,
        targetRate: 1.0,
      );
    }

    if (absDrift <= hardSeekThresholdSec) {
      if (drift > 0) {
        return SyncDecision(
          action: SyncActionType.smoothSpeedUp,
          targetPositionSec: targetPos,
          driftSec: drift,
          targetRate: catchUpRate,
        );
      } else {
        return SyncDecision(
          action: SyncActionType.smoothSlowDown,
          targetPositionSec: targetPos,
          driftSec: drift,
          targetRate: slowDownRate,
        );
      }
    }

    return SyncDecision(
      action: SyncActionType.hardSeek,
      targetPositionSec: targetPos,
      driftSec: drift,
      targetRate: 1.0,
    );
  }
}
