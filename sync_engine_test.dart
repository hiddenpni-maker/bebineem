import 'package:flutter_test/flutter_test.dart';
import 'package:bebineem/core/models/room_models.dart';
import 'package:bebineem/features/player/sync_engine.dart';

void main() {
  group('SmoothSyncEngine', () {
    test('ignores micro drift under 0.3s', () {
      const state = PlaybackStateModel(
        isPlaying: true,
        positionSec: 100.0,
        updatedAtMs: 10000,
      );
      final decision = SmoothSyncEngine.evaluate(
        localPositionSec: 99.85,
        remoteState: state,
        estimatedServerNowMs: 10000,
      );
      expect(decision.action, SyncActionType.none);
      expect(decision.targetRate, 1.0);
    });

    test('speeds up smoothly to 1.05x when behind by 0.8s', () {
      const state = PlaybackStateModel(
        isPlaying: true,
        positionSec: 100.0,
        updatedAtMs: 10000,
      );
      final decision = SmoothSyncEngine.evaluate(
        localPositionSec: 99.2,
        remoteState: state,
        estimatedServerNowMs: 10000,
      );
      expect(decision.action, SyncActionType.smoothSpeedUp);
      expect(decision.targetRate, 1.05);
    });

    test('slows down smoothly to 0.95x when ahead by 1.0s', () {
      const state = PlaybackStateModel(
        isPlaying: true,
        positionSec: 100.0,
        updatedAtMs: 10000,
      );
      final decision = SmoothSyncEngine.evaluate(
        localPositionSec: 101.0,
        remoteState: state,
        estimatedServerNowMs: 10000,
      );
      expect(decision.action, SyncActionType.smoothSlowDown);
      expect(decision.targetRate, 0.95);
    });

    test('triggers hard seek when drift exceeds 2.5s', () {
      const state = PlaybackStateModel(
        isPlaying: true,
        positionSec: 120.0,
        updatedAtMs: 10000,
      );
      final decision = SmoothSyncEngine.evaluate(
        localPositionSec: 110.0,
        remoteState: state,
        estimatedServerNowMs: 10000,
      );
      expect(decision.action, SyncActionType.hardSeek);
      expect(decision.targetPositionSec, 120.0);
    });
  });
}
