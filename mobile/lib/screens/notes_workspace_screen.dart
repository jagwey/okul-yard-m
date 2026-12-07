// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/studysync_models.dart';
import '../services/direct_gemini_client.dart';
import '../services/direct_notebooklm_client.dart';
import '../services/google_oauth_token_manager.dart';
import '../services/local_bundle_parser.dart';
import '../services/local_workspace_store.dart';
import '../services/secure_vault.dart';
import '../services/share_and_saf_bridge.dart';
import '../theme/app_theme.dart';
import '../widgets/editorial_components.dart';

class NotesWorkspaceScreen extends StatefulWidget {
  const NotesWorkspaceScreen({
    super.key,
    required this.store,
    required this.bridge,
    required this.vault,
    required this.geminiClient,
    required this.notebookLmClient,
    required this.onBundleReady,
    required this.onStoreChanged,
    required this.onOpenPasteSheet,
    required this.onOpenSettings,
    this.onOpenAutomations,
    this.initialSelectedNoteId,
    this.oauthManager,
  });

  final LocalWorkspaceStore store;
  final ShareAndSafBridge bridge;
  final SecureVault vault;
  final DirectGeminiClient geminiClient;
  final DirectNotebookLmClient notebookLmClient;
  final ValueChanged<StudyBundle> onBundleReady;
  final VoidCallback onStoreChanged;
  final Future<void> Function({
    ParsedNotebook? notebook,
    String? initialText,
  }) onOpenPasteSheet;
  final VoidCallback onOpenSettings;
  final VoidCallback? onOpenAutomations;
  final String? initialSelectedNoteId;
  final GoogleOAuthTokenManager? oauthManager;

  @override
  State<NotesWorkspaceScreen> createState() => _NotesWorkspaceScreenState();
}

class _NotesWorkspaceScreenState extends State<NotesWorkspaceScreen> {
  final TextEditingController _searchCtrl = TextEditingController();
  String? _selectedNoteId;
  bool _showMobileDetail = false;
  bool _busy = false;
  String? _statusMessage;
  bool _statusIsError = false;
  bool _needsSettingsAction = false;

  @override
  void initState() {
    super.initState();
    _selectedNoteId = widget.initialSelectedNoteId ??
        (widget.store.notes.isNotEmpty
            ? widget.store.notes.first.notebook.notebookId
            : null);
  }

