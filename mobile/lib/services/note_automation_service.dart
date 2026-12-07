import 'dart:convert';
import 'dart:io';

import '../models/studysync_models.dart';
import 'direct_gemini_client.dart';
import 'direct_notebooklm_client.dart';
import 'local_workspace_store.dart';
import 'on_device_lms_fetcher.dart';
import 'secure_vault.dart';
import 'share_and_saf_bridge.dart';

class GoogleDriveSyncException implements Exception {
  const GoogleDriveSyncException(this.message, {this.statusCode = 0});
  final String message;
  final int statusCode;

  @override
  String toString() => message;
}

class DriveDownloadedNote {
  const DriveDownloadedNote({
    required this.fileId,
    required this.name,
    required this.relativePath,
    required this.bytesBase64,
  });

  final String fileId;
  final String name;
  final String relativePath;
  final String bytesBase64;
}

class AutomationRunResult {
  const AutomationRunResult({
    required this.rule,
    required this.importedCount,
    required this.synthesizedCount,
    required this.summary,
    this.lastImportedNoteId,
    this.lastBundle,
  });

  final NoteAutomationRule rule;
  final int importedCount;
  final int synthesizedCount;
  final String summary;
  final String? lastImportedNoteId;
  final StudyBundle? lastBundle;
}

/// Türkçe doğal dil komutunu (ör. "Her gün 21:00'de Goodnotes'tan Soyut notlarını al") kurala çevirir.
class AutomationCommandParser {
  static final RegExp _timeRe = RegExp(
    r"(?:saat\s*)?(\d{1,2})[:.](\d{2})(?:\s*'?d[ea])?|\bsaat\s+(\d{1,2})\b",
    caseSensitive: false,
  );
  static final RegExp _eveningHourRe = RegExp(
    r'(akşam|gece|sabah|öğlen)\s+(\d{1,2})',
    caseSensitive: false,
  );

  static const Map<String, int> _dayMap = <String, int>{
    'pazartesi': 1,
    'pzt': 1,
    'salı': 2,
    'sali': 2,
    'çarşamba': 3,
    'carsamba': 3,
    'perşembe': 4,
    'persembe': 4,
    'cuma': 5,
    'cumartesi': 6,
    'cmt': 6,
    'pazar': 7,
  };

  static final Set<String> _stopWords = <String>{
    'her',
    'gun',
    'gün',
    'hafta',
    'ici',
    'içi',
    'sonu',
    'saat',
    'goodnotes',
    'goodnote',
    'noteshelf',
    'drive',
    'google',
    'klasor',
    'klasör',
    'klasorden',
    'klasörden',
    'dosya',
    'uygulama',
    'not',
    'notlar',
    'notlari',
    'notları',
    'notunu',
    'notlarini',
    'notlarını',
    'al',
    'cek',
    'çek',
    'getir',
    'indir',
    'tara',
    'gemini',
    'ile',
    'ozetle',
    'özetle',
    'ozet',
    'özet',
    'notebook',
    'notebooklm',
    'gonder',
    'gönder',
    'at',
    'yukle',
    'yükle',
    've',
    'de',
    'da',
    'tan',
    'ten',
    'dan',
    'den',
    'icin',
    'için',
    'aksam',
    'akşam',
    'sabah',
    'gece',
    'oglen',
    'öğlen',
    'pazartesi',
    'pzt',
    'sali',
    'salı',
    'carsamba',
    'çarşamba',
    'persembe',
    'perşembe',
    'cuma',
    'cumartesi',
    'cmt',
    'pazar',
  };

