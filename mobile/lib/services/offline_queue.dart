import 'dart:convert';
import 'dart:math' as math;

import '../models/studysync_models.dart';

/// Offline-first senkronizasyon kuyruğu (exponential backoff + JSON serileştirme).
class OfflineSyncQueue {
  OfflineSyncQueue({
    this.baseDelay = const Duration(seconds: 30),
    this.maxDelay = const Duration(hours: 2),
  });

  final Duration baseDelay;
  final Duration maxDelay;
  final List<SyncQueueItem> _items = <SyncQueueItem>[];

  List<SyncQueueItem> get items => List<SyncQueueItem>.unmodifiable(_items);

  SyncQueueItem enqueue({
    required String id,
    required String filePath,
    required String courseName,
    DateTime? now,
  }) {
    final existingIdx = _items.indexWhere((SyncQueueItem e) => e.id == id);
    final item = SyncQueueItem(
      id: id,
      filePath: filePath,
      courseName: courseName,
      status: SyncStatus.pending,
      attemptCount: 0,
      nextAttemptAt: now ?? DateTime.now().toUtc(),
    );
    if (existingIdx >= 0) {
      _items[existingIdx] = item;
    } else {
      _items.add(item);
    }
    return item;
  }

  List<SyncQueueItem> nextDueItems({DateTime? now}) {
    final ref = now ?? DateTime.now().toUtc();
    return _items.where((SyncQueueItem item) {
      final isRunnable = item.status == SyncStatus.pending ||
          item.status == SyncStatus.retryScheduled;
      return isRunnable && !item.nextAttemptAt.isAfter(ref);
    }).toList();
  }

  void markCompleted(String id) {
    final idx = _items.indexWhere((SyncQueueItem e) => e.id == id);
    if (idx < 0) return;
    _items[idx] = _items[idx].copyWith(
      status: SyncStatus.completed,
      lastError: '',
    );
  }

  Duration computeBackoffDelay(int attemptCount) {
    final safeAttempt = math.max(1, attemptCount);
    final factor = 1 << math.min(safeAttempt - 1, 10);
    final rawMs = baseDelay.inMilliseconds * factor;
    final clampedMs = math.min(rawMs, maxDelay.inMilliseconds);
    return Duration(milliseconds: clampedMs);
  }

  SyncQueueItem markRetryWithBackoff(
    String id, {
    required String error,
    DateTime? now,
  }) {
    final idx = _items.indexWhere((SyncQueueItem e) => e.id == id);
    if (idx < 0) {
      throw StateError('Kuyruk öğesi bulunamadı: $id');
    }
    final current = _items[idx];
    final nextAttempt = current.attemptCount + 1;
    final delay = computeBackoffDelay(nextAttempt);
    final ref = now ?? DateTime.now().toUtc();
    final updated = current.copyWith(
      status: SyncStatus.retryScheduled,
      attemptCount: nextAttempt,
      nextAttemptAt: ref.add(delay),
      lastError: error,
    );
    _items[idx] = updated;
    return updated;
  }

  SyncQueueItem markAuthExpired(String id, {String? error}) {
    final idx = _items.indexWhere((SyncQueueItem e) => e.id == id);
    if (idx < 0) {
      throw StateError('Kuyruk öğesi bulunamadı: $id');
    }
    final updated = _items[idx].copyWith(
      status: SyncStatus.authExpired,
      lastError: error ?? 'LMS oturumu sona erdi',
    );
    _items[idx] = updated;
    return updated;
  }

  String toJsonString() {
    return jsonEncode(_items.map((SyncQueueItem e) => e.toJson()).toList());
  }

  void loadFromJsonString(String rawJson) {
    final decoded = jsonDecode(rawJson) as List<dynamic>;
    _items
      ..clear()
      ..addAll(
        decoded
            .whereType<Map<String, dynamic>>()
            .map(SyncQueueItem.fromJson),
      );
  }
}
