import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:studysync_mobile/models/studysync_models.dart';
import 'package:studysync_mobile/services/direct_gemini_client.dart';
import 'package:studysync_mobile/services/direct_notebooklm_client.dart';
import 'package:studysync_mobile/services/local_workspace_store.dart';
import 'package:studysync_mobile/services/note_automation_service.dart';
import 'package:studysync_mobile/services/on_device_lms_fetcher.dart';
import 'package:studysync_mobile/services/secure_vault.dart';
import 'package:studysync_mobile/services/share_and_saf_bridge.dart';

class _MockAutomationBridge extends ShareAndSafBridge {
  final List<String> scannedPaths;
  final List<SafScannedFile>? scannedEntries;
  final Map<String, ParsedNotebook> parsedByPath;
  final List<String> savedTempFiles = <String>[];
  final List<Map<String, String?>> parseCalls = <Map<String, String?>>[];

  _MockAutomationBridge({
    this.scannedPaths = const <String>[],
    this.scannedEntries,
    this.parsedByPath = const <String, ParsedNotebook>{},
  });

  @override
  Future<List<String>> scanSafDirectory(
    String treeUri, {
    String? keyword,
  }) async {
    return scannedPaths;
  }

  @override
  Future<List<SafScannedFile>> scanSafDirectoryEntries(
    String treeUri, {
    String? keyword,
  }) async {
    if (scannedEntries != null) return scannedEntries!;
    return super.scanSafDirectoryEntries(treeUri, keyword: keyword);
  }

  @override
  Future<String?> saveTempFile(String filename, String bytesBase64) async {
    final path = '/tmp/drive_notes/$filename';
    savedTempFiles.add(path);
    return path;
  }

  @override
  Future<ParsedNotebook?> parseNoteFile(
    String filePath, {
    String? overrideTitle,
    String? stableKey,
  }) async {
    parseCalls.add(<String, String?>{
      'filePath': filePath,
      'overrideTitle': overrideTitle,
      'stableKey': stableKey,
    });
    return parsedByPath[filePath];
  }

  @override
  Future<void> syncNativeAutomations(List<NoteAutomationRule> rules) async {}
}

