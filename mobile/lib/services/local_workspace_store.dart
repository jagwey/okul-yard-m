import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/services.dart';

import '../models/studysync_models.dart';

abstract class LocalStorageBackend {
  Future<String?> readWorkspaceJson();
  Future<void> writeWorkspaceJson(String json);
}

class MethodChannelLocalStorage implements LocalStorageBackend {
  MethodChannelLocalStorage({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel('com.studysync/storage');

  final MethodChannel _channel;

  @override
  Future<String?> readWorkspaceJson() async {
    try {
      return await _channel.invokeMethod<String>('readWorkspaceJson');
    } on MissingPluginException {
      return null;
    }
  }

  @override
  Future<void> writeWorkspaceJson(String json) async {
    try {
      await _channel.invokeMethod<bool>(
        'writeWorkspaceJson',
        <String, String>{'json': json},
      );
    } on MissingPluginException {
      // Masaüstü veya widget test ortamı
    }
  }
}

class InMemoryLocalStorage implements LocalStorageBackend {
  String? _data;

  @override
  Future<String?> readWorkspaceJson() async => _data;

  @override
  Future<void> writeWorkspaceJson(String json) async {
    _data = json;
  }
}

/// Cihaz içi kalıcı depo: notlar, diff hash'leri, ders özetleri, flashcard ilerlemesi, LMS ve ayarlar.
class LocalWorkspaceStore {
  LocalWorkspaceStore({LocalStorageBackend? backend})
      : _backend = backend ?? MethodChannelLocalStorage();

  final LocalStorageBackend _backend;

  final List<SavedNoteRecord> _notes = <SavedNoteRecord>[];
  final List<StudyBundle> _bundles = <StudyBundle>[];
  final Map<String, FlashcardMastery> _flashcardMastery =
      <String, FlashcardMastery>{};
  final List<LmsAnnouncement> _announcements = <LmsAnnouncement>[];
  final List<LmsDeadline> _deadlines = <LmsDeadline>[];
  final List<ExamResultRecord> _examResults = <ExamResultRecord>[];
  final List<NoteAutomationRule> _automations = <NoteAutomationRule>[];
  AppSettings _settings = const AppSettings();

  List<SavedNoteRecord> get notes => List<SavedNoteRecord>.unmodifiable(_notes);
  List<StudyBundle> get bundles => List<StudyBundle>.unmodifiable(_bundles);
  Map<String, FlashcardMastery> get flashcardMastery =>
      Map<String, FlashcardMastery>.unmodifiable(_flashcardMastery);
  List<LmsAnnouncement> get announcements =>
      List<LmsAnnouncement>.unmodifiable(_announcements);
  List<LmsDeadline> get deadlines =>
      List<LmsDeadline>.unmodifiable(_deadlines);
  List<ExamResultRecord> get examResults =>
      List<ExamResultRecord>.unmodifiable(_examResults);
  List<NoteAutomationRule> get automations =>
      List<NoteAutomationRule>.unmodifiable(_automations);
  AppSettings get settings => _settings;

  Future<void> load() async {
    final raw = await _backend.readWorkspaceJson();
    if (raw == null || raw.trim().isEmpty) {
      return;
    }
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, dynamic>) return;

    _notes
      ..clear()
      ..addAll(
        (decoded['notes'] as List<dynamic>? ?? const <dynamic>[])
            .whereType<Map<String, dynamic>>()
            .map(SavedNoteRecord.fromJson),
      );
    _bundles
      ..clear()
      ..addAll(
        (decoded['bundles'] as List<dynamic>? ?? const <dynamic>[])
            .whereType<Map<String, dynamic>>()
            .map(StudyBundle.fromJson),
      );
    _flashcardMastery.clear();
    final rawMastery = decoded['flashcard_mastery'];
    if (rawMastery is Map) {
      rawMastery.forEach((dynamic k, dynamic v) {
        _flashcardMastery[k.toString()] =
            FlashcardMastery.fromName(v?.toString());
      });
    }
    _announcements
      ..clear()
      ..addAll(
        (decoded['announcements'] as List<dynamic>? ?? const <dynamic>[])
            .whereType<Map<String, dynamic>>()
            .map(LmsAnnouncement.fromJson),
      );
    _deadlines
      ..clear()
      ..addAll(
        (decoded['deadlines'] as List<dynamic>? ?? const <dynamic>[])
            .whereType<Map<String, dynamic>>()
            .map(LmsDeadline.fromJson),
      );
    _examResults
      ..clear()
      ..addAll(
        (decoded['exam_results'] as List<dynamic>? ?? const <dynamic>[])
            .whereType<Map<String, dynamic>>()
            .map(ExamResultRecord.fromJson),
      );
    _automations
      ..clear()
      ..addAll(
        (decoded['automations'] as List<dynamic>? ?? const <dynamic>[])
            .whereType<Map<String, dynamic>>()
            .map(NoteAutomationRule.fromJson),
      );
    final rawSettings = decoded['settings'];
    if (rawSettings is Map<String, dynamic>) {
      _settings = AppSettings.fromJson(rawSettings);
    }
  }

  Future<void> save() async {
    final payload = <String, dynamic>{
      'notes': _notes.map((SavedNoteRecord n) => n.toJson()).toList(),
      'bundles': _bundles.map((StudyBundle b) => b.toJson()).toList(),
      'flashcard_mastery': _flashcardMastery.map(
        (String k, FlashcardMastery v) => MapEntry<String, String>(k, v.name),
      ),
      'announcements':
          _announcements.map((LmsAnnouncement a) => a.toJson()).toList(),
      'deadlines': _deadlines.map((LmsDeadline d) => d.toJson()).toList(),
      'exam_results':
          _examResults.map((ExamResultRecord r) => r.toJson()).toList(),
      'automations':
          _automations.map((NoteAutomationRule r) => r.toJson()).toList(),
      'settings': _settings.toJson(),
    };
    await _backend.writeWorkspaceJson(jsonEncode(payload));
  }

  LocalDiffResult previewDiff(ParsedNotebook notebook) {
    final total = notebook.pages.length;
    if (total == 0) {
      return const LocalDiffResult(
        changedPages: <ParsedPage>[],
        contextPages: <ParsedPage>[],
        selectedPages: <ParsedPage>[],
        savingsPercent: 0.0,
      );
    }
    final existingIdx = _notes.indexWhere(
      (SavedNoteRecord r) => r.notebook.notebookId == notebook.notebookId,
    );
    final committed = existingIdx >= 0
        ? _notes[existingIdx].committedHashes
        : const <String, String>{};

    final changed = <ParsedPage>[];
    for (final ParsedPage p in notebook.pages) {
      if (committed[p.pageId] != p.contentHash) {
        changed.add(p);
      }
    }
    final changedIds = changed.map((ParsedPage p) => p.pageId).toSet();
    final nonChanged = notebook.pages
        .where((ParsedPage p) => !changedIds.contains(p.pageId))
        .toList();

    final context = <ParsedPage>[];
    if (changed.isNotEmpty && nonChanged.isNotEmpty) {
      final dated = nonChanged
          .where((ParsedPage p) => p.sessionDate != null)
          .toList();
      if (dated.isNotEmpty) {
        final changedDates = changed
            .map((ParsedPage p) => p.sessionDate)
            .whereType<String>()
            .toList()
          ..sort();
        var targetDate = dated.first.sessionDate!;
        if (changedDates.isNotEmpty) {
          final earlier = dated
              .where((ParsedPage p) => p.sessionDate!.compareTo(changedDates.first) < 0)
              .toList();
          if (earlier.isNotEmpty) {
            earlier.sort((ParsedPage a, ParsedPage b) =>
                a.sessionDate!.compareTo(b.sessionDate!));
            targetDate = earlier.last.sessionDate!;
          } else {
            dated.sort((ParsedPage a, ParsedPage b) =>
                a.sessionDate!.compareTo(b.sessionDate!));
            targetDate = dated.last.sessionDate!;
          }
        }
        context.addAll(
          dated.where((ParsedPage p) => p.sessionDate == targetDate),
        );
      } else {
        final minChangedIdx = changed.map((ParsedPage p) => p.pageIndex).reduce(math.min);
        final preceding = nonChanged
            .where((ParsedPage p) => p.pageIndex < minChangedIdx)
            .toList()
          ..sort((ParsedPage a, ParsedPage b) => a.pageIndex.compareTo(b.pageIndex));
        if (preceding.isNotEmpty) {
          context.addAll(preceding.length > 2
              ? preceding.sublist(preceding.length - 2)
              : preceding);
        } else {
          context.addAll(nonChanged.take(2));
        }
      }
    }

    final selectedMap = <String, ParsedPage>{};
    for (final ParsedPage p in context) {
      selectedMap[p.pageId] = p;
    }
    for (final ParsedPage p in changed) {
      selectedMap[p.pageId] = p;
    }
    final selected = selectedMap.values.toList()
      ..sort((ParsedPage a, ParsedPage b) => a.pageIndex.compareTo(b.pageIndex));

    final rawSavings = (1.0 - (selected.length / total)) * 100.0;
    final savings = double.parse(
      rawSavings.clamp(0.0, 100.0).toStringAsFixed(1),
    );
    return LocalDiffResult(
      changedPages: changed,
      contextPages: context,
      selectedPages: selected,
      savingsPercent: savings,
    );
  }

  Future<SavedNoteRecord> upsertNote(ParsedNotebook notebook) async {
    final diff = previewDiff(notebook);
    final idx = _notes.indexWhere(
      (SavedNoteRecord r) => r.notebook.notebookId == notebook.notebookId,
    );
    final now = DateTime.now().toUtc();
    final record = idx >= 0
        ? _notes[idx].copyWith(
            notebook: notebook,
            updatedAt: now,
            lastDiffSavingsPercent: diff.savingsPercent,
          )
        : SavedNoteRecord(
            notebook: notebook,
            updatedAt: now,
            lastDiffSavingsPercent: diff.savingsPercent,
          );
    if (idx >= 0) {
      _notes[idx] = record;
    } else {
      _notes.insert(0, record);
    }
    await save();
    return record;
  }

  Future<void> commitNoteDiff(
    ParsedNotebook notebook, {
    String? notebookLmUrl,
    double? savingsPercent,
  }) async {
    final hashes = <String, String>{
      for (final ParsedPage p in notebook.pages) p.pageId: p.contentHash,
    };
    final idx = _notes.indexWhere(
      (SavedNoteRecord r) => r.notebook.notebookId == notebook.notebookId,
    );
    final now = DateTime.now().toUtc();
    if (idx >= 0) {
      _notes[idx] = _notes[idx].copyWith(
        notebook: notebook,
        updatedAt: now,
        notebookLmUrl: notebookLmUrl,
        lastDiffSavingsPercent: savingsPercent,
        committedHashes: hashes,
      );
    } else {
      _notes.insert(
        0,
        SavedNoteRecord(
          notebook: notebook,
          updatedAt: now,
          notebookLmUrl: notebookLmUrl,
          lastDiffSavingsPercent: savingsPercent ?? 0.0,
          committedHashes: hashes,
        ),
      );
    }
    await save();
  }

  Future<void> deleteNote(String notebookId) async {
    _notes.removeWhere(
      (SavedNoteRecord r) => r.notebook.notebookId == notebookId,
    );
    await save();
  }

  Future<StudyBundle> saveBundle(StudyBundle bundle) async {
    final withId = bundle.id.isNotEmpty
        ? bundle
        : bundle.copyWith(id: bundle.effectiveId);
    final idx = _bundles.indexWhere((StudyBundle b) => b.effectiveId == withId.effectiveId);
    if (idx >= 0) {
      _bundles[idx] = withId;
    } else {
      _bundles.insert(0, withId);
    }
    await save();
    return withId;
  }

  Future<void> deleteBundle(String bundleId) async {
    _bundles.removeWhere((StudyBundle b) => b.effectiveId == bundleId);
    await save();
  }

  Future<void> setFlashcardMastery(String cardKey, FlashcardMastery state) async {
    _flashcardMastery[cardKey] = state;
    await save();
  }

  FlashcardMastery getFlashcardMastery(String cardKey) {
    return _flashcardMastery[cardKey] ?? FlashcardMastery.newCard;
  }

  Future<void> saveLmsSnapshot(
    List<LmsAnnouncement> announcements,
    List<LmsDeadline> deadlines,
  ) async {
    final completedKeys = _deadlines
        .where((LmsDeadline d) => d.completed)
        .map((LmsDeadline d) => d.uniqueKey)
        .toSet();
    _announcements
      ..clear()
      ..addAll(announcements);
    _deadlines
      ..clear()
      ..addAll(
        deadlines.map(
          (LmsDeadline d) => completedKeys.contains(d.uniqueKey)
              ? d.copyWith(completed: true)
              : d,
        ),
      );
    await save();
  }

  Future<void> toggleDeadlineCompleted(String uniqueKey) async {
    final idx = _deadlines.indexWhere((LmsDeadline d) => d.uniqueKey == uniqueKey);
    if (idx < 0) return;
    _deadlines[idx] = _deadlines[idx].copyWith(
      completed: !_deadlines[idx].completed,
    );
    await save();
  }

  Future<void> saveExamRecord(ExamResultRecord record) async {
    _examResults.insert(0, record);
    await save();
  }

  Future<void> updateSettings(AppSettings next) async {
    _settings = next;
    await save();
  }

  Future<void> upsertAutomation(NoteAutomationRule rule) async {
    final idx = _automations.indexWhere((NoteAutomationRule r) => r.id == rule.id);
    if (idx >= 0) {
      _automations[idx] = rule;
    } else {
      _automations.insert(0, rule);
    }
    await save();
  }

  Future<void> deleteAutomation(String id) async {
    _automations.removeWhere((NoteAutomationRule r) => r.id == id);
    await save();
  }

  Future<void> toggleAutomation(String id) async {
    final idx = _automations.indexWhere((NoteAutomationRule r) => r.id == id);
    if (idx < 0) return;
    _automations[idx] = _automations[idx].copyWith(
      enabled: !_automations[idx].enabled,
    );
    await save();
  }

  Future<void> recordAutomationRun(
    String id, {
    required String summary,
    required int importedDelta,
  }) async {
    final idx = _automations.indexWhere((NoteAutomationRule r) => r.id == id);
    if (idx < 0) return;
    final cur = _automations[idx];
    _automations[idx] = cur.copyWith(
      lastRunAt: DateTime.now().toUtc(),
      lastRunSummary: summary,
      importedCount: cur.importedCount + importedDelta,
    );
    await save();
  }

  Future<void> clearAllData() async {
    _notes.clear();
    _bundles.clear();
    _flashcardMastery.clear();
    _announcements.clear();
    _deadlines.clear();
    _examResults.clear();
    _automations.clear();
    await save();
  }

  List<SavedNoteRecord> searchNotes(String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return notes;
    return _notes.where((SavedNoteRecord r) {
      if (r.notebook.title.toLowerCase().contains(q)) return true;
      if ((r.notebook.courseName ?? '').toLowerCase().contains(q)) return true;
      return r.notebook.pages.any(
        (ParsedPage p) =>
            p.textContent.toLowerCase().contains(q) ||
            p.annotations.any(
              (SemanticAnnotation a) =>
                  (a.textHint ?? '').toLowerCase().contains(q),
            ),
      );
    }).toList();
  }

  List<StudyBundle> searchBundles(String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return bundles;
    return _bundles.where((StudyBundle b) {
      if (b.courseName.toLowerCase().contains(q)) return true;
      if (b.feynmanSummary.any((String s) => s.toLowerCase().contains(q))) {
        return true;
      }
      if (b.formulasAndTheorems.any((String s) => s.toLowerCase().contains(q))) {
        return true;
      }
      return b.activeRecallCards.any(
        (ActiveRecallCard c) =>
            c.front.toLowerCase().contains(q) ||
            c.back.toLowerCase().contains(q),
      );
    }).toList();
  }

  /// İlk kez deneyen öğrenciler için örnek defter ve özet yükler.
  Future<void> seedSampleData() async {
    final sampleNote = ParsedNotebook(
      notebookId: 'sample-mat201',
      title: 'Diferansiyel Denklemler',
      courseName: 'Diferansiyel Denklemler',
      sourcePath: 'sample://mat201.nsa',
      sourceFormat: 'noteshelf',
      pages: <ParsedPage>[
        ParsedPage(
          pageId: 'sample-p1',
          pageIndex: 1,
          sessionDate: '2026-12-01',
          lastUpdated: DateTime.utc(2026, 12, 1, 10, 0),
          textContent: 'Ayrılabilir Diferansiyel Denklemler ve başlangıç değer problemleri.',
          contentHash: 'hash-p1',
          annotations: const <SemanticAnnotation>[
            SemanticAnnotation(
              role: SemanticRole.formulaTheorem,
              colorArgb: 0xFF1166FF,
              hueDeg: 220,
              saturation: 0.9,
              value: 0.9,
              bbox: BoundingBox(minX: 20, minY: 40, maxX: 240, maxY: 80),
              textHint: 'dy/dx = f(x)g(y)',
            ),
          ],
        ),
        ParsedPage(
          pageId: 'sample-p2',
          pageIndex: 2,
          sessionDate: '2026-12-07',
          lastUpdated: DateTime.utc(2026, 12, 7, 10, 0),
          textContent: "1. Mertebe Lineer Denklemler: y' + P(x)y = Q(x) ve integral çarpanı.",
          contentHash: 'hash-p2',
          annotations: const <SemanticAnnotation>[
            SemanticAnnotation(
              role: SemanticRole.homeworkTask,
              colorArgb: 0xFF00CC44,
              hueDeg: 140,
              saturation: 0.9,
              value: 0.8,
              bbox: BoundingBox(minX: 20, minY: 100, maxX: 260, maxY: 145),
              strokeCount: 4,
              textHint: "Ödev: y' + 2y = e^x çözümü",
            ),
            SemanticAnnotation(
              role: SemanticRole.confusedExplain,
              colorArgb: 0xFFFF2222,
              hueDeg: 0,
              saturation: 0.9,
              value: 0.9,
              bbox: BoundingBox(minX: 20, minY: 180, maxX: 260, maxY: 220),
              strokeCount: 2,
              textHint: 'İntegral çarpanı alırken neden +C eklenmiyor?',
            ),
            SemanticAnnotation(
              role: SemanticRole.examImportant,
              colorArgb: 0xFFFFEE00,
              hueDeg: 56,
              saturation: 0.9,
              value: 0.9,
              bbox: BoundingBox(minX: 20, minY: 250, maxX: 240, maxY: 280),
              textHint: 'Standart form katsayısı 1 olmalı (vizede çıkar)',
            ),
          ],
        ),
      ],
    );

    final sampleBundle = StudyBundle(
      id: 'sample-bundle-mat201',
      noteId: sampleNote.notebookId,
      provider: 'studysync_sample',
      courseName: 'Diferansiyel Denklemler',
      generatedAt: DateTime.utc(2026, 12, 7, 17, 30),
      diffSavingsPercent: 50.0,
      feynmanSummary: const <String>[
        'Birinci mertebe lineer denklemler integral çarpanı ile tam türeve dönüştürülür.',
        'Homojen çözüm genel yapıyı, özel çözüm ise sağ taraf zorlamasını taşır.',
        'Önceki dersteki ayrılabilir denklemler bu yöntemin özel bir durumudur.',
      ],
      boardErrorFlags: const <BoardErrorFlag>[
        BoardErrorFlag(
          pageIndex: 2,
          studentWrote: 'exp(-integral P(x)dx)',
          likelyIntended: 'exp(+integral P(x)dx)',
          explanation: 'Standart formda +P(x)y için integral çarpanı pozitif üsteldir.',
        ),
      ],
      socraticHomeworks: const <SocraticHomework>[
        SocraticHomework(
          sourcePage: 2,
          problemSummary: "y' + 2y = e^x genel çözümünü bulunuz.",
          hint1Method: 'İntegral çarpanı yöntemini kullanın: mu(x) = exp(integral P(x)dx).',
          hint2FirstStep: 'P(x) = 2 olduğundan mu(x) = e^(2x) ile tüm denklemi çarpın.',
          fullSolutionLatex: r'y(x) = \frac{1}{3}e^x + Ce^{-2x}',
          verification: VerificationResult(
            expression: 'exp(x)/3 + exp(-2*x)',
            expected: 'exp(x)/3 + exp(-2*x)',
            verified: true,
            method: 'dart_numeric',
            detail: 'Sayısal doğrulama başarılı.',
          ),
        ),
      ],
      confusedExplanations: const <String>[
        'İntegral çarpanında +C sabiti e^C çarpanı olarak gelir ve denklemin iki yanında sadeleştiği için C=0 seçilir.',
      ],
      formulasAndTheorems: const <String>[
        r'\mu(x) = e^{\int P(x)\,dx}',
        r'y(x) = \frac{1}{\mu(x)}\left(\int \mu(x)Q(x)\,dx + C\right)',
      ],
      activeRecallCards: const <ActiveRecallCard>[
        ActiveRecallCard(
          front: "y' + P(x)y = Q(x) denkleminde integral çarpanı nedir?",
          back: 'mu(x) = exp(integral P(x) dx)',
          tags: <String>['dif-denklem'],
          examTrapWarning: "Başta x·y' varsa önce tüm terimleri x'e bölün!",
        ),
        ActiveRecallCard(
          front: 'İntegral çarpanı bulunurken neden +C yazılmaz?',
          back: 'e^C sabiti denklemin her iki tarafını çarptığı için birbirini götürür.',
          tags: <String>['dif-denklem'],
        ),
      ],
      examTraps: const <String>[
        "y' önündeki katsayıyı 1 yapmadan P(x) seçmek en sık yapılan vize hatasıdır.",
      ],
    );

    await upsertNote(sampleNote);
    await saveBundle(sampleBundle);
    await saveLmsSnapshot(
      <LmsAnnouncement>[
        LmsAnnouncement(
          announcementId: 'sample-ann-1',
          title: 'Hafta 10 Ders Slaytları Yüklendi',
          body: 'Laplace dönüşümü slaytları ve Ödev 3 yönergesi paylaşıldı. Son teslim: 15.12.2026.',
          course: 'Diferansiyel Denklemler',
          publishedAt: DateTime.now().toUtc(),
        ),
      ],
      <LmsDeadline>[
        LmsDeadline(
          title: 'Ödev 3 Teslimi',
          course: 'MAT201',
          dueAt: DateTime.now().toUtc().add(const Duration(days: 4)),
          kind: 'homework',
        ),
      ],
    );
  }
}
