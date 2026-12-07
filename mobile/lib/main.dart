// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'models/studysync_models.dart';
import 'screens/exam_studio_screen.dart';
import 'screens/home_dashboard_screen.dart';
import 'screens/lms_and_deadlines_screen.dart';
import 'screens/study_reader_screen.dart';
import 'services/offline_queue.dart';
import 'services/share_and_saf_bridge.dart';
import 'theme/app_theme.dart';

void main() {
  runApp(const StudySyncApp());
}

class StudySyncApp extends StatefulWidget {
  const StudySyncApp({
    super.key,
    this.initialBundle,
    this.initialAuthExpired = false,
  });

  final StudyBundle? initialBundle;
  final bool initialAuthExpired;

  @override
  State<StudySyncApp> createState() => _StudySyncAppState();
}

class _StudySyncAppState extends State<StudySyncApp> {
  int _currentTab = 0;
  late bool _authExpired;
  late StudyBundle _bundle;
  late OfflineSyncQueue _queue;
  late UniversityConfig _selectedUniversity;

  final List<UniversityConfig> _universities = const <UniversityConfig>[
    UniversityConfig(
      universityId: 'iku_cats',
      universityName: 'İstanbul Kültür Üniversitesi (CATS / Sakai)',
      adapter: 'sakai',
      baseUrl: 'https://cats.iku.edu.tr',
      endpoints: <String, String>{
        'announcements': '/direct/announcement/user.json',
        'login': '/portal/login',
      },
    ),
    UniversityConfig(
      universityId: 'iu_aksis',
      universityName: 'İstanbul Üniversitesi (AKSİS)',
      adapter: 'generic',
      baseUrl: 'https://aksis.istanbul.edu.tr',
      endpoints: <String, String>{'login': '/Account/LogOn'},
    ),
    UniversityConfig(
      universityId: 'itu_ninova',
      universityName: 'İstanbul Teknik Üniversitesi (Ninova)',
      adapter: 'generic',
      baseUrl: 'https://ninova.itu.edu.tr',
      endpoints: <String, String>{'login': '/Giris'},
    ),
    UniversityConfig(
      universityId: 'odtu_odtuclass',
      universityName: 'ODTÜ (ODTÜClass / Moodle)',
      adapter: 'moodle',
      baseUrl: 'https://odtuclass.metu.edu.tr',
      endpoints: <String, String>{'login': '/login/index.php'},
    ),
  ];

  final ShareAndSafBridge _bridge = ShareAndSafBridge();

  @override
  void initState() {
    super.initState();
    _authExpired = widget.initialAuthExpired;
    _selectedUniversity = _universities.first;
    _queue = OfflineSyncQueue();
    _bundle = widget.initialBundle ?? _defaultBundle();
    _checkIncomingShares();
  }

  Future<void> _checkIncomingShares() async {
    final shared = await _bridge.consumeSharedFiles();
    if (!mounted || shared.isEmpty) return;
    setState(() {
      for (final String path in shared) {
        _queue.enqueue(
          id: 'share-${path.hashCode}',
          filePath: path,
          courseName: _bundle.courseName,
        );
      }
    });
  }

  StudyBundle _defaultBundle() {
    return StudyBundle(
      courseName: 'Diferansiyel Denklemler',
      generatedAt: DateTime.utc(2026, 12, 7, 17, 30),
      diffSavingsPercent: 80.0,
      feynmanSummary: const <String>[
        '1. mertebe lineer denklemler integral çarpanı ile tam diferansiyele dönüşür.',
        'Homojen çözüm genel yapıyı, özel çözüm ise sağ taraf zorlamasını taşır.',
        'Önceki dersteki ayrılabilir denklemler bu yöntemin özel bir halidir.',
      ],
      boardErrorFlags: const <BoardErrorFlag>[
        BoardErrorFlag(
          pageIndex: 4,
          studentWrote: 'exp(-integral P(x)dx)',
          likelyIntended: 'exp(+integral P(x)dx)',
          explanation: 'Standart formda +P(x)y için integral çarpanı pozitif üsteldir.',
        ),
      ],
      socraticHomeworks: const <SocraticHomework>[
        SocraticHomework(
          sourcePage: 4,
          problemSummary: "y' + 2y = e^x genel çözümünü bulunuz.",
          hint1Method: 'İntegral çarpanı yöntemini kullanın: mu(x) = exp(integral P(x)dx).',
          hint2FirstStep: 'P(x) = 2 olduğundan mu(x) = e^(2x) ile tüm denklemi çarpın.',
          fullSolutionLatex: r'y(x) = \frac{1}{3}e^x + Ce^{-2x}',
          verification: VerificationResult(
            expression: 'diff(exp(x)/3, x) + 2*(exp(x)/3)',
            expected: 'exp(x)',
            verified: true,
            method: 'sympy',
            detail: 'SymPy sembolik doğrulama başarılı.',
          ),
        ),
      ],
      confusedExplanations: const <String>[
        'İntegral çarpanı sabit C eklenmeden alınır çünkü sabit her iki taraftan sadeleşir.',
      ],
      activeRecallCards: const <ActiveRecallCard>[
        ActiveRecallCard(
          front: "y' + P(x)y = Q(x) için integral çarpanı nedir?",
          back: 'mu(x) = exp(integral P(x) dx)',
          tags: <String>['dif-denklem'],
          examTrapWarning: 'Denklem standart formda (y katsayısı 1) olmalıdır!',
        ),
      ],
      deadlines: <LmsDeadline>[
        LmsDeadline(
          title: 'Ödev 3 Teslimi',
          course: 'MAT201',
          dueAt: DateTime.now().toUtc().add(const Duration(days: 4)),
          kind: 'homework',
        ),
      ],
    );
  }