  @override
  void didUpdateWidget(covariant NotesWorkspaceScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_selectedNoteId == null && widget.store.notes.isNotEmpty) {
      _selectedNoteId = widget.store.notes.first.notebook.notebookId;
    } else if (_selectedNoteId != null &&
        widget.store.notes.every(
          (SavedNoteRecord r) => r.notebook.notebookId != _selectedNoteId,
        )) {
      _selectedNoteId = widget.store.notes.isNotEmpty
          ? widget.store.notes.first.notebook.notebookId
          : null;
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  void _setStatus(
    String? msg, {
    bool isError = false,
    bool needsSettings = false,
  }) {
    if (!mounted) return;
    setState(() {
      _statusMessage = msg;
      _statusIsError = isError;
      _needsSettingsAction = needsSettings;
    });
  }

  SavedNoteRecord? _resolveSelected(List<SavedNoteRecord> all) {
    if (all.isEmpty) return null;
    if (_selectedNoteId != null) {
      for (final SavedNoteRecord r in all) {
        if (r.notebook.notebookId == _selectedNoteId) return r;
      }
    }
    return all.first;
  }

  Future<void> _pickAndImportNote() async {
    setState(() {
      _busy = true;
      _statusMessage = null;
    });
    try {
      final path = await widget.bridge.pickNoteFile();
      if (path == null || path.trim().isEmpty) {
        _setStatus('Dosya seçimi iptal edildi.');
        return;
      }
      final parsed = await widget.bridge.parseNoteFile(path);
      if (parsed == null) {
        _setStatus(
          'Seçilen dosya (.nsa, .pdf, .goodnotes) tablet ayrıştırıcısı tarafından okunamadı.',
          isError: true,
        );
        return;
      }
      final record = await widget.store.upsertNote(parsed);
      widget.onStoreChanged();
      if (!mounted) return;
      setState(() {
        _selectedNoteId = record.notebook.notebookId;
        _showMobileDetail = true;
      });
      _setStatus(
        '${record.notebook.title} (${record.notebook.pages.length} sayfa) çalışma alanına eklendi.',
      );
    } catch (e) {
      _setStatus('Not içe aktarılamadı: $e', isError: true);
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
        });
      }
    }
  }

  Future<void> _scanSafFolder() async {
    setState(() {
      _busy = true;
      _statusMessage = null;
    });
    try {
      var treeUri = widget.store.settings.safFolderUri;
      if (treeUri == null || treeUri.trim().isEmpty) {
        treeUri = await widget.bridge.pickSafDirectory();
        if (treeUri == null || treeUri.trim().isEmpty) {
          _setStatus('Klasör seçimi iptal edildi.');
          return;
        }
        await widget.store.updateSettings(
          widget.store.settings.copyWith(safFolderUri: treeUri),
        );
      }

      final entries = await widget.bridge.scanSafDirectoryEntries(treeUri);
      var importedCount = 0;
      String? lastImportedId;
      for (final SafScannedFile entry in entries) {
        final strippedTitle = entry.displayName
            .replaceFirst(
              RegExp(r'\.(pdf|goodnotes|nsa)$', caseSensitive: false),
              '',
            )
            .trim();
        final parsed = await widget.bridge.parseNoteFile(
          entry.path,
          overrideTitle: strippedTitle.isEmpty ? null : strippedTitle,
          stableKey: entry.relativePath,
        );
        if (parsed != null) {
          final rec = await widget.store.upsertNote(parsed);
          lastImportedId = rec.notebook.notebookId;
          importedCount++;
        }
      }
      widget.onStoreChanged();
      if (!mounted) return;
      if (lastImportedId != null) {
        setState(() {
          _selectedNoteId = lastImportedId;
          _showMobileDetail = true;
        });
      }
      _setStatus(
        importedCount > 0
            ? 'Klasör tarandı: $importedCount defter güncellendi.'
            : 'Seçilen klasörde desteklenen not dosyası bulunamadı.',
      );
    } catch (e) {
      _setStatus('Klasör taranırken hata oluştu: $e', isError: true);
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
        });
      }
    }
  }

  Future<void> _loadSampleNote() async {
    await widget.store.seedSampleData();
    widget.onStoreChanged();
    if (!mounted) return;
    setState(() {
      _selectedNoteId = 'sample-mat201';
      _showMobileDetail = true;
    });
    _setStatus('Örnek Diferansiyel Denklemler defteri ve özeti yüklendi.');
  }

  Future<void> _synthesizeWithGemini(SavedNoteRecord record) async {
    final apiKey = await widget.vault.getSecret('gemini_api_key');
    if (apiKey == null || apiKey.trim().isEmpty) {
      _setStatus(
        'Gemini API anahtarı bulunamadı. Ayarlar sekmesinden ücretsiz AI Studio anahtarınızı kaydedin veya "Web\'de Aç" kullanın.',
        isError: true,
        needsSettings: true,
      );
      return;
    }

    setState(() {
      _busy = true;
      _statusMessage = null;
      _needsSettingsAction = false;
    });

    try {
      final nb = record.notebook;
      final diff = widget.store.previewDiff(nb);
      final pagesToSend =
          diff.selectedPages.isNotEmpty ? diff.selectedPages : nb.pages;

      final bundle = await widget.geminiClient.synthesize(
        apiKey: apiKey,
        notebook: nb,
        selectedPages: pagesToSend,
        announcements: widget.store.announcements,
        diffSavingsPercent: diff.savingsPercent,
      );

      await widget.store.commitNoteDiff(
        nb,
        savingsPercent: diff.savingsPercent,
      );
      final saved = await widget.store.saveBundle(bundle);
      widget.onStoreChanged();
      widget.onBundleReady(saved);
    } on DirectGeminiException catch (e) {
      _setStatus(e.message, isError: true);
    } catch (e) {
      _setStatus('Gemini sentezleme hatası: $e', isError: true);
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
        });
      }
    }
  }

  Future<void> _pushToNotebookLm(SavedNoteRecord record) async {
    final oauthManager =
        widget.oauthManager ?? GoogleOAuthTokenManager(vault: widget.vault);
    setState(() {
      _busy = true;
      _statusMessage = null;
      _needsSettingsAction = false;
    });

    try {
      final token = await oauthManager.getValidAccessToken(
        fallbackTokenKey: GoogleOAuthTokenManager.notebookTokenKey,
      );
      if (token == null || token.trim().isEmpty) {
        _setStatus(
          'NotebookLM OAuth2 token ayarlı değil. Ayarlar sekmesinden token ekleyebilir veya "Web\'de Aç" ile notu panoya kopyalayabilirsiniz.',
          isError: true,
          needsSettings: true,
        );
        return;
      }
      final projectId = await widget.vault.getSecret('gcp_project_id');
      final nb = record.notebook;
      final diff = widget.store.previewDiff(nb);
      final pagesToSend =
          diff.selectedPages.isNotEmpty ? diff.selectedPages : nb.pages;

      final res = await widget.notebookLmClient.pushNote(
        accessToken: token,
        projectId: projectId,
        notebook: nb,
        selectedPages: pagesToSend,
        announcements: widget.store.announcements,
        onRefreshToken: () async {
          if (!await oauthManager.hasRefreshCredentials()) return null;
          return oauthManager.getValidAccessToken(
            fallbackTokenKey: GoogleOAuthTokenManager.notebookTokenKey,
            forceRefresh: true,
          );
        },
      );

      await Clipboard.setData(ClipboardData(text: res.recommendedPrompt));
      await widget.store.commitNoteDiff(
        nb,
        notebookLmUrl: res.notebookUrl,
        savingsPercent: diff.savingsPercent,
      );
      widget.onStoreChanged();
      _setStatus(
        'Not NotebookLM\'e yüklendi ve önerilen istem panoya kopyalandı. Web çalışma alanı açılıyor.',
      );

      final clip = await widget.bridge.openWebWorkspace(
        url: res.notebookUrl,
        title: 'NotebookLM — ${nb.title}',
      );
      if (clip.trim().isNotEmpty) {
        await widget.onOpenPasteSheet(notebook: nb, initialText: clip);
      }
    } on GoogleOAuthException catch (e) {
      _setStatus(e.message, isError: true, needsSettings: true);
    } on NotebookLmException catch (e) {
      _setStatus(e.message, isError: true);
    } catch (e) {
      _setStatus('NotebookLM gönderim hatası: $e', isError: true);
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
        });
      }
    }
  }

  Future<void> _openInWebWorkspace(SavedNoteRecord record) async {
    final nb = record.notebook;
    final diff = widget.store.previewDiff(nb);
    final pagesToSend =
        diff.selectedPages.isNotEmpty ? diff.selectedPages : nb.pages;
    final prompt = LocalBundleParser.buildSynthesisPrompt(
      nb,
      pagesToSend,
      widget.store.announcements,
    );
    await Clipboard.setData(ClipboardData(text: prompt));
    _setStatus(
      'Sentezleme istemi ve not bağlamı panoya kopyalandı. Web penceresinde yanıtı aldıktan sonra "Panoyu Aktar" butonuna basın.',
    );
    final targetUrl = (record.notebookLmUrl != null &&
            record.notebookLmUrl!.trim().isNotEmpty)
        ? record.notebookLmUrl!
        : (widget.store.settings.aiMode == 'notebooklm'
            ? 'https://notebook.google.com/'
            : 'https://gemini.google.com/app');

    final clip = await widget.bridge.openWebWorkspace(
      url: targetUrl,
      title: 'Gemini / NotebookLM',
    );
    if (clip.trim().isNotEmpty) {
      await widget.onOpenPasteSheet(notebook: nb, initialText: clip);
    }
  }

  Color _roleColor(EditorialColors ed, SemanticRole role) {
    switch (role) {
      case SemanticRole.homeworkTask:
        return ed.greenMark;
      case SemanticRole.confusedExplain:
        return ed.redMark;
      case SemanticRole.examImportant:
        return ed.amberMark;
      case SemanticRole.formulaTheorem:
        return ed.blueMark;
      case SemanticRole.normal:
        return ed.inkMuted;
    }
  }

  Widget _buildMasterList(BuildContext context, bool isWide) {
    final ed = StudySyncTheme.colorsOf(context);
    final filtered = widget.store.searchNotes(_searchCtrl.text);
    final selected = _resolveSelected(widget.store.notes);

    return Container(
      color: isWide ? ed.sidebar : ed.canvas,
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SectionKicker(
            title: 'Defterlerim',
            trailing: Text(
              '${widget.store.notes.length} kayıt',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _searchCtrl,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              isDense: true,
              prefixIcon: Icon(Icons.search, size: 18, color: ed.inkMuted),
              hintText: 'Defter, ders veya not ara',
              filled: true,
              fillColor: ed.surface,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: BorderSide(color: ed.hairline),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: BorderSide(color: ed.hairline),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              FilledButton.icon(
                key: const Key('add-note-btn'),
                onPressed: _busy ? null : _pickAndImportNote,
                icon: const Icon(Icons.add, size: 18),
                label: const Text('Not Ekle'),
              ),
              OutlinedButton.icon(
                key: const Key('scan-saf-btn'),
                onPressed: _busy ? null : _scanSafFolder,
                icon: const Icon(Icons.folder_open_outlined, size: 18),
                label: const Text('Klasör Tara'),
              ),
              if (widget.onOpenAutomations != null)
                OutlinedButton.icon(
                  key: const Key('open-automations-btn'),
                  onPressed: _busy ? null : widget.onOpenAutomations,
                  icon: const Icon(Icons.schedule_outlined, size: 18),
                  label: Text(
                    widget.store.automations.isEmpty
                        ? 'Otomasyon'
                        : 'Otomasyon (${widget.store.automations.length})',
                  ),
                ),
            ],
          ),
          const SizedBox(height: 4),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              key: const Key('seed-sample-btn'),
              onPressed: _busy ? null : _loadSampleNote,
              child: const Text('Örnek Not Yükle'),
            ),
          ),
          Divider(color: ed.hairline, height: 1),
          const SizedBox(height: 6),
          Expanded(
            child: filtered.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(
                        widget.store.notes.isEmpty
                            ? 'Henüz defter yok.'
                            : 'Aramayla eşleşen defter bulunamadı.',
                        style: Theme.of(context).textTheme.bodySmall,
                        textAlign: TextAlign.center,
                      ),
                    ),
                  )
                : ListView.separated(
                    itemCount: filtered.length,
                    separatorBuilder: (_, __) =>
                        Divider(color: ed.hairline, height: 1),
                    itemBuilder: (BuildContext context, int i) {
                      final rec = filtered[i];
                      final isSelected = selected?.notebook.notebookId ==
                          rec.notebook.notebookId;
                      return InkWell(
                        onTap: () {
                          setState(() {
                            _selectedNoteId = rec.notebook.notebookId;
                            _showMobileDetail = true;
                            _statusMessage = null;
                          });
                        },
                        child: Container(
                          decoration: BoxDecoration(
                            color: isSelected
                                ? ed.surface
                                : Colors.transparent,
                            border: Border(
                              left: BorderSide(
                                color: isSelected
                                    ? ed.accent
                                    : Colors.transparent,
                                width: 3,
                              ),
                            ),
                          ),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 12,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(
                                rec.notebook.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context)
                                    .textTheme
                                    .titleMedium
                                    ?.copyWith(fontSize: 15),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                '${rec.notebook.sourceFormat} · ${rec.notebook.pages.length} sayfa'
                                '${rec.lastDiffSavingsPercent > 0 ? ' · %${rec.lastDiffSavingsPercent.toStringAsFixed(0)} tasarruf' : ''}',
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyDetail(BuildContext context) {
    final ed = StudySyncTheme.colorsOf(context);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const SectionKicker(title: 'Çalışma Alanı'),
              const SizedBox(height: 16),
              Text(
                'Noteshelf (.nsa), PDF veya Goodnotes defterinizi ekleyin',
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 10),
              Text(
                'El yazısı renkleriniz (yeşil ödev, kırmızı anlaşılmayan, sarı sınav vurgusu, mavi formül) cihaz içinde analiz edilir. '
                'Sunucuya gerek olmadan doğrudan Gemini, NotebookLM veya kopyala-yapıştır ile özet oluşturabilirsiniz.',
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: ed.inkMuted,
                    ),
              ),
              const SizedBox(height: 20),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: <Widget>[
                  FilledButton.icon(
                    onPressed: _busy ? null : _pickAndImportNote,
                    icon: const Icon(Icons.note_add_outlined, size: 18),
                    label: const Text('Not Ekle'),
                  ),
                  OutlinedButton(
                    onPressed: _busy ? null : _loadSampleNote,
                    child: const Text('Örnek Not Yükle'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDetailPane(
    BuildContext context,
    SavedNoteRecord record,
    bool isWide,
  ) {
    final ed = StudySyncTheme.colorsOf(context);
    final nb = record.notebook;
    final diff = widget.store.previewDiff(nb);
    final changedIds =
        diff.changedPages.map((ParsedPage p) => p.pageId).toSet();

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 740),
        child: ListView(
          padding: EdgeInsets.symmetric(
            horizontal: isWide ? 28 : 16,
            vertical: 20,
          ),
          children: <Widget>[
            if (!isWide) ...<Widget>[
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () {
                    setState(() {
                      _showMobileDetail = false;
                    });
                  },
                  icon: const Icon(Icons.chevron_left, size: 18),
                  label: const Text('Defterler'),
                ),
              ),
              const SizedBox(height: 4),
            ],
            SectionKicker(
              title: nb.effectiveCourseName,
              trailing: Text(
                '${nb.pages.length} sayfa · %${diff.savingsPercent.toStringAsFixed(0)} diff tasarrufu',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        nb.title,
                        style: Theme.of(context).textTheme.headlineSmall,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Biçim: ${nb.sourceFormat} · ${diff.changedPages.length} güncel + ${diff.contextPages.length} bağlam sayfası seçili',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Defteri Sil',
                  onPressed: _busy
                      ? null
                      : () async {
                          await widget.store.deleteNote(nb.notebookId);
                          widget.onStoreChanged();
                          if (mounted) {
                            setState(() {
                              _showMobileDetail = false;
                            });
                          }
                        },
                  icon: Icon(Icons.delete_outline, color: ed.inkMuted),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 16,
              runSpacing: 8,
              children: <Widget>[
                InkDotCount(
                  color: ed.greenMark,
                  label: 'Ödev',
                  count: nb.countRole(SemanticRole.homeworkTask),
                ),
                InkDotCount(
                  color: ed.redMark,
                  label: 'Anlaşılmayan',
                  count: nb.countRole(SemanticRole.confusedExplain),
                ),
                InkDotCount(
                  color: ed.amberMark,
                  label: 'Sınavda Çıkar',
                  count: nb.countRole(SemanticRole.examImportant),
                ),
                InkDotCount(
                  color: ed.blueMark,
                  label: 'Formül',
                  count: nb.countRole(SemanticRole.formulaTheorem),
                ),
              ],
            ),
            if (nb.parseWarnings.isNotEmpty) ...<Widget>[
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: ed.surface,
                  border: Border(
                    left: BorderSide(color: ed.amberMark, width: 3),
                  ),
                ),
                child: Text(
                  nb.parseWarnings.join(' '),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            ],
            const SizedBox(height: 18),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                FilledButton.icon(
                  key: const Key('gemini-synth-btn'),
                  onPressed: _busy ? null : () => _synthesizeWithGemini(record),
                  icon: const Icon(Icons.auto_awesome_outlined, size: 17),
                  label: const Text('Gemini ile Özetle'),
                ),
                OutlinedButton.icon(
                  key: const Key('notebooklm-push-btn'),
                  onPressed: _busy ? null : () => _pushToNotebookLm(record),
                  icon: const Icon(Icons.menu_book_outlined, size: 17),
                  label: const Text("NotebookLM'e Gönder"),
                ),
                OutlinedButton.icon(
                  key: const Key('open-web-ai-btn'),
                  onPressed: _busy ? null : () => _openInWebWorkspace(record),
                  icon: const Icon(Icons.open_in_browser_outlined, size: 17),
                  label: const Text("Web'de Aç"),
                ),
                OutlinedButton.icon(
                  key: const Key('paste-response-btn'),
                  onPressed: _busy
                      ? null
                      : () => widget.onOpenPasteSheet(notebook: nb),
                  icon: const Icon(Icons.content_paste_outlined, size: 17),
                  label: const Text('Yanıtı Yapıştır'),
                ),
              ],
            ),
            if (_busy) ...<Widget>[
              const SizedBox(height: 14),
              LinearProgressIndicator(
                minHeight: 2,
                color: ed.accent,
                backgroundColor: ed.hairline,
              ),
            ],
            if (_statusMessage != null) ...<Widget>[
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: ed.surface,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: ed.hairline),
                ),
                child: Row(
                  children: <Widget>[
                    Container(
                      width: 3,
                      height: 36,
                      color: _statusIsError ? ed.redMark : ed.greenMark,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        _statusMessage!,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: ed.ink,
                            ),
                      ),
                    ),
                    if (_needsSettingsAction) ...<Widget>[
                      const SizedBox(width: 8),
                      TextButton(
                        onPressed: widget.onOpenSettings,
                        child: const Text('Ayarları Aç'),
                      ),
                    ],
                  ],
                ),
              ),
            ],
            const SizedBox(height: 24),
            const SectionKicker(title: 'Sayfalar'),
            const SizedBox(height: 12),
            ...nb.pages.map((ParsedPage page) {
              final isChanged = changedIds.contains(page.pageId);
              return Container(
                margin: const EdgeInsets.only(bottom: 14),
                decoration: BoxDecoration(
                  color: ed.surface,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: ed.hairline),
                ),
                child: Container(
                  decoration: BoxDecoration(
                    border: Border(
                      left: BorderSide(
                        color: isChanged ? ed.accent : Colors.transparent,
                        width: 3,
                      ),
                    ),
                  ),
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: <Widget>[
                          Text(
                            'Sayfa ${page.pageIndex}'
                            '${page.sessionDate != null ? ' · ${page.sessionDate}' : ''}',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          if (isChanged)
                            Text(
                              'Güncel',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: ed.accent,
                              ),
                            ),
                        ],
                      ),
                      if (page.textContent.trim().isNotEmpty) ...<Widget>[
                        const SizedBox(height: 8),
                        SelectableText(
                          page.textContent.trim(),
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                      ],
                      if (page.annotations.isNotEmpty) ...<Widget>[
                        const SizedBox(height: 12),
                        Divider(color: ed.hairline, height: 1),
                        const SizedBox(height: 10),
                        ...page.annotations.map((SemanticAnnotation ann) {
                          final color = _roleColor(ed, ann.role);
                          final detail =
                              (ann.textHint != null && ann.textHint!.trim().isNotEmpty)
                                  ? ann.textHint!.trim()
                                  : '${ann.strokeCount} vuruş';
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                Padding(
                                  padding: const EdgeInsets.only(top: 6),
                                  child: Container(
                                    width: 7,
                                    height: 7,
                                    decoration: BoxDecoration(
                                      color: color,
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    detail.toLowerCase().startsWith(
                                          '${ann.role.turkishLabel.toLowerCase()}:',
                                        )
                                        ? detail
                                        : '${ann.role.turkishLabel}: $detail',
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodyMedium
                                        ?.copyWith(fontSize: 13.5),
                                  ),
                                ),
                              ],
                            ),
                          );
                        }),
                      ],
                    ],
                  ),
                ),
              );
            }),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ed = StudySyncTheme.colorsOf(context);
    final selected = _resolveSelected(widget.store.notes);

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final isWide = constraints.maxWidth >= 760;
        if (isWide) {
          return Row(
            children: <Widget>[
              SizedBox(
                width: 290,
                child: _buildMasterList(context, true),
              ),
              VerticalDivider(width: 1, thickness: 1, color: ed.hairline),
              Expanded(
                child: selected == null
                    ? _buildEmptyDetail(context)
                    : _buildDetailPane(context, selected, true),
              ),
            ],
          );
        }

        if (_showMobileDetail && selected != null) {
          return _buildDetailPane(context, selected, false);
        }
        return _buildMasterList(context, false);
      },
    );
  }
}
