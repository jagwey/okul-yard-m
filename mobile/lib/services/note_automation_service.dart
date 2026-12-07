import 'dart:convert';
import 'dart:io';

import '../models/studysync_models.dart';
import 'direct_gemini_client.dart';
import 'direct_notebooklm_client.dart';
import 'google_oauth_token_manager.dart';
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
    r"(?:saat\s*)?(\d{1,2})[:.](\d{2})(?:\s*'?(?:d[ae]|t[ae])n?)?|\bsaat\s+(\d{1,2})(?:\s*'?(?:d[ae]|t[ae])n?)?\b|\b(\d{1,2})\s*'?(?:d[ae]|t[ae])n?\b",
    caseSensitive: false,
  );
  static final RegExp _eveningHourRe = RegExp(
    r"(?:ak[sş]am|gece|sabah|[oö][gğ]len)\s+(\d{1,2})(?:\s*'?(?:d[ae]|t[ae])n?)?\b",
    caseSensitive: false,
  );

  // Uzun gün adları kısalardan önce gelir (pazartesi -> pazar, cumartesi -> cuma çakışmasını önler).
  static const List<MapEntry<String, int>> _orderedDayEntries =
      <MapEntry<String, int>>[
    MapEntry<String, int>('pazartesi', 1),
    MapEntry<String, int>('cumartesi', 6),
    MapEntry<String, int>('carsamba', 3),
    MapEntry<String, int>('persembe', 4),
    MapEntry<String, int>('sali', 2),
    MapEntry<String, int>('cuma', 5),
    MapEntry<String, int>('pazar', 7),
    MapEntry<String, int>('pzt', 1),
    MapEntry<String, int>('cmt', 6),
  ];

  static final RegExp _dayTokenRe = RegExp(
    r'^(?:pazartesi|cumartesi|carsamba|persembe|sali|cuma|pazar|pzt|cmt)[a-z]*$',
  );

  static final Set<String> _stopWords = <String>{
    'her',
    'hergun',
    'gun',
    'gün',
    'gunleri',
    'gunu',
    'gunluk',
    'gunde',
    'hafta',
    'haftada',
    'ici',
    'içi',
    'sonu',
    'saat',
    'saatte',
    'goodnotes',
    'goodnote',
    'noteshelf',
    'drive',
    'google',
    'klasor',
    'klasör',
    'klasorden',
    'klasörden',
    'klasorunden',
    'klasorundeki',
    'dosya',
    'dosyalari',
    'dosyalarimi',
    'uygulama',
    'not',
    'notum',
    'notumu',
    'notlar',
    'notlarim',
    'notlarimi',
    'notlari',
    'notları',
    'notunu',
    'notlarini',
    'notlarını',
    'ders',
    'dersi',
    'dersler',
    'dersleri',
    'derslerini',
    'derslerimi',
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
    'otomatik',
    'olarak',
    'sonra',
    'once',
    'yap',
    'olustur',
    'hazirla',
    'yedek',
    'yedeginden',
    'pdf',
    'pdfleri',
    'pdflerini',
    've',
    'de',
    'da',
    'te',
    'ta',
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
    var matchedTime = false;
    final tm = _timeRe.firstMatch(trimmed);
    if (tm != null) {
      matchedTime = true;
      if (tm.group(1) != null && tm.group(2) != null) {
        hour = (int.tryParse(tm.group(1)!) ?? 21).clamp(0, 23);
        minute = (int.tryParse(tm.group(2)!) ?? 0).clamp(0, 59);
      } else if (tm.group(3) != null) {
        hour = (int.tryParse(tm.group(3)!) ?? 21).clamp(0, 23);
      } else if (tm.group(4) != null) {
        hour = (int.tryParse(tm.group(4)!) ?? 21).clamp(0, 23);
      }
    } else {
      final ev = _eveningHourRe.firstMatch(trimmed);
      if (ev != null) {
        matchedTime = true;
        hour = (int.tryParse(ev.group(1) ?? '21') ?? 21).clamp(0, 23);
      }
    }

    if (matchedTime) {
      if (norm.contains('aksam') || norm.contains('gece')) {
        if (hour == 12 && norm.contains('gece')) {
          hour = 0;
        } else if (hour >= 1 && hour < 12) {
          hour += 12;
        }
      } else if (norm.contains('oglen') && hour >= 1 && hour <= 5) {
        hour += 12;
      }
      hour = hour.clamp(0, 23);
    }

    // 2. Günler çıkarımı
    final selectedDays = <int>{};
    if (norm.contains('hafta ici')) {
      selectedDays.addAll(<int>[1, 2, 3, 4, 5]);
    } else if (norm.contains('hafta sonu')) {
      selectedDays.addAll(<int>[6, 7]);
    } else {
      var dayNorm = norm;
      for (final MapEntry<String, int> entry in _orderedDayEntries) {
        final re = RegExp('\\b${entry.key}[a-z]*');
        if (re.hasMatch(dayNorm)) {
          selectedDays.add(entry.value);
          dayNorm = dayNorm.replaceAll(re, ' ');
        }
      }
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
          RegExp(
            r"(?:goodnotes?|noteshelf|google\s+drive|drive)'?(?:t[ae]n|d[ae]n|daki|deki|a|e)?",
            caseSensitive: false,
          ),
          ' ',
        );
    // Ekli Türkçe saat / iyelik eklerini temizle
    cleaned = cleaned.replaceAll(
      RegExp(r"\b\d{1,2}\s*'?(?:d[ae]|t[ae])n?\b", caseSensitive: false),
      ' ',
    );

    final rawWords = cleaned
        .split(RegExp(r'[\s,.;:!?/\\]+'))
        .map((String w) => w.replaceAll(RegExp("^['\"]+|['\"]+\$"), '').trim())
        .where((String w) => w.isNotEmpty)
        .toList();

    final kept = <String>[];
    for (final String w in rawWords) {
      final stripped = w.replaceAll(RegExp(r"'[a-zA-ZçğıöşüÇĞİÖŞÜ]+$"), '');
      final baseW = normalizeTurkishForMatch(stripped);
      if (baseW.length < 2) continue;
      if (_stopWords.contains(baseW)) continue;
      if (_dayTokenRe.hasMatch(baseW)) continue;
      if (RegExp(r'^\d+$').hasMatch(baseW)) continue;
      kept.add(stripped);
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

class _DriveDirNode {
  const _DriveDirNode({
    required this.folderId,
    required this.prefix,
    required this.depth,
  });

  final String? folderId;
  final String prefix;
  final int depth;
}

class _CandidateNoteFile {
  const _CandidateNoteFile({
    required this.path,
    required this.relativePath,
    required this.displayName,
  });

  final String path;
  final String relativePath;
  final String displayName;
}

/// Goodnotes Auto-Backup Google Drive klasöründeki .goodnotes/.pdf/.nsa dosyalarını filtreli indirir.
class DirectGoogleDriveClient {
  DirectGoogleDriveClient({HttpExecutor? executor})
      : _hasCustomExecutor = executor != null,
        _executor = executor ?? defaultDartIoHttpExecutor;

  final bool _hasCustomExecutor;
  final HttpExecutor _executor;
  static const String _driveRoot = 'https://www.googleapis.com/drive/v3';
  static const int _maxFolderDepth = 4;

  Map<String, String> _headers(String token) => <String, String>{
        'Authorization': 'Bearer ${token.trim()}',
        'Accept': 'application/json',
      };

  Future<List<int>?> _downloadBinaryDefault(
    Uri uri,
    Map<String, String> headers,
  ) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20);
    try {
      final req = await client.openUrl('GET', uri);
      headers.forEach((String k, String v) => req.headers.set(k, v));
      final resp = await req.close().timeout(const Duration(seconds: 90));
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

    String? rootFolderId;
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
          rootFolderId =
              (files.first as Map<String, dynamic>)['id']?.toString();
        }
      }
    }

    final queue = <_DriveDirNode>[
      _DriveDirNode(folderId: rootFolderId, prefix: folderName, depth: 0),
    ];
    final visitedFolders = <String>{
      if (rootFolderId != null && rootFolderId.isNotEmpty) rootFolderId,
    };

    final out = <DriveDownloadedNote>[];
    while (queue.isNotEmpty && out.length < maxFiles) {
      final node = queue.removeAt(0);
      final queryParts = <String>['trashed=false'];
      if (node.folderId != null && node.folderId!.isNotEmpty) {
        queryParts.add("'${node.folderId}' in parents");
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

      for (final dynamic item in candidates) {
        if (out.length >= maxFiles) break;
        if (item is! Map<String, dynamic>) continue;
        final fileId = item['id']?.toString() ?? '';
        final name = item['name']?.toString() ?? '';
        final mimeType = item['mimeType']?.toString() ?? '';
        if (fileId.isEmpty || name.isEmpty) continue;

        if (mimeType == 'application/vnd.google-apps.folder') {
          if (node.depth < _maxFolderDepth && visitedFolders.add(fileId)) {
            final nextPrefix =
                node.prefix.isNotEmpty ? '${node.prefix}/$name' : name;
            queue.add(
              _DriveDirNode(
                folderId: fileId,
                prefix: nextPrefix,
                depth: node.depth + 1,
              ),
            );
          }
          continue;
        }

        final lower = name.toLowerCase();
        final supported = lower.endsWith('.pdf') ||
            lower.endsWith('.goodnotes') ||
            lower.endsWith('.nsa');
        if (!supported) continue;

        final relPath = node.prefix.isNotEmpty ? '${node.prefix}/$name' : name;
        if (!rule.matchesPath(relPath)) continue;

        final dlUri = Uri.parse('$_driveRoot/files/$fileId?alt=media');
        List<int> bytes;
        if (_hasCustomExecutor) {
          final dlResp =
              await _executor('GET', dlUri, _headers(accessToken), null);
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
    this.oauthManager,
  });

  final LocalWorkspaceStore store;
  final ShareAndSafBridge bridge;
  final SecureVault vault;
  final DirectGeminiClient geminiClient;
  final DirectNotebookLmClient notebookLmClient;
  final DirectGoogleDriveClient driveClient;
  final GoogleOAuthTokenManager? oauthManager;

  static String? _stripExt(String displayName) {
    final cleaned = displayName
        .replaceFirst(RegExp(r'\.(pdf|goodnotes|nsa)$', caseSensitive: false), '')
        .trim();
    return cleaned.isEmpty ? null : cleaned;
  }

  Future<AutomationRunResult> runRule(
    NoteAutomationRule rule, {
    bool isScheduled = false,
  }) async {
    if (isScheduled) {
      DateTime? latestRunAt = rule.lastRunAt;
      for (final NoteAutomationRule stored in store.automations) {
        if (stored.id == rule.id && stored.lastRunAt != null) {
          if (latestRunAt == null || stored.lastRunAt!.isAfter(latestRunAt)) {
            latestRunAt = stored.lastRunAt;
          }
        }
      }
      if (latestRunAt != null &&
          DateTime.now().toUtc().difference(latestRunAt.toUtc()).inSeconds <
              90) {
        return AutomationRunResult(
          rule: rule,
          importedCount: 0,
          synthesizedCount: 0,
          summary: 'Son 90 saniyede zaten çalıştırıldı.',
        );
      }
    }

    final candidates = <_CandidateNoteFile>[];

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
      final scanned = await bridge.scanSafDirectoryEntries(
        treeUri,
        keyword: rule.keywordFilter,
      );
      for (final SafScannedFile entry in scanned) {
        if (rule.matchesPath(entry.relativePath)) {
          candidates.add(
            _CandidateNoteFile(
              path: entry.path,
              relativePath: entry.relativePath,
              displayName: entry.displayName,
            ),
          );
        }
      }
    } else {
      final driveToken = oauthManager != null
          ? (await oauthManager!.getValidAccessToken(
                fallbackTokenKey: GoogleOAuthTokenManager.driveTokenKey,
              )) ??
              ''
          : (await vault.getSecret(GoogleOAuthTokenManager.driveTokenKey)) ??
              '';
      List<DriveDownloadedNote> files;
      try {
        files = await driveClient.fetchMatchingNotes(
          accessToken: driveToken,
          rule: rule,
        );
      } on GoogleDriveSyncException catch (e) {
        if ((e.statusCode == 401 || e.statusCode == 403) &&
            oauthManager != null &&
            await oauthManager!.hasRefreshCredentials()) {
          final refreshed = (await oauthManager!.getValidAccessToken(
                fallbackTokenKey: GoogleOAuthTokenManager.driveTokenKey,
                forceRefresh: true,
              )) ??
              '';
          files = await driveClient.fetchMatchingNotes(
            accessToken: refreshed,
            rule: rule,
          );
        } else {
          rethrow;
        }
      }
      for (final DriveDownloadedNote f in files) {
        final localPath = await bridge.saveTempFile(f.name, f.bytesBase64);
        if (localPath != null && localPath.isNotEmpty) {
          candidates.add(
            _CandidateNoteFile(
              path: localPath,
              relativePath: f.relativePath,
              displayName: f.name,
            ),
          );
        }
      }
    }

    var importedCount = 0;
    var synthesizedCount = 0;
    String? lastNoteId;
    StudyBundle? lastBundle;

    for (final _CandidateNoteFile entry in candidates) {
      final parsed = await bridge.parseNoteFile(
        entry.path,
        overrideTitle: _stripExt(entry.displayName),
        stableKey: entry.relativePath,
      );
      if (parsed == null) continue;
      if (!rule.matchesPath('${parsed.title} ${entry.relativePath}')) continue;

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
        final token = oauthManager != null
            ? await oauthManager!.getValidAccessToken(
                fallbackTokenKey: GoogleOAuthTokenManager.notebookTokenKey,
              )
            : await vault.getSecret(GoogleOAuthTokenManager.notebookTokenKey);
        final projectId = await vault.getSecret('gcp_project_id');
        if (token != null && token.trim().isNotEmpty) {
          final pushRes = await notebookLmClient.pushNote(
            accessToken: token,
            projectId: projectId,
            notebook: parsed,
            selectedPages: pagesToSend,
            announcements: store.announcements,
            onRefreshToken: oauthManager == null
                ? null
                : () async {
                    if (!await oauthManager!.hasRefreshCredentials()) {
                      return null;
                    }
                    return oauthManager!.getValidAccessToken(
                      fallbackTokenKey:
                          GoogleOAuthTokenManager.notebookTokenKey,
                      forceRefresh: true,
                    );
                  },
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