  Future<void> _renewLmsSession() async {
    await _bridge.openLmsLoginWebView(
      loginUrl: _selectedUniversity.loginUrl,
      baseUrl: _selectedUniversity.baseUrl,
    );
    if (!mounted) return;
    setState(() {
      _authExpired = false;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('${_selectedUniversity.universityName} oturumu yenilendi.'),
      ),
    );
  }

  void _showStatusSnack(String text) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    final screens = <Widget>[
      HomeDashboardScreen(
        bundle: _bundle,
        queueItems: _queue.items,
        lmsAuthExpired: _authExpired,
        expiredUniversityName: _selectedUniversity.universityName,
        onRenewLmsSession: _renewLmsSession,
        onOpenStudentPack: () => _showStatusSnack(
          'Ücretsiz Öğrenci Gemini Pro paketi dışa aktarıldı.',
        ),
        onPushNotebookLm: () => _showStatusSnack(
          'Resmi Gemini Notebook API kuyruğuna eklendi.',
        ),
        onPickSafFolder: () async {
          final uri = await _bridge.pickSafDirectory();
          if (mounted) {
            _showStatusSnack(
              uri == null ? 'Klasör seçilmedi.' : 'İzlenen SAF klasörü: $uri',
            );
          }
        },
      ),
      StudyReaderScreen(bundle: _bundle),
      LmsAndDeadlinesScreen(
        universities: _universities,
        selectedUniversity: _selectedUniversity,
        announcements: <LmsAnnouncement>[
          LmsAnnouncement(
            announcementId: 'ann-1',
            title: 'Hafta 10 Slaytları Yüklendi',
            body: 'Laplace dönüşümü slaytları CATS üzerinden paylaşıldı.',
            course: _bundle.courseName,
            publishedAt: DateTime.now().toUtc(),
          ),
        ],
        deadlines: _bundle.deadlines,
        onSelectUniversity: (UniversityConfig u) {
          setState(() {
            _selectedUniversity = u;
          });
        },
        onOpenWebViewLogin: _renewLmsSession,
      ),
      ExamStudioScreen(
        courseName: _bundle.courseName,
        questions: const <MockExamQuestion>[
          MockExamQuestion(
            questionId: 'q1',
            topic: 'İntegral Çarpanı',
            sourceTag: 'confused_red',
            points: 50,
            prompt: "y' + 2y = 0 denkleminin genel çözümündeki üslü terim nedir?",
            expectedAnswer: 'e^(-2x)',
          ),
          MockExamQuestion(
            questionId: 'q2',
            topic: 'Standart Form Tuzağı',
            sourceTag: 'exam_yellow',
            points: 50,
            prompt: "xy' + y = x denklemini standart forma getirmek için neye böleriz?",
            expectedAnswer: 'x',
          ),
        ],
        podcastPreviewScript:
            'Merhaba! Bugünkü Diferansiyel Denklemler dersinde integral çarpanı ile 1. mertebe lineer denklemleri çözdük...',
      ),
    ];

    return MaterialApp(
      title: 'StudySync',
      theme: StudySyncTheme.light(),
      darkTheme: StudySyncTheme.dark(),
      home: Scaffold(
        appBar: AppBar(
          title: const Text('StudySync'),
          actions: <Widget>[
            IconButton(
              tooltip: 'Kuyruğa Örnek Not Ekle',
              onPressed: () {
                setState(() {
                  _queue.enqueue(
                    id: 'note-${_queue.items.length + 1}',
                    filePath: '/storage/notes/ders.nsa',
                    courseName: _bundle.courseName,
                  );
                });
              },
              icon: const Icon(Icons.note_add_outlined),
            ),
          ],
        ),
        body: screens[_currentTab],
        bottomNavigationBar: NavigationBar(
          selectedIndex: _currentTab,
          onDestinationSelected: (int index) {
            setState(() {
              _currentTab = index;
            });
          },
          destinations: const <NavigationDestination>[
            NavigationDestination(
              icon: Icon(Icons.dashboard_outlined),
              label: 'Ana Sayfa',
            ),
            NavigationDestination(
              icon: Icon(Icons.menu_book_outlined),
              label: 'Çalışma Paketi',
            ),
            NavigationDestination(
              icon: Icon(Icons.school_outlined),
              label: 'LMS & Takvim',
            ),
            NavigationDestination(
              icon: Icon(Icons.quiz_outlined),
              label: 'Sınav Stüdyosu',
            ),
          ],
        ),
      ),
    );
  }
}