  static NoteAutomationRule parse(
    String rawCommand, {
    String? id,
    AutomationSource? fallbackSource,
  }) {
    final trimmed = rawCommand.trim();
    final norm = normalizeTurkishForMatch(trimmed);

    // 1. Saat & dakika çıkarımı
    var hour = 21;
    var minute = 0;
    final tm = _timeRe.firstMatch(trimmed);
    if (tm != null) {
      if (tm.group(1) != null && tm.group(2) != null) {
        hour = (int.tryParse(tm.group(1)!) ?? 21).clamp(0, 23);
        minute = (int.tryParse(tm.group(2)!) ?? 0).clamp(0, 59);
      } else if (tm.group(3) != null) {
        hour = (int.tryParse(tm.group(3)!) ?? 21).clamp(0, 23);
      }
    } else {
      final ev = _eveningHourRe.firstMatch(trimmed);
      if (ev != null) {
        final period = normalizeTurkishForMatch(ev.group(1) ?? '');
        var h = int.tryParse(ev.group(2) ?? '21') ?? 21;
        if ((period == 'aksam' || period == 'gece') && h < 12) {
          h += 12;
        }
        hour = h.clamp(0, 23);
      }
    }

    // 2. Günler çıkarımı
    final selectedDays = <int>{};
    if (norm.contains('hafta ici')) {
      selectedDays.addAll(<int>[1, 2, 3, 4, 5]);
    } else if (norm.contains('hafta sonu')) {
      selectedDays.addAll(<int>[6, 7]);
    } else {
      _dayMap.forEach((String k, int dayNum) {
        final keyNorm = normalizeTurkishForMatch(k);
        if (RegExp('\\b$keyNorm\\b').hasMatch(norm)) {
          selectedDays.add(dayNum);
        }
      });
    }
    final weekdays = selectedDays.isEmpty
        ? const <int>[1, 2, 3, 4, 5, 6, 7]
        : (selectedDays.toList()..sort());

    // 3. Kaynak çıkarımı
    final source = norm.contains('drive')
        ? AutomationSource.googleDrive
        : (fallbackSource ?? AutomationSource.safFolder);

    // 4. İşlem / AI çıkarımı
    var action = AutomationAction.importOnly;
    if (norm.contains('notebook')) {
      action = AutomationAction.importAndNotebookLm;
    } else if (norm.contains('gemini') || norm.contains('ozet')) {
      action = AutomationAction.importAndGemini;
    }

    // 5. Ders / Konu anahtar kelimesi çıkarımı
    var cleaned = trimmed
        .replaceAll(_timeRe, ' ')
        .replaceAll(_eveningHourRe, ' ')
        .replaceAll(
          RegExp(r"(?:goodnotes?|noteshelf|google\s+drive|drive)'?(?:t[ae]n|d[ae]n|daki|deki|a|e)?", caseSensitive: false),
          ' ',
        );
    // Ekli Türkçe saat / iyelik eklerini temizle
    cleaned = cleaned.replaceAll(
      RegExp(r"\b\d{1,2}\s*'?d[ae]n?\b", caseSensitive: false),
      ' ',
    );

    final rawWords = cleaned
        .split(RegExp(r'[\s,.;:!?/\\]+'))
        .map((String w) => w.replaceAll(RegExp("^['\"]+|['\"]+\$"), '').trim())
        .where((String w) => w.isNotEmpty)
        .toList();

    final kept = <String>[];
    for (final String w in rawWords) {
      final baseW = normalizeTurkishForMatch(
        w.replaceAll(RegExp(r"'[a-zA-ZçğıöşüÇĞİÖŞÜ]+$"), ''),
      );
      if (baseW.length < 2) continue;
      if (_stopWords.contains(baseW)) continue;
      if (RegExp(r'^\d+$').hasMatch(baseW)) continue;
      kept.add(w.replaceAll(RegExp(r"'[a-zA-ZçğıöşüÇĞİÖŞÜ]+$"), ''));
    }

    final keyword = kept.join(' ').trim();
    final title = keyword.isNotEmpty
        ? '${_titleCase(keyword)} Notları'
        : 'Goodnotes Otomatik Tarama';

    return NoteAutomationRule(
      id: id ?? 'auto-${DateTime.now().millisecondsSinceEpoch}',
      name: title,
      keywordFilter: keyword,
      source: source,
      driveFolderName: 'GoodNotes',
      hour: hour,
      minute: minute,
      weekdays: weekdays,
      action: action,
      enabled: true,
    );
  }

  static String _titleCase(String s) {
    return s
        .split(RegExp(r'\s+'))
        .where((String p) => p.isNotEmpty)
        .map((String p) => p[0].toUpperCase() + p.substring(1))
        .join(' ');
  }
}

/// Goodnotes Auto-Backup Google Drive klasöründeki .goodnotes/.pdf/.nsa dosyalarını filtreli indirir.
class DirectGoogleDriveClient {
  DirectGoogleDriveClient({HttpExecutor? executor})
      : _hasCustomExecutor = executor != null,
        _executor = executor ?? defaultDartIoHttpExecutor;

  final bool _hasCustomExecutor;
  final HttpExecutor _executor;
  static const String _driveRoot = 'https://www.googleapis.com/drive/v3';

  Map<String, String> _headers(String token) => <String, String>{
        'Authorization': 'Bearer ${token.trim()}',
        'Accept': 'application/json',
      };

