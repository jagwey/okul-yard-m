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
  final Map<String, ParsedNotebook> parsedByPath;
  final List<String> savedTempFiles = <String>[];

  _MockAutomationBridge({
    this.scannedPaths = const <String>[],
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
  Future<String?> saveTempFile(String filename, String bytesBase64) async {
    final path = '/tmp/drive_notes/$filename';
    savedTempFiles.add(path);
    return path;
  }

  @override
  Future<ParsedNotebook?> parseNoteFile(String filePath) async {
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
  });
}
