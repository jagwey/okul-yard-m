// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studysync_mobile/main.dart';
import 'package:studysync_mobile/models/studysync_models.dart';
import 'package:studysync_mobile/services/local_tts_service.dart';
import 'package:studysync_mobile/services/local_workspace_store.dart';
import 'package:studysync_mobile/services/secure_vault.dart';
import 'package:studysync_mobile/services/share_and_saf_bridge.dart';

class _NoopShareBridge extends ShareAndSafBridge {
  @override
  Future<List<String>> consumeSharedFiles() async => const <String>[];

  @override
  Future<String?> pickNoteFile() async => null;

  @override
  Future<String?> pickSafDirectory() async => null;

  @override
  Future<List<String>> scanSafDirectory(
    String treeUri, {
    String? keyword,
  }) async =>
      const <String>[];

  @override
  Future<List<SafScannedFile>> scanSafDirectoryEntries(
    String treeUri, {
    String? keyword,
  }) async =>
      const <SafScannedFile>[];

  @override
  Future<String?> saveTempFile(String filename, String bytesBase64) async =>
      null;

  @override
  Future<ParsedNotebook?> parseNoteFile(
    String filePath, {
    String? overrideTitle,
    String? stableKey,
  }) async =>
      null;

  @override
  Future<void> syncNativeAutomations(List<NoteAutomationRule> rules) async {}

  @override
  Future<bool> requestNotificationPermission() async => true;

  @override
  Future<bool> canScheduleExactAlarms() async => true;

  @override
  Future<void> openExactAlarmSettings() async {}

  @override
  void setOnWorkspaceUpdatedFromBackground(VoidCallback? listener) {}

  @override
  Future<void> shareText(String text, {String subject = 'StudySync'}) async {}

  @override
  Future<String> openLmsLoginWebView({
    required String loginUrl,
    required String baseUrl,
  }) async =>
      '';

  @override
  Future<String> openWebWorkspace({
    required String url,
    String title = 'Gemini / NotebookLM',
  }) async =>
      '';

  @override
  Future<String> getCookiesForUrl(String url) async => '';
}

class _NoopTtsService extends LocalTtsService {
  @override
  Future<void> speak(String text) async {}

  @override
  Future<void> stop() async {}
}

StudyBundle _sampleBundle() {
  return StudyBundle(
    id: 'bundle-mat201',
    courseName: 'Diferansiyel Denklemler',
    provider: 'gemini_api',
    generatedAt: DateTime.utc(2026, 12, 7),
    feynmanSummary: const <String>[
      'İntegral çarpanı ile doğrusal denklem tam türeve dönüşür.',
    ],
    socraticHomeworks: const <SocraticHomework>[
      SocraticHomework(
        sourcePage: 2,
        problemSummary: "y' + 2y = e^x çözünüz",
        hint1Method: 'İntegral çarpanı kullan',
        hint2FirstStep: 'mu(x) = e^(2x) çarpımı',
        fullSolutionLatex: r'y(x) = \frac{1}{3}e^x + Ce^{-2x}',
      ),
    ],
    activeRecallCards: const <ActiveRecallCard>[
      ActiveRecallCard(
        front: 'mu(x) formülü nedir?',
        back: 'exp(integral P(x)dx)',
      ),
      ActiveRecallCard(
        front: 'Homojen çözüm nedir?',
        back: 'Sağ taraf sıfırken bulunan genel çözümdür.',
      ),
    ],
  );
}