  Future<List<int>?> _downloadBinaryDefault(
    Uri uri,
    Map<String, String> headers,
  ) async {
    final client = HttpClient();
    try {
      final req = await client.openUrl('GET', uri);
      headers.forEach((String k, String v) => req.headers.set(k, v));
      final resp = await req.close();
      if (resp.statusCode >= 400) return null;
      final out = <int>[];
      await for (final List<int> chunk in resp) {
        out.addAll(chunk);
      }
      return out;
    } finally {
      client.close();
    }
  }

  Future<List<DriveDownloadedNote>> fetchMatchingNotes({
    required String accessToken,
    required NoteAutomationRule rule,
    int maxFiles = 8,
  }) async {
    if (accessToken.trim().isEmpty) {
      throw const GoogleDriveSyncException(
        'Google Drive OAuth tokenı ayarlı değil. Ayarlar sekmesinden token ekleyin veya Cihaz Klasörü (SAF) seçin.',
      );
    }

    String? folderId;
    final folderName = rule.driveFolderName.trim();
    if (folderName.isNotEmpty) {
      final q = Uri.encodeQueryComponent(
        "mimeType='application/vnd.google-apps.folder' and name='$folderName' and trashed=false",
      );
      final folderResp = await _executor(
        'GET',
        Uri.parse('$_driveRoot/files?q=$q&fields=files(id,name)&pageSize=5'),
        _headers(accessToken),
        null,
      );
      if (folderResp.statusCode == 401 || folderResp.statusCode == 403) {
        throw GoogleDriveSyncException(
          'Google Drive yetkilendirme hatası (HTTP ${folderResp.statusCode}).',
          statusCode: folderResp.statusCode,
        );
      }
      if (folderResp.statusCode < 400) {
        final decoded = jsonDecode(folderResp.body) as Map<String, dynamic>;
        final files =
            decoded['files'] as List<dynamic>? ?? const <dynamic>[];
        if (files.isNotEmpty && files.first is Map<String, dynamic>) {
          folderId = (files.first as Map<String, dynamic>)['id']?.toString();
        }
      }
    }

    final queryParts = <String>['trashed=false'];
    if (folderId != null && folderId.isNotEmpty) {
      queryParts.add("'$folderId' in parents");
    }
    final listQ = Uri.encodeQueryComponent(queryParts.join(' and '));
    final listResp = await _executor(
      'GET',
      Uri.parse(
        '$_driveRoot/files?q=$listQ&fields=files(id,name,mimeType,modifiedTime)&orderBy=modifiedTime%20desc&pageSize=50',
      ),
      _headers(accessToken),
      null,
    );
    if (listResp.statusCode >= 400) {
      throw GoogleDriveSyncException(
        'Google Drive listeleme hatası (HTTP ${listResp.statusCode}): ${listResp.body}',
        statusCode: listResp.statusCode,
      );
    }

    final listDecoded = jsonDecode(listResp.body) as Map<String, dynamic>;
    final candidates =
        listDecoded['files'] as List<dynamic>? ?? const <dynamic>[];

    final out = <DriveDownloadedNote>[];
    for (final dynamic item in candidates) {
      if (out.length >= maxFiles) break;
      if (item is! Map<String, dynamic>) continue;
      final fileId = item['id']?.toString() ?? '';
      final name = item['name']?.toString() ?? '';
      if (fileId.isEmpty || name.isEmpty) continue;

      final lower = name.toLowerCase();
      final supported = lower.endsWith('.pdf') ||
          lower.endsWith('.goodnotes') ||
          lower.endsWith('.nsa');
      if (!supported) continue;

      final relPath = folderName.isNotEmpty ? '$folderName/$name' : name;
      if (!rule.matchesPath(relPath)) continue;

      final dlUri = Uri.parse('$_driveRoot/files/$fileId?alt=media');
      List<int> bytes;
      if (_hasCustomExecutor) {
        final dlResp = await _executor('GET', dlUri, _headers(accessToken), null);
        if (dlResp.statusCode >= 400) continue;
        bytes = utf8.encode(dlResp.body);
      } else {
        final raw = await _downloadBinaryDefault(dlUri, _headers(accessToken));
        if (raw == null) continue;
        bytes = raw;
      }

      out.add(
        DriveDownloadedNote(
          fileId: fileId,
          name: name,
          relativePath: relPath,
          bytesBase64: base64Encode(bytes),
        ),
      );
    }

    return out;
  }
}

/// Zamanlanmış veya manuel tetiklenen not otomasyon kuralını yürütür.
class NoteAutomationRunner {
  NoteAutomationRunner({
    required this.store,
    required this.bridge,
    required this.vault,
    required this.geminiClient,
    required this.notebookLmClient,
    required this.driveClient,
  });

