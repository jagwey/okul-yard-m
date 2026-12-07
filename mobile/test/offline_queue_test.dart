import 'package:flutter_test/flutter_test.dart';
import 'package:studysync_mobile/models/studysync_models.dart';
import 'package:studysync_mobile/services/offline_queue.dart';

void main() {
  test('OfflineSyncQueue enqueue, exponential backoff ve JSON kalıcılığı', () {
    final t0 = DateTime.utc(2026, 12, 7, 10, 0, 0);
    final queue = OfflineSyncQueue(
      baseDelay: const Duration(seconds: 30),
      maxDelay: const Duration(minutes: 30),
    );

    queue.enqueue(
      id: 'item-1',
      filePath: '/storage/emulated/0/Notes/mat.nsa',
      courseName: 'Diferansiyel Denklemler',
      now: t0,
    );

    expect(queue.nextDueItems(now: t0).length, 1);

    // 1. başarısızlık -> +30 saniye
    final retry1 = queue.markRetryWithBackoff(
      'item-1',
      error: 'Ağ bağlantısı yok',
      now: t0,
    );
    expect(retry1.attemptCount, 1);
    expect(retry1.status, SyncStatus.retryScheduled);
    expect(retry1.nextAttemptAt, t0.add(const Duration(seconds: 30)));
    expect(queue.nextDueItems(now: t0.add(const Duration(seconds: 10))), isEmpty);
    expect(queue.nextDueItems(now: t0.add(const Duration(seconds: 30))).length, 1);

    // 2. başarısızlık -> +60 saniye
    final retry2 = queue.markRetryWithBackoff(
      'item-1',
      error: 'Timeout',
      now: t0.add(const Duration(seconds: 30)),
    );
    expect(retry2.attemptCount, 2);
    expect(retry2.nextAttemptAt, t0.add(const Duration(seconds: 90)));

    // JSON round-trip
    final serialized = queue.toJsonString();
    final restored = OfflineSyncQueue();
    restored.loadFromJsonString(serialized);
    expect(restored.items.length, 1);
    expect(restored.items.first.attemptCount, 2);

    // 401 oturum düşmesi durumu
    final expired = restored.markAuthExpired('item-1', error: 'HTTP 401');
    expect(expired.status, SyncStatus.authExpired);
    expect(restored.nextDueItems(now: t0.add(const Duration(hours: 1))), isEmpty);

    // Tamamlama
    restored.markCompleted('item-1');
    expect(restored.items.first.status, SyncStatus.completed);
  });
}
