import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'models/studysync_models.dart';
import 'screens/automations_sheet.dart';
import 'screens/lms_and_deadlines_screen.dart';
import 'screens/notes_workspace_screen.dart';
import 'screens/onboarding_dialog.dart';
import 'screens/paste_and_ingest_sheet.dart';
import 'screens/settings_screen.dart';
import 'screens/study_reader_screen.dart';
import 'services/direct_gemini_client.dart';
import 'services/direct_notebooklm_client.dart';
import 'services/google_oauth_token_manager.dart';
import 'services/local_tts_service.dart';
import 'services/local_workspace_store.dart';
import 'services/note_automation_service.dart';
import 'services/on_device_lms_fetcher.dart';
import 'services/secure_vault.dart';
import 'services/share_and_saf_bridge.dart';
import 'theme/app_theme.dart';

void main() {
  runApp(const StudySyncApp());
}

class StudySyncApp extends StatefulWidget {
  const StudySyncApp({
    super.key,
    this.storageBackend,
    this.secureVault,
    this.httpExecutor,
    this.bridge,
    this.ttsService,
    this.initialBundle,
    this.initialNote,
    this.initialAuthExpired = false,
    this.initialTab = 0,
    this.showOnboardingIfNeeded = true,
    this.enableForegroundScheduler = true,
  });

  final LocalStorageBackend? storageBackend;
  final SecureVault? secureVault;
  final HttpExecutor? httpExecutor;
  final ShareAndSafBridge? bridge;
  final LocalTtsService? ttsService;
  final StudyBundle? initialBundle;
  final ParsedNotebook? initialNote;
  final bool initialAuthExpired;
  final int initialTab;
  final bool showOnboardingIfNeeded;
  final bool enableForegroundScheduler;

  @override
  State<StudySyncApp> createState() => _StudySyncAppState();
}

