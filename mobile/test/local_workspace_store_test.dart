import 'package:flutter_test/flutter_test.dart';
import 'package:studysync_mobile/models/studysync_models.dart';
import 'package:studysync_mobile/services/local_workspace_store.dart';

ParsedNotebook _buildNotebook({
  required List<ParsedPage> pages,
  String title = 'Diferansiyel Denklemler',
}) {
  return ParsedNotebook(
    notebookId: 'nb-mat201',
    title: title,
    sourcePath: '/sdcard/Notes/mat201.nsa',
    sourceFormat: 'noteshelf',
    courseName: 'Diferansiyel Denklemler',
    pages: pages,
  );
}

ParsedPage _page(
  int index, {
  required String hash,
  required String date,
  String text = 'Ders notu',
}) {
  return ParsedPage(
    pageId: 'p$index',
    pageIndex: index,
    sessionDate: date,
    textContent: text,
    contentHash: hash,
    annotations: const <SemanticAnnotation>[
      SemanticAnnotation(
        role: SemanticRole.homeworkTask,
        colorArgb: 0xFF00CC44,
        hueDeg: 140,
        saturation: 0.9,
        value: 0.8,
        bbox: BoundingBox(minX: 10, minY: 10, maxX: 120, maxY: 40),
        textHint: 'Ödev sorusu',
      ),
    ],
  );
}

void main() {
  test('round-trip persistence across LocalWorkspaceStore reload', () async {
    final backend = InMemoryLocalStorage();
    final store = LocalWorkspaceStore(backend: backend);
    await store.load();

    final nb = _buildNotebook(
      pages: <ParsedPage>[
        _page(1, hash: 'h1', date: '2026-12-01', text: 'Ayrılabilir denklemler'),
      ],
    );
    await store.upsertNote(nb);
    await store.saveBundle(
      StudyBundle(
        id: 'b-mat201',
        noteId: 'nb-mat201',
        provider: 'gemini_api',
        courseName: 'Diferansiyel Denklemler',
        generatedAt: DateTime.utc(2026, 12, 7),
        feynmanSummary: const <String>['İntegral çarpanı yöntemi'],
        activeRecallCards: const <ActiveRecallCard>[
          ActiveRecallCard(front: 'Soru 1', back: 'Cevap 1'),
        ],
      ),
    );
    await store.setFlashcardMastery('b-mat201_card_0', FlashcardMastery.known);

    final deadline = LmsDeadline(
      title: 'Ödev 3',
      course: 'MAT201',
      dueAt: DateTime.utc(2026, 12, 14),
      kind: 'homework',
    );
    await store.saveLmsSnapshot(
      <LmsAnnouncement>[
        LmsAnnouncement(
          announcementId: 'ann-1',
          title: 'Hafta 10 Slaytları',
          course: 'MAT201',
          publishedAt: DateTime.utc(2026, 12, 7),
        ),
      ],
      <LmsDeadline>[deadline],
    );
    await store.toggleDeadlineCompleted(deadline.uniqueKey);
    await store.saveExamRecord(
      ExamResultRecord(
        courseName: 'Diferansiyel Denklemler',
        earnedPoints: 85,
        totalPoints: 100,
        categorySummary: '4 soru',
        takenAt: DateTime.utc(2026, 12, 7),
      ),
    );
    await store.updateSettings(
      const AppSettings(
        universityId: 'itu_ninova',
        aiMode: 'notebooklm',
        themePreference: 'dark',
        onboardingCompleted: true,
      ),
    );

    final reloaded = LocalWorkspaceStore(backend: backend);
    await reloaded.load();

    expect(reloaded.notes.length, 1);
    expect(reloaded.notes.first.notebook.title, 'Diferansiyel Denklemler');
    expect(reloaded.bundles.length, 1);
    expect(
      reloaded.getFlashcardMastery('b-mat201_card_0'),
      FlashcardMastery.known,
    );
    expect(reloaded.announcements.length, 1);
    expect(reloaded.deadlines.first.completed, isTrue);
    expect(reloaded.examResults.first.earnedPoints, 85);
    expect(reloaded.settings.universityId, 'itu_ninova');
    expect(reloaded.settings.themePreference, 'dark');
    expect(reloaded.settings.onboardingCompleted, isTrue);
  });

  test('sliding pair diff selects changed page plus previous session context',
      () async {
    final backend = InMemoryLocalStorage();
    final store = LocalWorkspaceStore(backend: backend);
    await store.load();

    final initialNb = _buildNotebook(
      pages: <ParsedPage>[
        _page(1, hash: 'h1', date: '2026-12-01'),
        _page(2, hash: 'h2', date: '2026-12-01'),
        _page(3, hash: 'h3', date: '2026-12-04'),
        _page(4, hash: 'h4', date: '2026-12-07'),
      ],
    );
    await store.commitNoteDiff(initialNb, savingsPercent: 0.0);

    final updatedNb = _buildNotebook(
      pages: <ParsedPage>[
        _page(1, hash: 'h1', date: '2026-12-01'),
        _page(2, hash: 'h2', date: '2026-12-01'),
        _page(3, hash: 'h3', date: '2026-12-04'),
        _page(4, hash: 'h4_modified', date: '2026-12-07'),
      ],
    );
    final diff = store.previewDiff(updatedNb);

    expect(diff.changedPages.map((ParsedPage p) => p.pageId), <String>['p4']);
    expect(diff.contextPages.map((ParsedPage p) => p.pageId), <String>['p3']);
    expect(
      diff.selectedPages.map((ParsedPage p) => p.pageId),
      <String>['p3', 'p4'],
    );
    expect(diff.savingsPercent, 50.0);
  });

  test('search, seedSampleData, and clearAllData behave deterministically',
      () async {
    final store = LocalWorkspaceStore(backend: InMemoryLocalStorage());
    await store.load();
    await store.seedSampleData();

    expect(store.notes.isNotEmpty, isTrue);
    expect(store.bundles.isNotEmpty, isTrue);
    expect(store.searchNotes('Diferansiyel').length, 1);
    expect(store.searchNotes('Olmayan').isEmpty, isTrue);
    expect(store.searchBundles('çarpanı').length, 1);

    await store.clearAllData();
    expect(store.notes, isEmpty);
    expect(store.bundles, isEmpty);
    expect(store.deadlines, isEmpty);
  });
}
