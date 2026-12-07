// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../models/studysync_models.dart';
import '../theme/app_theme.dart';

class HomeDashboardScreen extends StatelessWidget {
  const HomeDashboardScreen({
    super.key,
    required this.bundle,
    required this.queueItems,
    required this.lmsAuthExpired,
    required this.expiredUniversityName,
    required this.onRenewLmsSession,
    required this.onOpenStudentPack,
    required this.onPushNotebookLm,
    required this.onPickSafFolder,
  });

  final StudyBundle bundle;
  final List<SyncQueueItem> queueItems;
  final bool lmsAuthExpired;
  final String expiredUniversityName;
  final VoidCallback onRenewLmsSession;
  final VoidCallback onOpenStudentPack;
  final VoidCallback onPushNotebookLm;
  final VoidCallback onPickSafFolder;

  @override
  Widget build(BuildContext context) {
    final pendingCount = queueItems
        .where((SyncQueueItem item) => item.status != SyncStatus.completed)
        .length;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: <Widget>[
        if (lmsAuthExpired)
          Card(
            color: Theme.of(context).colorScheme.errorContainer,
            margin: const EdgeInsets.only(bottom: 16),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Row(
                children: <Widget>[
                  Icon(
                    Icons.lock_clock,
                    color: Theme.of(context).colorScheme.onErrorContainer,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          '401 Oturum Süresi Doldu ($expiredUniversityName)',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            color:
                                Theme.of(context).colorScheme.onErrorContainer,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'WebView üzerinden tek tıkla oturumu yenileyin.',
                          style: TextStyle(
                            color:
                                Theme.of(context).colorScheme.onErrorContainer,
                          ),
                        ),
                      ],
                    ),
                  ),
                  FilledButton(
                    key: const Key('renew-lms-btn'),
                    onPressed: onRenewLmsSession,
                    child: const Text('Oturumu Yenile'),
                  ),
                ],
              ),
            ),
          ),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        bundle.courseName,
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                    ),
                    Chip(
                      avatar: const Icon(Icons.bolt, size: 16),
                      label: Text(
                        'Diff %${bundle.diffSavingsPercent.toStringAsFixed(0)} Tasarruf',
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  bundle.feynmanSummary.isNotEmpty
                      ? bundle.feynmanSummary.first
                      : 'Bugünkü ders özeti hazır.',
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: <Widget>[
                    Chip(
                      backgroundColor:
                          StudySyncTheme.homeworkGreen.withValues(alpha: 0.14),
                      label: Text(
                        '${bundle.socraticHomeworks.length} Yeşil Ödev',
                      ),
                    ),
                    Chip(
                      backgroundColor:
                          StudySyncTheme.confusedRed.withValues(alpha: 0.14),
                      label: Text(
                        '${bundle.confusedExplanations.length} Kırmızı Anlatım',
                      ),
                    ),
                    Chip(
                      backgroundColor:
                          StudySyncTheme.formulaBlue.withValues(alpha: 0.14),
                      label: Text(
                        '${bundle.activeRecallCards.length} Recall Kartı',
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  'Hızlı AI & Not Eylemleri',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: <Widget>[
                    FilledButton.icon(
                      onPressed: onPushNotebookLm,
                      icon: const Icon(Icons.auto_stories),
                      label: const Text("Gemini Notebook'a Gönder"),
                    ),
                    OutlinedButton.icon(
                      onPressed: onOpenStudentPack,
                      icon: const Icon(Icons.school),
                      label: const Text('Ücretsiz Öğrenci Gemini Paketi'),
                    ),
                    OutlinedButton.icon(
                      onPressed: onPickSafFolder,
                      icon: const Icon(Icons.folder_open),
                      label: const Text('SAF Klasör İzle'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: ListTile(
            leading: const Icon(Icons.cloud_sync),
            title: const Text('Offline-First Senkronizasyon Kuyruğu'),
            subtitle: Text(
              pendingCount == 0
                  ? 'Tüm notlar senkronize edildi.'
                  : '$pendingCount not arka planda internet bekliyor.',
            ),
            trailing: Text('${queueItems.length} öğe'),
          ),
        ),
      ],
    );
  }
}