void main() {
  testWidgets(
      'Tablet split-view layout renders NavigationRail, Socratic hints, and persistent flashcard mastery',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final storage = InMemoryLocalStorage();
    final vault = InMemorySecureVault();

    await tester.pumpWidget(
      StudySyncApp(
        storageBackend: storage,
        secureVault: vault,
        bridge: _NoopShareBridge(),
        ttsService: _NoopTtsService(),
        initialBundle: _sampleBundle(),
        initialTab: 1,
        showOnboardingIfNeeded: false,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(NavigationRail), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
    expect(find.text('Diferansiyel Denklemler'), findsWidgets);

    await tester.ensureVisible(find.byKey(const Key('hw-0-hint1')));
    await tester.tap(find.byKey(const Key('hw-0-hint1')));
    await tester.pumpAndSettle();
    expect(find.text('İntegral çarpanı kullan'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('flashcard-0')));
    await tester.tap(find.byKey(const Key('flashcard-0')));
    await tester.pumpAndSettle();
    expect(find.text('CEVAP'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('flashcard-known-btn')));
    await tester.tap(find.byKey(const Key('flashcard-known-btn')));
    await tester.pumpAndSettle();
    expect(find.text('1 / 2 öğrenildi'), findsOneWidget);

    final verifyStore = LocalWorkspaceStore(backend: storage);
    await verifyStore.load();
    expect(
      verifyStore.getFlashcardMastery('bundle-mat201_card_0'),
      FlashcardMastery.known,
    );
  });

  testWidgets('Paste-and-ingest modal parses JSON and saves new StudyBundle',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final storage = InMemoryLocalStorage();
    await tester.pumpWidget(
      StudySyncApp(
        storageBackend: storage,
        secureVault: InMemorySecureVault(),
        bridge: _NoopShareBridge(),
        ttsService: _NoopTtsService(),
        showOnboardingIfNeeded: false,
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Yanıt Yapıştır').first);
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const Key('paste-json-field')),
      '{"course_name":"Veri Yapıları","feynman_summary":["B-Ağaçları dengelidir."]}',
    );
    await tester.tap(find.byKey(const Key('ingest-save-btn')));
    await tester.pumpAndSettle();

    expect(find.text('Veri Yapıları'), findsWidgets);
    expect(find.text('B-Ağaçları dengelidir.'), findsOneWidget);
  });

  testWidgets(
      'Phone 412x915 shows NavigationBar, LMS expired recovery, and Exam Studio without overflow',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      StudySyncApp(
        storageBackend: InMemoryLocalStorage(),
        secureVault: InMemorySecureVault(),
        bridge: _NoopShareBridge(),
        ttsService: _NoopTtsService(),
        initialBundle: _sampleBundle(),
        initialTab: 2,
        initialAuthExpired: true,
        showOnboardingIfNeeded: false,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.byType(NavigationRail), findsNothing);
    expect(find.byKey(const Key('renew-lms-btn')), findsOneWidget);

    await tester.tap(find.text('Sınav Stüdyosu'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('grade-exam-btn')), findsOneWidget);
  });

  testWidgets('Settings screen saves Gemini key into injected SecureVault',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final vault = InMemorySecureVault();
    await tester.pumpWidget(
      StudySyncApp(
        storageBackend: InMemoryLocalStorage(),
        secureVault: vault,
        bridge: _NoopShareBridge(),
        ttsService: _NoopTtsService(),
        initialTab: 3,
        showOnboardingIfNeeded: false,
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const Key('gemini-key-field')),
      'AIzaSyMockTabletKey',
    );
    await tester.scrollUntilVisible(
      find.byKey(const Key('save-vault-btn')),
      200,
      scrollable: find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.tap(find.byKey(const Key('save-vault-btn')));
    await tester.pumpAndSettle();

    expect(await vault.getSecret('gemini_api_key'), 'AIzaSyMockTabletKey');
  });

  testWidgets('Automations modal parses Turkish Soyut rule and persists it',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final storage = InMemoryLocalStorage();
    await tester.pumpWidget(
      StudySyncApp(
        storageBackend: storage,
        secureVault: InMemorySecureVault(),
        bridge: _NoopShareBridge(),
        ttsService: _NoopTtsService(),
        showOnboardingIfNeeded: false,
        enableForegroundScheduler: false,
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('open-automations-btn')));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const Key('automation-command-field')),
      "Her gün 21:00'de Goodnotes'tan Soyut notlarını al",
    );
    await tester.tap(find.byKey(const Key('automation-command-add-btn')));
    await tester.pumpAndSettle();

    expect(find.text('Soyut Notları'), findsOneWidget);
    expect(find.textContaining('Her gün 21:00'), findsWidgets);

    final verifyStore = LocalWorkspaceStore(backend: storage);
    await verifyStore.load();
    expect(verifyStore.automations.length, 1);
    expect(verifyStore.automations.first.keywordFilter, 'Soyut');
  });
}