class _StudySyncAppState extends State<StudySyncApp>
    with WidgetsBindingObserver {
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();
  late final LocalWorkspaceStore _store;
  late final SecureVault _vault;
  late final ShareAndSafBridge _bridge;
  late final LocalTtsService _ttsService;
  late final DirectGeminiClient _geminiClient;
  late final DirectNotebookLmClient _notebookLmClient;
  late final DirectGoogleDriveClient _driveClient;
  late final GoogleOAuthTokenManager _oauthManager;
  late final NoteAutomationRunner _automationRunner;
  late final OnDeviceLmsFetcher _lmsFetcher;

  Timer? _schedulerTimer;
  final Set<String> _executedMinuteKeys = <String>{};

  int _currentTab = 0;
  String? _activeNoteId;
  String? _activeBundleId;
  String? _activeExamBundleId;
  bool _initialized = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _currentTab = widget.initialTab;
    _store = LocalWorkspaceStore(backend: widget.storageBackend);
    _vault = widget.secureVault ?? MethodChannelSecureVault();
    _bridge = widget.bridge ?? ShareAndSafBridge();
    _ttsService = widget.ttsService ?? LocalTtsService();
    _geminiClient = DirectGeminiClient(executor: widget.httpExecutor);
    _notebookLmClient = DirectNotebookLmClient(executor: widget.httpExecutor);
    _driveClient = DirectGoogleDriveClient(executor: widget.httpExecutor);
    _oauthManager = GoogleOAuthTokenManager(
      vault: _vault,
      executor: widget.httpExecutor,
    );
    _automationRunner = NoteAutomationRunner(
      store: _store,
      bridge: _bridge,
      vault: _vault,
      geminiClient: _geminiClient,
      notebookLmClient: _notebookLmClient,
      driveClient: _driveClient,
      oauthManager: _oauthManager,
    );
    _lmsFetcher = OnDeviceLmsFetcher(executor: widget.httpExecutor);
    _bridge.setOnWorkspaceUpdatedFromBackground(
      () => unawaited(_reloadFromDiskAndShared()),
    );
    unawaited(_bootstrap());
  }

  @override
  void dispose() {
    _bridge.setOnWorkspaceUpdatedFromBackground(null);
    WidgetsBinding.instance.removeObserver(this);
    _schedulerTimer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_reloadFromDiskAndShared());
    }
  }

  Future<void> _reloadFromDiskAndShared() async {
    await _store.load();
    final sharedPaths = await _bridge.consumeSharedFiles();
    for (final String path in sharedPaths) {
      final parsed = await _bridge.parseNoteFile(path);
      if (parsed != null) {
        final rec = await _store.upsertNote(parsed);
        _activeNoteId = rec.notebook.notebookId;
        _currentTab = 0;
      }
    }
    if (!mounted) return;
    setState(() {});
  }

  Future<void> _bootstrap() async {
    await _store.load();

    if (widget.initialNote != null) {
      await _store.upsertNote(widget.initialNote!);
      _activeNoteId = widget.initialNote!.notebookId;
    }
    if (widget.initialBundle != null) {
      final saved = await _store.saveBundle(widget.initialBundle!);
      _activeBundleId = saved.effectiveId;
      _activeExamBundleId = saved.effectiveId;
    }

    final sharedPaths = await _bridge.consumeSharedFiles();
    for (final String path in sharedPaths) {
      final parsed = await _bridge.parseNoteFile(path);
      if (parsed != null) {
        final rec = await _store.upsertNote(parsed);
        _activeNoteId = rec.notebook.notebookId;
        _currentTab = 0;
      }
    }

    await _bridge.syncNativeAutomations(_store.automations);
    if (widget.enableForegroundScheduler) {
      _schedulerTimer?.cancel();
      _schedulerTimer = Timer.periodic(
        const Duration(minutes: 1),
        (_) => unawaited(_tickAutomations()),
      );
    }

    if (!mounted) return;
    setState(() {
      _initialized = true;
    });

    if (widget.showOnboardingIfNeeded &&
        !_store.settings.onboardingCompleted &&
        widget.initialBundle == null &&
        widget.initialNote == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final dialogContext = _navigatorKey.currentContext;
        if (dialogContext == null || !dialogContext.mounted) return;
        unawaited(
          OnboardingDialog.showIfNeeded(
            dialogContext,
            store: _store,
            onCompleted: () {
              if (mounted) setState(() {});
            },
          ),
        );
      });
    }
  }

  Future<void> _tickAutomations() async {
    final now = DateTime.now();
    for (final NoteAutomationRule rule in _store.automations) {
      if (!rule.enabled) continue;
      if (!rule.weekdays.contains(now.weekday)) continue;
      if (rule.hour != now.hour || rule.minute != now.minute) continue;
      final runKey =
          '${rule.id}_${now.year}-${now.month}-${now.day}_${now.hour}:${now.minute}';
      if (_executedMinuteKeys.contains(runKey)) continue;
      _executedMinuteKeys.add(runKey);
      final res = await _automationRunner.runRule(rule, isScheduled: true);
      if (!mounted) return;
      if (res.lastImportedNoteId != null) {
        _activeNoteId = res.lastImportedNoteId;
      }
      if (res.lastBundle != null) {
        _activeBundleId = res.lastBundle!.effectiveId;
        _activeExamBundleId = res.lastBundle!.effectiveId;
      }
      setState(() {});
    }
  }

  ThemeMode get _themeMode {
    switch (_store.settings.themePreference) {
      case 'dark':
        return ThemeMode.dark;
      case 'system':
        return ThemeMode.system;
      default:
        return ThemeMode.light;
    }
  }

  Future<void> _openPasteSheet({
    ParsedNotebook? notebook,
    String? initialText,
  }) async {
    final dialogContext = _navigatorKey.currentContext;
    if (dialogContext == null || !dialogContext.mounted) return;
    await PasteAndIngestSheet.show(
      dialogContext,
      store: _store,
      notebook: notebook,
      initialText: initialText,
      onSaved: (StudyBundle saved) {
        if (!mounted) return;
        setState(() {
          _activeBundleId = saved.effectiveId;
          _activeExamBundleId = saved.effectiveId;
          _currentTab = 1;
        });
      },
    );
  }

  Future<void> _openAutomationsSheet() async {
    final dialogContext = _navigatorKey.currentContext;
    if (dialogContext == null || !dialogContext.mounted) return;
    await AutomationsSheet.show(
      dialogContext,
      store: _store,
      bridge: _bridge,
      runner: _automationRunner,
      onWorkspaceUpdated: (AutomationRunResult? res) {
        if (!mounted) return;
        setState(() {
          if (res?.lastImportedNoteId != null) {
            _activeNoteId = res!.lastImportedNoteId;
          }
          final lastBundle = res?.lastBundle;
          if (lastBundle != null) {
            _activeBundleId = lastBundle.effectiveId;
            _activeExamBundleId = lastBundle.effectiveId;
          }
        });
      },
    );
  }

  void _refreshState() {
    if (!mounted) return;
    setState(() {});
  }

  Widget _buildBody() {
    if (!_initialized) {
      return const Center(
        child: Text('Çalışma alanı yükleniyor...'),
      );
    }

    switch (_currentTab) {
      case 0:
        return NotesWorkspaceScreen(
          store: _store,
          bridge: _bridge,
          vault: _vault,
          geminiClient: _geminiClient,
          notebookLmClient: _notebookLmClient,
          oauthManager: _oauthManager,
          initialSelectedNoteId: _activeNoteId,
          onBundleReady: (StudyBundle saved) {
            if (!mounted) return;
            setState(() {
              _activeBundleId = saved.effectiveId;
              _activeExamBundleId = saved.effectiveId;
              _currentTab = 1;
            });
          },
          onStoreChanged: _refreshState,
          onOpenPasteSheet: _openPasteSheet,
          onOpenAutomations: () => unawaited(_openAutomationsSheet()),
          onOpenSettings: () {
            setState(() {
              _currentTab = 3;
            });
          },
        );
      case 1:
        return StudyReaderScreen(
          store: _store,
          ttsService: _ttsService,
          bridge: _bridge,
          initialBundleId: _activeBundleId,
          onOpenPasteSheet: _openPasteSheet,
          onStoreChanged: _refreshState,
          onOpenExamForBundle: (StudyBundle bundle) {
            setState(() {
              _activeExamBundleId = bundle.effectiveId;
              _currentTab = 2;
            });
          },
        );
      case 2:
        return LmsAndDeadlinesScreen(
          store: _store,
          fetcher: _lmsFetcher,
          vault: _vault,
          bridge: _bridge,
          onStoreChanged: _refreshState,
          initialAuthExpired: widget.initialAuthExpired,
          initialBundleId: _activeExamBundleId,
        );
      default:
        return SettingsScreen(
          store: _store,
          vault: _vault,
          bridge: _bridge,
          oauthManager: _oauthManager,
          onSettingsChanged: _refreshState,
          onDataChanged: _refreshState,
          onOpenAutomations: () => unawaited(_openAutomationsSheet()),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: _navigatorKey,
      title: 'StudySync',
      debugShowCheckedModeBanner: false,
      theme: StudySyncTheme.light(),
      darkTheme: StudySyncTheme.dark(),
      themeMode: _themeMode,
      home: Builder(
        builder: (BuildContext innerContext) {
          final ed = StudySyncTheme.colorsOf(innerContext);
          return LayoutBuilder(
            builder: (BuildContext context, BoxConstraints constraints) {
              final isTablet = constraints.maxWidth >= 760;
              return Scaffold(
                appBar: AppBar(
                  title: const Text('StudySync'),
                  bottom: PreferredSize(
                    preferredSize: const Size.fromHeight(1),
                    child: Divider(color: ed.hairline, height: 1),
                  ),
                  actions: <Widget>[
                    TextButton.icon(
                      onPressed: () => _openPasteSheet(),
                      icon: const Icon(Icons.content_paste_outlined, size: 17),
                      label: const Text('Yanıt Yapıştır'),
                    ),
                    const SizedBox(width: 8),
                  ],
                ),
                body: SafeArea(
                  child: isTablet
                      ? Row(
                          children: <Widget>[
                            NavigationRail(
                              backgroundColor: ed.sidebar,
                              selectedIndex: _currentTab,
                              labelType: NavigationRailLabelType.all,
                              indicatorColor:
                                  ed.accent.withValues(alpha: 0.14),
                              selectedIconTheme:
                                  IconThemeData(color: ed.accent),
                              selectedLabelTextStyle: TextStyle(
                                color: ed.accent,
                                fontWeight: FontWeight.w600,
                                fontSize: 12,
                              ),
                              unselectedLabelTextStyle: TextStyle(
                                color: ed.inkMuted,
                                fontSize: 12,
                              ),
                              onDestinationSelected: (int idx) {
                                setState(() {
                                  _currentTab = idx;
                                });
                              },
                              destinations: const <NavigationRailDestination>[
                                NavigationRailDestination(
                                  icon: Icon(Icons.menu_book_outlined),
                                  selectedIcon: Icon(Icons.menu_book),
                                  label: Text('Notlar'),
                                ),
                                NavigationRailDestination(
                                  icon: Icon(Icons.article_outlined),
                                  selectedIcon: Icon(Icons.article),
                                  label: Text('Özetler'),
                                ),
                                NavigationRailDestination(
                                  icon: Icon(Icons.school_outlined),
                                  selectedIcon: Icon(Icons.school),
                                  label: Text('LMS & Sınav'),
                                ),
                                NavigationRailDestination(
                                  icon: Icon(Icons.tune_outlined),
                                  selectedIcon: Icon(Icons.tune),
                                  label: Text('Ayarlar'),
                                ),
                              ],
                            ),
                            VerticalDivider(
                              width: 1,
                              thickness: 1,
                              color: ed.hairline,
                            ),
                            Expanded(child: _buildBody()),
                          ],
                        )
                      : _buildBody(),
                ),
                bottomNavigationBar: isTablet
                    ? null
                    : NavigationBar(
                        backgroundColor: ed.sidebar,
                        selectedIndex: _currentTab,
                        onDestinationSelected: (int idx) {
                          setState(() {
                            _currentTab = idx;
                          });
                        },
                        destinations: const <NavigationDestination>[
                          NavigationDestination(
                            icon: Icon(Icons.menu_book_outlined),
                            selectedIcon: Icon(Icons.menu_book),
                            label: 'Notlar',
                          ),
                          NavigationDestination(
                            icon: Icon(Icons.article_outlined),
                            selectedIcon: Icon(Icons.article),
                            label: 'Özetler',
                          ),
                          NavigationDestination(
                            icon: Icon(Icons.school_outlined),
                            selectedIcon: Icon(Icons.school),
                            label: 'LMS & Sınav',
                          ),
                          NavigationDestination(
                            icon: Icon(Icons.tune_outlined),
                            selectedIcon: Icon(Icons.tune),
                            label: 'Ayarlar',
                          ),
                        ],
                      ),
              );
            },
          );
        },
      ),
    );
  }
}