void main() {
  group('AutomationCommandParser', () {
    test('parses simple Turkish Soyut note request', () {
      final rule = AutomationCommandParser.parse('Soyut notlarını al');
      expect(rule.keywordFilter, 'Soyut');
      expect(rule.name, 'Soyut Notları');
      expect(rule.hour, 21);
      expect(rule.minute, 0);
      expect(rule.weekdays.length, 7);
    });

    test('parses time, source, keyword, and Gemini action', () {
      final rule = AutomationCommandParser.parse(
        "Her gün 21:00'de Goodnotes'tan Soyut Cebir notlarını al ve Gemini ile özetle",
      );
      expect(rule.hour, 21);
      expect(rule.minute, 0);
      expect(rule.keywordFilter, 'Soyut Cebir');
      expect(rule.source, AutomationSource.safFolder);
      expect(rule.action, AutomationAction.importAndGemini);
      expect(rule.scheduleLabel, 'Her gün 21:00');
    });

    test('parses weekdays, Google Drive source, and NotebookLM action', () {
      final rule = AutomationCommandParser.parse(
        "Pazartesi Çarşamba 19:30 Drive'dan Lineer Cebir çek NotebookLM'e gönder",
      );
      expect(rule.hour, 19);
      expect(rule.minute, 30);
      expect(rule.weekdays, <int>[1, 3]);
      expect(rule.source, AutomationSource.googleDrive);
      expect(rule.action, AutomationAction.importAndNotebookLm);
      expect(rule.keywordFilter, 'Lineer Cebir');
    });

    test('parses Turkish locative times and period modifiers accurately', () {
      final morning = AutomationCommandParser.parse("Her gün 8'de Kimya al");
      expect(morning.hour, 8);
      expect(morning.minute, 0);
      expect(morning.keywordFilter, 'Kimya');

      final eveningSaat =
          AutomationCommandParser.parse("Akşam saat 9'da Fizik notlarımı al");
      expect(eveningSaat.hour, 21);
      expect(eveningSaat.minute, 0);
      expect(eveningSaat.keywordFilter, 'Fizik');

      final eveningColon =
          AutomationCommandParser.parse("Akşam 9:30'da Matematik notlarımı al");
      expect(eveningColon.hour, 21);
      expect(eveningColon.minute, 30);
      expect(eveningColon.keywordFilter, 'Matematik');

      final midnight = AutomationCommandParser.parse('gece 12 Tarih al');
      expect(midnight.hour, 0);
      expect(midnight.minute, 0);

      final midnightLoc = AutomationCommandParser.parse("Gece 12'de Tarih al");
      expect(midnightLoc.hour, 0);
      expect(midnightLoc.minute, 0);

      final noon = AutomationCommandParser.parse("Öğlen 1'de Biyoloji al");
      expect(noon.hour, 13);
      expect(noon.minute, 0);
      expect(noon.keywordFilter, 'Biyoloji');
    });

    test('strips extended stop words and suffixed day names without collisions',
        () {
      final mon = AutomationCommandParser.parse(
        "Pazartesi günleri 20:00'de Goodnotes'tan Soyut notlarımı al",
      );
      expect(mon.weekdays, <int>[1]);
      expect(mon.hour, 20);
      expect(mon.minute, 0);
      expect(mon.keywordFilter, 'Soyut');

      final fri = AutomationCommandParser.parse(
        'Cumaları Kimya notlarımı çek',
      );
      expect(fri.weekdays, <int>[5]);
      expect(fri.keywordFilter, 'Kimya');

      final sat = AutomationCommandParser.parse(
        "Cumartesi günleri 14'te Goodnotes yedek PDF'lerini otomatik al",
      );
      expect(sat.weekdays, <int>[6]);
      expect(sat.hour, 14);
      expect(sat.minute, 0);
    });
  });

  group('NoteAutomationRule & Store', () {
    test('Turkish-normalized keyword matching handles casing and diacritics', () {
      const rule = NoteAutomationRule(
        id: 'r1',
        name: 'Soyut',
        keywordFilter: 'Soyut, Çağdaş',
      );
      expect(rule.matchesPath('GoodNotes/SOYUT CEBİR/Hafta_4.pdf'), isTrue);
      expect(rule.matchesPath('/sdcard/soyut_ders3.goodnotes'), isTrue);
      expect(rule.matchesPath('/sdcard/Cagdas_Cebir.pdf'), isTrue);
      expect(rule.matchesPath('/sdcard/Fizik_101.pdf'), isFalse);
    });

    test('matches multi-word AND groups and folder-name paths', () {
      const multiWord = NoteAutomationRule(
        id: 'r2',
        name: 'Soyut Cebir',
        keywordFilter: 'Soyut Cebir',
      );
      expect(
        multiWord.matchesPath('GoodNotes/Soyut/Cebir_Hafta_1.pdf'),
        isTrue,
      );
      expect(
        multiWord.matchesPath('GoodNotes/Lineer_Cebir_Hafta_1.pdf'),
        isFalse,
      );

      const folderRule = NoteAutomationRule(
        id: 'r3',
        name: 'Kimya',
        keywordFilter: 'Kimya',
      );
      expect(folderRule.matchesPath('GoodNotes/Kimya/Mol.pdf'), isTrue);
      expect(folderRule.matchesPath('GoodNotes/Fizik/Mol.pdf'), isFalse);
    });

    test('persists automations across LocalWorkspaceStore reload', () async {
      final backend = InMemoryLocalStorage();
      final store = LocalWorkspaceStore(backend: backend);
      await store.load();

      await store.upsertAutomation(
        const NoteAutomationRule(
          id: 'auto-soyut',
          name: 'Soyut Notları',
          keywordFilter: 'Soyut',
          hour: 21,
          minute: 30,
          weekdays: <int>[1, 3, 5],
        ),
      );
      await store.recordAutomationRun(
        'auto-soyut',
        summary: '2 not alındı.',
        importedDelta: 2,
      );

      final reloaded = LocalWorkspaceStore(backend: backend);
      await reloaded.load();
      expect(reloaded.automations.length, 1);
      expect(reloaded.automations.first.keywordFilter, 'Soyut');
      expect(reloaded.automations.first.importedCount, 2);
      expect(reloaded.automations.first.lastRunSummary, '2 not alındı.');
    });
  });

  group('DirectGoogleDriveClient & NoteAutomationRunner', () {
    test('downloads only keyword-matched files from Google Drive GoodNotes folder',
        () async {
      final client = DirectGoogleDriveClient(
        executor: (
          String method,
          Uri uri,
          Map<String, String> headers,
          String? body,
        ) async {
          final q = uri.queryParameters['q'] ?? '';
          if (q.contains('application/vnd.google-apps.folder')) {
            return const HttpResponseData(
              statusCode: 200,
              body: '{"files":[{"id":"folder-gn","name":"GoodNotes"}]}',
            );
          }
          if (uri.queryParameters['alt'] == 'media') {
            return const HttpResponseData(
              statusCode: 200,
              body: 'PDF-SOYUT-BYTES',
            );
          }
          return HttpResponseData(
            statusCode: 200,
            body: jsonEncode(<String, dynamic>{
              'files': <Map<String, dynamic>>[
                <String, dynamic>{
                  'id': 'f-soyut',
                  'name': 'Soyut_Cebir_Hafta5.pdf',
                },
                <String, dynamic>{
                  'id': 'f-fizik',
                  'name': 'Fizik_Lab.pdf',
                },
              ],
            }),
          );
        },
      );

      const rule = NoteAutomationRule(
        id: 'drive-soyut',
        name: 'Soyut Notları',
        keywordFilter: 'Soyut',
        source: AutomationSource.googleDrive,
      );

      final notes = await client.fetchMatchingNotes(
        accessToken: 'ya29.drive-token',
        rule: rule,
      );

      expect(notes.length, 1);
      expect(notes.first.name, 'Soyut_Cebir_Hafta5.pdf');
      expect(utf8.decode(base64Decode(notes.first.bytesBase64)), 'PDF-SOYUT-BYTES');
    });

    test('NoteAutomationRunner imports matched SAF note and skips unrelated files',
        () async {
      final backend = InMemoryLocalStorage();
      final store = LocalWorkspaceStore(backend: backend);
      await store.load();
      await store.updateSettings(
        const AppSettings(safFolderUri: 'content://com.android.externalstorage/tree/goodnotes'),
      );

      const soyutNb = ParsedNotebook(
        notebookId: 'nb-soyut-5',
        title: 'Soyut Matematik Hafta 5',
        sourcePath: '/cache/saf_notes/Soyut_Hafta5.pdf',
        sourceFormat: 'pdf',
        pages: <ParsedPage>[
          ParsedPage(
            pageId: 'p1',
            pageIndex: 1,
            textContent: 'Gruplar ve alt gruplar',
            contentHash: 'h1',
          ),
        ],
      );

      final bridge = _MockAutomationBridge(
        scannedPaths: <String>[
          '/cache/saf_notes/Soyut_Hafta5.pdf',
          '/cache/saf_notes/Fizik_101.pdf',
        ],
        parsedByPath: <String, ParsedNotebook>{
          '/cache/saf_notes/Soyut_Hafta5.pdf': soyutNb,
        },
      );

      final runner = NoteAutomationRunner(
        store: store,
        bridge: bridge,
        vault: InMemorySecureVault(),
        geminiClient: DirectGeminiClient(),
        notebookLmClient: DirectNotebookLmClient(),
        driveClient: DirectGoogleDriveClient(),
      );

      const rule = NoteAutomationRule(
        id: 'auto-1',
        name: 'Soyut Notları',
        keywordFilter: 'Soyut',
      );
      await store.upsertAutomation(rule);

      final res = await runner.runRule(rule);
      expect(res.importedCount, 1);
      expect(res.lastImportedNoteId, 'nb-soyut-5');
      expect(store.notes.length, 1);
      expect(store.automations.first.importedCount, 1);
    });

    test('traverses Google Drive subfolders recursively and matches relative path',
        () async {
      final client = DirectGoogleDriveClient(
        executor: (
          String method,
          Uri uri,
          Map<String, String> headers,
          String? body,
        ) async {
          final q = uri.queryParameters['q'] ?? '';
          if (q.contains('application/vnd.google-apps.folder')) {
            return const HttpResponseData(
              statusCode: 200,
              body: '{"files":[{"id":"folder-gn","name":"GoodNotes"}]}',
            );
          }
          if (uri.queryParameters['alt'] == 'media') {
            return const HttpResponseData(
              statusCode: 200,
              body: 'PDF-MOL-BYTES',
            );
          }
          if (q.contains("'folder-gn' in parents")) {
            return HttpResponseData(
              statusCode: 200,
              body: jsonEncode(<String, dynamic>{
                'files': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'id': 'folder-kimya',
                    'name': 'Kimya',
                    'mimeType': 'application/vnd.google-apps.folder',
                  },
                  <String, dynamic>{
                    'id': 'folder-fizik',
                    'name': 'Fizik',
                    'mimeType': 'application/vnd.google-apps.folder',
                  },
                ],
              }),
            );
          }
          if (q.contains("'folder-kimya' in parents")) {
            return HttpResponseData(
              statusCode: 200,
              body: jsonEncode(<String, dynamic>{
                'files': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'id': 'f-mol',
                    'name': 'Mol.pdf',
                    'mimeType': 'application/pdf',
                  },
                ],
              }),
            );
          }
          if (q.contains("'folder-fizik' in parents")) {
            return HttpResponseData(
              statusCode: 200,
              body: jsonEncode(<String, dynamic>{
                'files': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'id': 'f-optik',
                    'name': 'Optik.pdf',
                    'mimeType': 'application/pdf',
                  },
                ],
              }),
            );
          }
          return const HttpResponseData(statusCode: 200, body: '{"files":[]}');
        },
      );

      const rule = NoteAutomationRule(
        id: 'drive-kimya',
        name: 'Kimya Notları',
        keywordFilter: 'Kimya',
        source: AutomationSource.googleDrive,
      );

      final notes = await client.fetchMatchingNotes(
        accessToken: 'ya29.drive-token',
        rule: rule,
      );

      expect(notes.length, 1);
      expect(notes.first.name, 'Mol.pdf');
      expect(notes.first.relativePath, 'GoodNotes/Kimya/Mol.pdf');
      expect(utf8.decode(base64Decode(notes.first.bytesBase64)), 'PDF-MOL-BYTES');
    });

    test(
        'NoteAutomationRunner uses SAF relativePath metadata, passes stableKey/overrideTitle, and deduplicates scheduled runs within 90s',
        () async {
      final backend = InMemoryLocalStorage();
      final store = LocalWorkspaceStore(backend: backend);
      await store.load();
      await store.updateSettings(
        const AppSettings(
          safFolderUri: 'content://com.android.externalstorage/tree/goodnotes',
        ),
      );

      const molNb = ParsedNotebook(
        notebookId: 'nb-mol',
        title: 'Mol',
        sourcePath: '/cache/saf_notes/tmp_123.pdf',
        sourceFormat: 'pdf',
        pages: <ParsedPage>[
          ParsedPage(
            pageId: 'p1',
            pageIndex: 1,
            textContent: 'Avogadro sayısı',
            contentHash: 'h-mol',
          ),
        ],
      );

      final bridge = _MockAutomationBridge(
        scannedEntries: const <SafScannedFile>[
          SafScannedFile(
            path: '/cache/saf_notes/tmp_123.pdf',
            relativePath: 'GoodNotes/Kimya/Mol.pdf',
            displayName: 'Mol.pdf',
          ),
        ],
        parsedByPath: <String, ParsedNotebook>{
          '/cache/saf_notes/tmp_123.pdf': molNb,
        },
      );

      final runner = NoteAutomationRunner(
        store: store,
        bridge: bridge,
        vault: InMemorySecureVault(),
        geminiClient: DirectGeminiClient(),
        notebookLmClient: DirectNotebookLmClient(),
        driveClient: DirectGoogleDriveClient(),
      );

      const rule = NoteAutomationRule(
        id: 'auto-kimya',
        name: 'Kimya Notları',
        keywordFilter: 'Kimya',
      );
      await store.upsertAutomation(rule);

      final res = await runner.runRule(rule, isScheduled: true);
      expect(res.importedCount, 1);
      expect(bridge.parseCalls.length, 1);
      expect(bridge.parseCalls.first['overrideTitle'], 'Mol');
      expect(bridge.parseCalls.first['stableKey'], 'GoodNotes/Kimya/Mol.pdf');

      final dedup = await runner.runRule(
        store.automations.first,
        isScheduled: true,
      );
      expect(dedup.importedCount, 0);
      expect(dedup.summary, 'Son 90 saniyede zaten çalıştırıldı.');
    });
  });
}