  final LocalWorkspaceStore store;
  final ShareAndSafBridge bridge;
  final SecureVault vault;
  final DirectGeminiClient geminiClient;
  final DirectNotebookLmClient notebookLmClient;
  final DirectGoogleDriveClient driveClient;

  Future<AutomationRunResult> runRule(NoteAutomationRule rule) async {
    final candidatePaths = <String>[];

    if (rule.source == AutomationSource.safFolder) {
      final treeUri = store.settings.safFolderUri;
      if (treeUri == null || treeUri.trim().isEmpty) {
        const msg =
            'Önce Notlar veya Ayarlar sekmesinden Goodnotes dışa aktarma (SAF) klasörünü seçin.';
        await store.recordAutomationRun(
          rule.id,
          summary: msg,
          importedDelta: 0,
        );
        return AutomationRunResult(
          rule: rule,
          importedCount: 0,
          synthesizedCount: 0,
          summary: msg,
        );
      }
      final scanned = await bridge.scanSafDirectory(
        treeUri,
        keyword: rule.keywordFilter,
      );
      for (final String path in scanned) {
        if (rule.matchesPath(path)) {
          candidatePaths.add(path);
        }
      }
    } else {
      final driveToken = await vault.getSecret('google_drive_token') ?? '';
      final files = await driveClient.fetchMatchingNotes(
        accessToken: driveToken,
        rule: rule,
      );
      for (final DriveDownloadedNote f in files) {
        final localPath = await bridge.saveTempFile(f.name, f.bytesBase64);
        if (localPath != null && localPath.isNotEmpty) {
          candidatePaths.add(localPath);
        }
      }
    }

    var importedCount = 0;
    var synthesizedCount = 0;
    String? lastNoteId;
    StudyBundle? lastBundle;

    for (final String path in candidatePaths) {
      final parsed = await bridge.parseNoteFile(path);
      if (parsed == null) continue;
      if (!rule.matchesPath('${parsed.title} $path')) continue;

      final diff = store.previewDiff(parsed);
      final alreadyExists = store.notes.any(
        (SavedNoteRecord r) => r.notebook.notebookId == parsed.notebookId,
      );
      if (alreadyExists && diff.changedPages.isEmpty) {
        continue;
      }

      await store.upsertNote(parsed);
      lastNoteId = parsed.notebookId;
      importedCount++;

      final pagesToSend =
          diff.selectedPages.isNotEmpty ? diff.selectedPages : parsed.pages;

      if (rule.action == AutomationAction.importAndGemini) {
        final apiKey = await vault.getSecret('gemini_api_key');
        if (apiKey != null && apiKey.trim().isNotEmpty) {
          final bundle = await geminiClient.synthesize(
            apiKey: apiKey,
            notebook: parsed,
            selectedPages: pagesToSend,
            announcements: store.announcements,
            diffSavingsPercent: diff.savingsPercent,
          );
          await store.commitNoteDiff(
            parsed,
            savingsPercent: diff.savingsPercent,
          );
          lastBundle = await store.saveBundle(bundle);
          synthesizedCount++;
        }
      } else if (rule.action == AutomationAction.importAndNotebookLm) {
        final token = await vault.getSecret('gemini_notebook_token');
        final projectId = await vault.getSecret('gcp_project_id');
        if (token != null && token.trim().isNotEmpty) {
          final pushRes = await notebookLmClient.pushNote(
            accessToken: token,
            projectId: projectId,
            notebook: parsed,
            selectedPages: pagesToSend,
            announcements: store.announcements,
          );
          await store.commitNoteDiff(
            parsed,
            notebookLmUrl: pushRes.notebookUrl,
            savingsPercent: diff.savingsPercent,
          );
        }
      }
    }

    final summary = importedCount > 0
        ? '${rule.keywordFilter.isNotEmpty ? '"${rule.keywordFilter}" için ' : ''}$importedCount not alındı'
            '${synthesizedCount > 0 ? ', $synthesizedCount özet hazırlandı' : ''}.'
        : 'Eşleşen yeni/güncel not bulunamadı.';

    await store.recordAutomationRun(
      rule.id,
      summary: summary,
      importedDelta: importedCount,
    );

    return AutomationRunResult(
      rule: rule,
      importedCount: importedCount,
      synthesizedCount: synthesizedCount,
      summary: summary,
      lastImportedNoteId: lastNoteId,
      lastBundle: lastBundle,
    );
  }
}
