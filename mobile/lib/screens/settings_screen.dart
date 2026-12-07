// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../models/studysync_models.dart';
import '../services/google_oauth_token_manager.dart';
import '../services/local_workspace_store.dart';
import '../services/secure_vault.dart';
import '../services/share_and_saf_bridge.dart';
import '../theme/app_theme.dart';
import '../widgets/editorial_components.dart';
import 'lms_and_deadlines_screen.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    required this.store,
    required this.vault,
    required this.bridge,
    required this.onSettingsChanged,
    required this.onDataChanged,
    this.onOpenAutomations,
    this.oauthManager,
  });

  final LocalWorkspaceStore store;
  final SecureVault vault;
  final ShareAndSafBridge bridge;
  final VoidCallback onSettingsChanged;
  final VoidCallback onDataChanged;
  final VoidCallback? onOpenAutomations;
  final GoogleOAuthTokenManager? oauthManager;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final TextEditingController _geminiKeyCtrl = TextEditingController();
  final TextEditingController _notebookTokenCtrl = TextEditingController();
  final TextEditingController _gcpProjectCtrl = TextEditingController();
  final TextEditingController _driveTokenCtrl = TextEditingController();
  final TextEditingController _oauthJsonCtrl = TextEditingController();
  final TextEditingController _companionUrlCtrl = TextEditingController();

  late final GoogleOAuthTokenManager _oauthManager;
  bool _hideGemini = true;
  bool _hideToken = true;
  bool _hideDrive = true;
  bool _hasRefreshCredentials = false;
  String? _statusMessage;

  @override
  void initState() {
    super.initState();
    _oauthManager =
        widget.oauthManager ?? GoogleOAuthTokenManager(vault: widget.vault);
    _companionUrlCtrl.text = widget.store.settings.companionServerUrl;
    _loadSecrets();
  }

  @override
  void dispose() {
    _geminiKeyCtrl.dispose();
    _notebookTokenCtrl.dispose();
    _gcpProjectCtrl.dispose();
    _driveTokenCtrl.dispose();
    _oauthJsonCtrl.dispose();
    _companionUrlCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadSecrets() async {
    final g = await widget.vault.getSecret('gemini_api_key');
    final n = await widget.vault.getSecret('gemini_notebook_token');
    final p = await widget.vault.getSecret('gcp_project_id');
    final d = await widget.vault.getSecret('google_drive_token');
    final hasRefresh = await _oauthManager.hasRefreshCredentials();
    if (!mounted) return;
    setState(() {
      _geminiKeyCtrl.text = g ?? '';
      _notebookTokenCtrl.text = n ?? '';
      _gcpProjectCtrl.text = p ?? '';
      _driveTokenCtrl.text = d ?? '';
      _hasRefreshCredentials = hasRefresh;
    });
  }

  Future<void> _saveSecretsAndCompanion() async {
    final g = _geminiKeyCtrl.text.trim();
    final n = _notebookTokenCtrl.text.trim();
    final p = _gcpProjectCtrl.text.trim();
    final d = _driveTokenCtrl.text.trim();
    final oauthJson = _oauthJsonCtrl.text.trim();
    final url = _companionUrlCtrl.text.trim();

    if (g.isNotEmpty) {
      await widget.vault.putSecret('gemini_api_key', g);
    } else {
      await widget.vault.deleteSecret('gemini_api_key');
    }
    if (n.isNotEmpty) {
      await widget.vault.putSecret('gemini_notebook_token', n);
    } else {
      await widget.vault.deleteSecret('gemini_notebook_token');
    }
    if (p.isNotEmpty) {
      await widget.vault.putSecret('gcp_project_id', p);
    } else {
      await widget.vault.deleteSecret('gcp_project_id');
    }
    if (d.isNotEmpty) {
      await widget.vault.putSecret('google_drive_token', d);
    } else {
      await widget.vault.deleteSecret('google_drive_token');
    }

    var msg = 'Anahtarlar cihaz içi Android Keystore kasasına kaydedildi.';
    if (oauthJson.isNotEmpty) {
      try {
        final imported = await _oauthManager.importAuthorizedUserJson(oauthJson);
        if (imported) {
          final refreshedNotebook =
              await widget.vault.getSecret('gemini_notebook_token');
          final refreshedDrive =
              await widget.vault.getSecret('google_drive_token');
          final savedProject = await widget.vault.getSecret('gcp_project_id');
          _notebookTokenCtrl.text = refreshedNotebook ?? '';
          _driveTokenCtrl.text = refreshedDrive ?? '';
          if (_gcpProjectCtrl.text.trim().isEmpty &&
              savedProject != null &&
              savedProject.trim().isNotEmpty) {
            _gcpProjectCtrl.text = savedProject;
          }
          _oauthJsonCtrl.clear();
          _hasRefreshCredentials = true;
          msg =
              'Anahtarlar kaydedildi ve Google OAuth otomatik yenileme etkinleştirildi.';
        } else {
          msg =
              'Anahtarlar kaydedildi ancak OAuth JSON geçersiz (refresh_token ve client_id gerekli).';
        }
      } catch (e) {
        msg = 'OAuth otomatik yenileme doğrulaması başarısız: $e';
      }
    }

    await widget.store.updateSettings(
      widget.store.settings.copyWith(companionServerUrl: url),
    );
    widget.onSettingsChanged();

    if (mounted) {
      setState(() {
        _statusMessage = msg;
      });
    }
  }

  Future<void> _pickSafFolder() async {
    final uri = await widget.bridge.pickSafDirectory();
    if (uri == null || uri.trim().isEmpty) return;
    await widget.store.updateSettings(
      widget.store.settings.copyWith(safFolderUri: uri),
    );
    widget.onSettingsChanged();
    if (mounted) {
      setState(() {
        _statusMessage = 'Varsayılan not klasörü güncellendi.';
      });
    }
  }

  Future<void> _confirmClearAll() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: const Text('Yerel Verileri Temizle'),
        content: const Text(
          'Tabletteki kayıtlı defterler, özetler, kart ilerlemeleri ve LMS duyuruları silinecek. Devam edilsin mi?',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Vazgeç'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Temizle'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await widget.store.clearAllData();
      widget.onDataChanged();
      if (mounted) {
        setState(() {
          _statusMessage = 'Yerel çalışma alanı temizlendi.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final ed = StudySyncTheme.colorsOf(context);
    final settings = widget.store.settings;

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 740),
        child: ListView(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
          children: <Widget>[
            const SectionKicker(title: 'Görünüm & Tema'),
            const SizedBox(height: 12),
            SegmentedButton<String>(
              segments: const <ButtonSegment<String>>[
                ButtonSegment<String>(value: 'paper', label: Text('Sıcak Kağıt')),
                ButtonSegment<String>(value: 'dark', label: Text('Koyu Antrasit')),
                ButtonSegment<String>(value: 'system', label: Text('Sistem')),
              ],
              selected: <String>{settings.themePreference},
              onSelectionChanged: (Set<String> val) async {
                await widget.store.updateSettings(
                  settings.copyWith(themePreference: val.first),
                );
                widget.onSettingsChanged();
              },
            ),
            const SizedBox(height: 24),
            const SectionKicker(title: 'Üniversite & Defter Klasörü'),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue:
                  findUniversityById(settings.universityId).universityId,
              isExpanded: true,
              decoration: InputDecoration(
                labelText: 'Varsayılan Üniversite',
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
              items: kTurkishUniversities
                  .map(
                    (UniversityConfig u) => DropdownMenuItem<String>(
                      value: u.universityId,
                      child: Text(
                        u.universityName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  )
                  .toList(),
              onChanged: (String? id) async {
                if (id == null) return;
                await widget.store.updateSettings(
                  settings.copyWith(universityId: id),
                );
                widget.onSettingsChanged();
              },
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: ed.surface,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: ed.hairline),
              ),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          'Notlar SAF Klasörü',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          settings.safFolderUri ?? 'Henüz klasör seçilmedi',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  OutlinedButton(
                    onPressed: _pickSafFolder,
                    child: const Text('Klasör Seç'),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 24),
            const SectionKicker(title: 'Yapay Zeka Tercihi'),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: settings.aiMode,
              isExpanded: true,
              decoration: InputDecoration(
                labelText: 'Varsayılan Sentezleme Yöntemi',
                filled: true,
                fillColor: ed.surface,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: ed.hairline),
                ),
              ),
              items: const <DropdownMenuItem<String>>[
                DropdownMenuItem<String>(
                  value: 'gemini_api',
                  child: Text('Ücretsiz Google AI Studio (Gemini API)'),
                ),
                DropdownMenuItem<String>(
                  value: 'notebooklm',
                  child: Text('Google NotebookLM (Resmi API + Web Workspace)'),
                ),
                DropdownMenuItem<String>(
                  value: 'student_pack',
                  child: Text('API Anahtarsız Web + Panoyu Yapıştır'),
                ),
                DropdownMenuItem<String>(
                  value: 'companion',
                  child: Text('Opsiyonel PC / Antigravity Companion'),
                ),
              ],
              onChanged: (String? mode) async {
                if (mode == null) return;
                await widget.store.updateSettings(
                  settings.copyWith(aiMode: mode),
                );
                widget.onSettingsChanged();
              },
            ),
            const SizedBox(height: 24),
            const SectionKicker(title: 'Güvenli Anahtar Kasası (Android Keystore)'),
            const SizedBox(height: 8),
            Text(
              'Anahtarlarınız yalnızca cihazınızın donanım destekli Android Keystore kasasında şifrelenerek saklanır.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('gemini-key-field'),
              controller: _geminiKeyCtrl,
              obscureText: _hideGemini,
              decoration: InputDecoration(
                labelText: 'Gemini API Anahtarı (AI Studio)',
                filled: true,
                fillColor: ed.surface,
                suffixIcon: IconButton(
                  onPressed: () {
                    setState(() {
                      _hideGemini = !_hideGemini;
                    });
                  },
                  icon: Icon(
                    _hideGemini ? Icons.visibility_outlined : Icons.visibility_off_outlined,
                    size: 18,
                  ),
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: ed.hairline),
                ),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _notebookTokenCtrl,
              obscureText: _hideToken,
              decoration: InputDecoration(
                labelText: 'NotebookLM OAuth2 Erişim Jetonu (İsteğe Bağlı)',
                filled: true,
                fillColor: ed.surface,
                suffixIcon: IconButton(
                  onPressed: () {
                    setState(() {
                      _hideToken = !_hideToken;
                    });
                  },
                  icon: Icon(
                    _hideToken ? Icons.visibility_outlined : Icons.visibility_off_outlined,
                    size: 18,
                  ),
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: ed.hairline),
                ),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _gcpProjectCtrl,
              decoration: InputDecoration(
                labelText: 'GCP Proje ID (x-goog-user-project, İsteğe Bağlı)',
                filled: true,
                fillColor: ed.surface,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: ed.hairline),
                ),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _driveTokenCtrl,
              obscureText: _hideDrive,
              decoration: InputDecoration(
                labelText: 'Google Drive OAuth2 Erişim Jetonu (GoodNotes Yedek)',
                filled: true,
                fillColor: ed.surface,
                suffixIcon: IconButton(
                  onPressed: () {
                    setState(() {
                      _hideDrive = !_hideDrive;
                    });
                  },
                  icon: Icon(
                    _hideDrive
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                    size: 18,
                  ),
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: ed.hairline),
                ),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('oauth-json-field'),
              controller: _oauthJsonCtrl,
              maxLines: 3,
              decoration: InputDecoration(
                labelText:
                    'Google OAuth Otomatik Yenileme JSON (ADC / Refresh JSON)',
                hintText:
                    '{"client_id": "...", "client_secret": "...", "refresh_token": "..."}',
                filled: true,
                fillColor: ed.surface,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: ed.hairline),
                ),
              ),
            ),
            const SizedBox(height: 6),
            Row(
              children: <Widget>[
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: _hasRefreshCredentials ? ed.greenMark : ed.inkMuted,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  _hasRefreshCredentials
                      ? 'Otomatik yenileme aktif'
                      : 'Henüz refresh JSON girilmedi',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: _hasRefreshCredentials
                            ? ed.greenMark
                            : ed.inkMuted,
                      ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _companionUrlCtrl,
              decoration: InputDecoration(
                labelText: 'Opsiyonel Masaüstü Companion URL (Örn: http://192.168.1.42:8765)',
                filled: true,
                fillColor: ed.surface,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: ed.hairline),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: <Widget>[
                FilledButton.icon(
                  key: const Key('save-vault-btn'),
                  onPressed: _saveSecretsAndCompanion,
                  icon: const Icon(Icons.lock_outline, size: 17),
                  label: const Text('Anahtarları Kasaya Kaydet'),
                ),
                if (widget.onOpenAutomations != null)
                  OutlinedButton.icon(
                    onPressed: widget.onOpenAutomations,
                    icon: const Icon(Icons.schedule_outlined, size: 17),
                    label: const Text('Not Otomasyonlarını Yönet'),
                  ),
              ],
            ),
            if (_statusMessage != null) ...<Widget>[
              const SizedBox(height: 12),
              Text(
                _statusMessage!,
                style: Theme.of(context)
                    .textTheme
                    .bodySmall
                    ?.copyWith(color: ed.greenMark),
              ),
            ],
            const SizedBox(height: 28),
            const SectionKicker(title: 'Yerel Depolama'),
            const SizedBox(height: 10),
            Text(
              'Kayıtlı veri: ${widget.store.notes.length} defter · '
              '${widget.store.bundles.length} özet · '
              '${widget.store.examResults.length} sınav sonucu',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: <Widget>[
                OutlinedButton(
                  onPressed: () async {
                    await widget.store.seedSampleData();
                    widget.onDataChanged();
                    if (mounted) {
                      setState(() {
                        _statusMessage = 'Örnek ders notu ve özet yüklendi.';
                      });
                    }
                  },
                  child: const Text('Örnek Ders Verisi Yükle'),
                ),
                OutlinedButton(
                  onPressed: _confirmClearAll,
                  child: Text(
                    'Tüm Yerel Verileri Temizle',
                    style: TextStyle(color: ed.redMark),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 36),
          ],
        ),
      ),
    );
  }
}
