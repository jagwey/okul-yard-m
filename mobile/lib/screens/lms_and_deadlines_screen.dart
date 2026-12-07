// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../models/studysync_models.dart';
import '../services/local_math_verifier.dart';
import '../services/local_workspace_store.dart';
import '../services/on_device_lms_fetcher.dart';
import '../services/secure_vault.dart';
import '../services/share_and_saf_bridge.dart';
import '../theme/app_theme.dart';
import '../widgets/editorial_components.dart';

const List<UniversityConfig> kTurkishUniversities = <UniversityConfig>[
  UniversityConfig(
    universityId: 'iku_cats',
    universityName: 'İstanbul Kültür Üniversitesi (CATS / Sakai)',
    adapter: 'sakai',
    baseUrl: 'https://cats.iku.edu.tr',
    endpoints: <String, String>{
      'sites': '/direct/site.json',
      'announcements': '/direct/announcement/user.json',
      'login': '/portal/login',
    },
  ),
  UniversityConfig(
    universityId: 'iu_aksis',
    universityName: 'İstanbul Üniversitesi (AKSİS / Portal)',
    adapter: 'generic',
    baseUrl: 'https://aksis.istanbul.edu.tr',
    endpoints: <String, String>{
      'announcements': '/announcements',
      'login': '/Account/LogOn',
    },
  ),
  UniversityConfig(
    universityId: 'itu_ninova',
    universityName: 'İstanbul Teknik Üniversitesi (İTÜ Ninova)',
    adapter: 'generic',
    baseUrl: 'https://ninova.itu.edu.tr',
    endpoints: <String, String>{
      'announcements': '/Siniflarim',
      'login': '/Giris',
    },
  ),
  UniversityConfig(
    universityId: 'odtu_odtuclass',
    universityName: 'Orta Doğu Teknik Üniversitesi (ODTÜClass / Moodle)',
    adapter: 'moodle',
    baseUrl: 'https://odtuclass.metu.edu.tr',
    endpoints: <String, String>{
      'rest': '/webservice/rest/server.php',
      'login': '/login/index.php',
    },
  ),
  UniversityConfig(
    universityId: 'boun_moodle',
    universityName: 'Boğaziçi Üniversitesi (BOUN Moodle)',
    adapter: 'moodle',
    baseUrl: 'https://moodle.boun.edu.tr',
    endpoints: <String, String>{
      'rest': '/webservice/rest/server.php',
      'login': '/login/index.php',
    },
  ),
  UniversityConfig(
    universityId: 'yildiz_online',
    universityName: 'Yıldız Teknik Üniversitesi (YTÜ Online / Moodle)',
    adapter: 'moodle',
    baseUrl: 'https://online.yildiz.edu.tr',
    endpoints: <String, String>{
      'rest': '/webservice/rest/server.php',
      'login': '/login/index.php',
    },
  ),
  UniversityConfig(
    universityId: 'moodle_template',
    universityName: 'Genel Moodle Şablonu (Diğer Üniversiteler)',
    adapter: 'moodle',
    baseUrl: 'https://lms.example.edu.tr',
    endpoints: <String, String>{
      'rest': '/webservice/rest/server.php',
      'login': '/login/index.php',
    },
  ),
];

UniversityConfig findUniversityById(String id) {
  return kTurkishUniversities.firstWhere(
    (UniversityConfig u) => u.universityId == id,
    orElse: () => kTurkishUniversities.first,
  );
}

class LmsAndDeadlinesScreen extends StatefulWidget {
  const LmsAndDeadlinesScreen({
    super.key,
    required this.store,
    required this.fetcher,
    required this.vault,
    required this.bridge,
    required this.onStoreChanged,
    this.initialAuthExpired = false,
    this.initialBundleId,
  });

  final LocalWorkspaceStore store;
  final OnDeviceLmsFetcher fetcher;
  final SecureVault vault;
  final ShareAndSafBridge bridge;
  final VoidCallback onStoreChanged;
  final bool initialAuthExpired;
  final String? initialBundleId;

  @override
  State<LmsAndDeadlinesScreen> createState() => _LmsAndDeadlinesScreenState();
}

class _LmsAndDeadlinesScreenState extends State<LmsAndDeadlinesScreen> {
  int _mobileSubTab = 0; // 0: LMS & Takvim, 1: Sınav Stüdyosu
  late bool _sessionExpired;
  bool _busy = false;
  String? _statusMessage;
  bool _statusIsError = false;

  String? _selectedExamBundleId;
  final Map<String, TextEditingController> _answerCtrls =
      <String, TextEditingController>{};
  Map<String, _QuestionGrade> _grades = <String, _QuestionGrade>{};

  @override
  void initState() {
    super.initState();
    _sessionExpired = widget.initialAuthExpired;
    _selectedExamBundleId = widget.initialBundleId ??
        (widget.store.bundles.isNotEmpty
            ? widget.store.bundles.first.effectiveId
            : null);
  }

  @override
  void didUpdateWidget(covariant LmsAndDeadlinesScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialBundleId != null &&
        widget.initialBundleId != oldWidget.initialBundleId) {
      _selectedExamBundleId = widget.initialBundleId;
      _mobileSubTab = 1;
      _grades = <String, _QuestionGrade>{};
    } else if (_selectedExamBundleId == null &&
        widget.store.bundles.isNotEmpty) {
      _selectedExamBundleId = widget.store.bundles.first.effectiveId;
    }
  }

  @override
  void dispose() {
    for (final TextEditingController ctrl in _answerCtrls.values) {
      ctrl.dispose();
    }
    super.dispose();
  }

  UniversityConfig get _currentUniversity =>
      findUniversityById(widget.store.settings.universityId);

  Future<void> _openLoginWebView() async {
    final cfg = _currentUniversity;
    setState(() {
      _busy = true;
      _statusMessage = null;
    });
    try {
      final cookie = await widget.bridge.openLmsLoginWebView(
        loginUrl: cfg.loginUrl,
        baseUrl: cfg.baseUrl,
      );
      if (cookie.trim().isNotEmpty) {
        await widget.vault.putSecret(
          'lms_cookies_${cfg.universityId}',
          cookie.trim(),
        );
        if (mounted) {
          setState(() {
            _sessionExpired = false;
            _statusIsError = false;
            _statusMessage =
                '${cfg.universityName} çerezleri güncellendi. Duyurular yenileniyor.';
          });
        }
        await _refreshLms();
      } else if (mounted) {
        setState(() {
          _sessionExpired = false;
          _statusIsError = false;
          _statusMessage = 'Giriş penceresi kapatıldı.';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _statusIsError = true;
          _statusMessage = 'WebView oturumu açılamadı: $e';
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
        });
      }
    }
  }

  Future<void> _refreshLms() async {
    final cfg = _currentUniversity;
    setState(() {
      _busy = true;
      _statusMessage = null;
      _statusIsError = false;
    });
    try {
      var cookies =
          await widget.vault.getSecret('lms_cookies_${cfg.universityId}') ??
              '';
      if (cookies.trim().isEmpty) {
        cookies = await widget.bridge.getCookiesForUrl(cfg.baseUrl);
      }
      final snap = await widget.fetcher.fetchRecent(
        config: cfg,
        cookieHeader: cookies,
      );
      await widget.store.saveLmsSnapshot(snap.announcements, snap.deadlines);
      widget.onStoreChanged();
      if (mounted) {
        setState(() {
          _sessionExpired = false;
          _statusIsError = false;
          _statusMessage =
              '${snap.announcements.length} duyuru ve ${snap.deadlines.length} teslim güncellendi.';
        });
      }
    } on LmsSessionExpiredException catch (e) {
      if (mounted) {
        setState(() {
          _sessionExpired = true;
          _statusIsError = true;
          _statusMessage = e.message;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _statusIsError = true;
          _statusMessage = 'LMS yenileme hatası: $e';
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
        });
      }
    }
  }

  StudyBundle? _resolveExamBundle() {
    if (widget.store.bundles.isEmpty) return null;
    if (_selectedExamBundleId != null) {
      for (final StudyBundle b in widget.store.bundles) {
        if (b.effectiveId == _selectedExamBundleId) return b;
      }
    }
    return widget.store.bundles.first;
  }

  List<MockExamQuestion> _buildExamQuestions(StudyBundle bundle) {
    final out = <MockExamQuestion>[];
    var qIndex = 1;

    for (final SocraticHomework hw in bundle.socraticHomeworks) {
      out.add(
        MockExamQuestion(
          questionId: '${bundle.effectiveId}_q$qIndex',
          topic: '${bundle.courseName} — Sayfa ${hw.sourcePage}',
          sourceTag: 'green_homework',
          points: 25,
          prompt: hw.problemSummary,
          expectedAnswer: hw.fullSolutionLatex,
          verificationLhs: hw.verification?.expression,
          verificationRhs: hw.verification?.expected,
          rubricSteps: <String>[
            if (hw.hint1Method.isNotEmpty) hw.hint1Method,
            if (hw.hint2FirstStep.isNotEmpty) hw.hint2FirstStep,
          ],
        ),
      );
      qIndex++;
    }

    for (final ActiveRecallCard card in bundle.activeRecallCards.take(4)) {
      out.add(
        MockExamQuestion(
          questionId: '${bundle.effectiveId}_q$qIndex',
          topic: card.tags.isNotEmpty ? card.tags.first : bundle.courseName,
          sourceTag: 'active_recall',
          points: 15,
          prompt: card.front,
          expectedAnswer: card.back,
          rubricSteps: <String>[
            card.back,
            if (card.examTrapWarning != null) card.examTrapWarning!,
          ],
        ),
      );
      qIndex++;
    }

    for (final String past in bundle.matchedPastQuestions.take(2)) {
      out.add(
        MockExamQuestion(
          questionId: '${bundle.effectiveId}_q$qIndex',
          topic: 'Çıkmış Soru Benzeri',
          sourceTag: 'yellow_exam',
          points: 20,
          prompt: past,
          expectedAnswer: bundle.examTraps.isNotEmpty
              ? bundle.examTraps.first
              : bundle.feynmanSummary.join(' '),
          rubricSteps: bundle.formulasAndTheorems.take(2).toList(),
        ),
      );
      qIndex++;
    }

    if (out.isEmpty && bundle.feynmanSummary.isNotEmpty) {
      out.add(
        MockExamQuestion(
          questionId: '${bundle.effectiveId}_q1',
          topic: bundle.courseName,
          sourceTag: 'feynman',
          points: 20,
          prompt: '${bundle.courseName} temel fikrini kendi cümlelerinizle açıklayın.',
          expectedAnswer: bundle.feynmanSummary.join(' '),
          rubricSteps: bundle.feynmanSummary,
        ),
      );
    }

    return out;
  }

  TextEditingController _ctrlFor(String qId) {
    return _answerCtrls.putIfAbsent(qId, () => TextEditingController());
  }

  Future<void> _gradeExam(
    StudyBundle bundle,
    List<MockExamQuestion> questions,
  ) async {
    final newGrades = <String, _QuestionGrade>{};
    var earnedTotal = 0;
    var possibleTotal = 0;

    for (final MockExamQuestion q in questions) {
      possibleTotal += q.points;
      final userAns = _ctrlFor(q.questionId).text.trim();
      if (userAns.isEmpty) {
        newGrades[q.questionId] = _QuestionGrade(
          earned: 0,
          possible: q.points,
          passed: false,
          feedback: 'Yanıt girilmedi.',
        );
        continue;
      }

      final rhs = (q.verificationRhs != null && q.verificationRhs!.trim().isNotEmpty)
          ? q.verificationRhs!
          : null;
      if (rhs != null) {
        final res = LocalMathVerifier.verifyEquivalence(userAns, rhs);
        if (res.verified) {
          earnedTotal += q.points;
          newGrades[q.questionId] = _QuestionGrade(
            earned: q.points,
            possible: q.points,
            passed: true,
            feedback: 'Matematiksel olarak doğrulandı (${res.detail}).',
          );
          continue;
        }
      }

      final scoreRatio = _keywordCoverage(
        userAns,
        '${q.expectedAnswer} ${q.rubricSteps.join(' ')}',
      );
      final pts = (q.points * scoreRatio).round();
      earnedTotal += pts;
      newGrades[q.questionId] = _QuestionGrade(
        earned: pts,
        possible: q.points,
        passed: scoreRatio >= 0.55,
        feedback: scoreRatio >= 0.55
            ? 'Anahtar kavramlar kapsandı ($pts/${q.points} puan).'
            : 'Kısmi eşleşme ($pts/${q.points} puan). Beklenen: ${q.expectedAnswer}',
      );
    }

    await widget.store.saveExamRecord(
      ExamResultRecord(
        courseName: bundle.courseName,
        earnedPoints: earnedTotal,
        totalPoints: possibleTotal,
        categorySummary: '${questions.length} soru',
        takenAt: DateTime.now().toUtc(),
      ),
    );
    widget.onStoreChanged();

    if (mounted) {
      setState(() {
        _grades = newGrades;
      });
    }
  }

  double _keywordCoverage(String userText, String expectedText) {
    final normalizeRe = RegExp(r'[^\p{L}\p{N}\s]+', unicode: true);
    final userTokens = userText
        .toLowerCase()
        .replaceAll(normalizeRe, ' ')
        .split(RegExp(r'\s+'))
        .where((String w) => w.length >= 3)
        .toSet();
    final expectedTokens = expectedText
        .toLowerCase()
        .replaceAll(normalizeRe, ' ')
        .split(RegExp(r'\s+'))
        .where((String w) => w.length >= 3)
        .toSet();
    if (expectedTokens.isEmpty) {
      return userTokens.isNotEmpty ? 0.8 : 0.0;
    }
    var hits = 0;
    for (final String tok in expectedTokens) {
      if (userTokens.contains(tok)) hits++;
    }
    final ratio = hits / expectedTokens.length;
    if (ratio >= 0.45) return 1.0;
    if (ratio >= 0.22) return 0.7;
    if (hits >= 1) return 0.4;
    return 0.0;
  }

  Widget _buildLmsPane(BuildContext context, bool isWide) {
    final ed = StudySyncTheme.colorsOf(context);
    final cfg = _currentUniversity;

    return ListView(
      padding: EdgeInsets.symmetric(
        horizontal: isWide ? 20 : 16,
        vertical: 20,
      ),
      children: <Widget>[
        const SectionKicker(title: 'Üniversite & LMS'),
        const SizedBox(height: 12),
        DropdownButtonFormField<String>(
          initialValue: cfg.universityId,
          isExpanded: true,
          decoration: InputDecoration(
            labelText: 'Üniversite Portalı',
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
              widget.store.settings.copyWith(universityId: id),
            );
            widget.onStoreChanged();
            if (mounted) {
              setState(() {
                _sessionExpired = false;
                _statusMessage = null;
              });
            }
          },
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: <Widget>[
            FilledButton.icon(
              key: const Key('lms-webview-login-btn'),
              onPressed: _busy ? null : _openLoginWebView,
              icon: const Icon(Icons.login, size: 17),
              label: const Text('WebView ile Giriş Yap'),
            ),
            OutlinedButton.icon(
              key: const Key('lms-refresh-btn'),
              onPressed: _busy ? null : _refreshLms,
              icon: const Icon(Icons.refresh, size: 17),
              label: const Text('Duyuruları Güncelle'),
            ),
          ],
        ),
        if (_busy) ...<Widget>[
          const SizedBox(height: 12),
          LinearProgressIndicator(
            minHeight: 2,
            color: ed.accent,
            backgroundColor: ed.hairline,
          ),
        ],
        if (_sessionExpired) ...<Widget>[
          const SizedBox(height: 14),
          SessionExpiredStrip(
            universityName: cfg.universityName,
            onRenew: _openLoginWebView,
          ),
        ],
        if (_statusMessage != null && !_sessionExpired) ...<Widget>[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: ed.surface,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: ed.hairline),
            ),
            child: Text(
              _statusMessage!,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: _statusIsError ? ed.redMark : ed.ink,
                  ),
            ),
          ),
        ],
        const SizedBox(height: 24),
        SectionKicker(
          title: 'Yaklaşan Teslimler',
          trailing: Text(
            '${widget.store.deadlines.length}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
        const SizedBox(height: 10),
        if (widget.store.deadlines.isEmpty)
          Text(
            'Henüz yaklaşan ödev veya sınav teslim tarihi yok.',
            style: Theme.of(context).textTheme.bodySmall,
          )
        else
          ...widget.store.deadlines.map((LmsDeadline dl) {
            final daysLeft =
                dl.dueAt.difference(DateTime.now().toUtc()).inDays;
            final dueLabel = daysLeft >= 0 ? '$daysLeft gün kaldı' : 'Süre geçti';
            return Container(
              margin: const EdgeInsets.only(bottom: 8),
              decoration: BoxDecoration(
                color: ed.surface,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: ed.hairline),
              ),
              child: CheckboxListTile(
                value: dl.completed,
                activeColor: ed.accent,
                controlAffinity: ListTileControlAffinity.leading,
                onChanged: (_) async {
                  await widget.store.toggleDeadlineCompleted(dl.uniqueKey);
                  widget.onStoreChanged();
                  if (mounted) setState(() {});
                },
                title: Text(
                  dl.title,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        decoration: dl.completed
                            ? TextDecoration.lineThrough
                            : null,
                        color: dl.completed ? ed.inkMuted : ed.ink,
                      ),
                ),
                subtitle: Text(
                  '${dl.course} · $dueLabel',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            );
          }),
        const SizedBox(height: 22),
        SectionKicker(
          title: 'Son 48 Saat Duyuruları',
          trailing: Text(
            '${widget.store.announcements.length}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
        const SizedBox(height: 10),
        if (widget.store.announcements.isEmpty)
          Text(
            'Duyurular LMS girişinden sonra burada listelenir.',
            style: Theme.of(context).textTheme.bodySmall,
          )
        else
          ...widget.store.announcements.map((LmsAnnouncement ann) {
            return Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: ed.surface,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: ed.hairline),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    ann.course,
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    ann.title,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  if (ann.body.trim().isNotEmpty) ...<Widget>[
                    const SizedBox(height: 4),
                    Text(
                      ann.body.trim(),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ],
              ),
            );
          }),
      ],
    );
  }

  Widget _buildExamPane(BuildContext context, bool isWide) {
    final ed = StudySyncTheme.colorsOf(context);
    final bundle = _resolveExamBundle();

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
            const SectionKicker(title: 'Deneme Sınavı Stüdyosu'),
            const SizedBox(height: 12),
            if (bundle == null) ...<Widget>[
              Text(
                'Sınav oluşturmak için önce bir çalışma özeti hazırlayın',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              Text(
                'Notlar sekmesinden bir defteri Gemini/NotebookLM ile özetledikten sonra burada vize/final pratiği çözebilirsiniz.',
                style: Theme.of(context)
                    .textTheme
                    .bodyMedium
                    ?.copyWith(color: ed.inkMuted),
              ),
            ] else ...<Widget>[
              if (widget.store.bundles.length > 1)
                Padding(
                  padding: const EdgeInsets.only(bottom: 16),
                  child: DropdownButtonFormField<String>(
                    initialValue: bundle.effectiveId,
                    isExpanded: true,
                    decoration: InputDecoration(
                      labelText: 'Ders Özeti Seç',
                      filled: true,
                      fillColor: ed.surface,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: BorderSide(color: ed.hairline),
                      ),
                    ),
                    items: widget.store.bundles
                        .map(
                          (StudyBundle b) => DropdownMenuItem<String>(
                            value: b.effectiveId,
                            child: Text(
                              b.courseName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: (String? id) {
                      if (id == null) return;
                      setState(() {
                        _selectedExamBundleId = id;
                        _grades = <String, _QuestionGrade>{};
                      });
                    },
                  ),
                ),
              Builder(
                builder: (BuildContext context) {
                  final questions = _buildExamQuestions(bundle);
                  final totalPossible = questions.fold<int>(
                    0,
                    (int sum, MockExamQuestion q) => sum + q.points,
                  );
                  final totalEarned = _grades.values.fold<int>(
                    0,
                    (int sum, _QuestionGrade g) => sum + g.earned,
                  );

                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        '${bundle.courseName} — Deneme Sınavı (${questions.length} soru, $totalPossible puan)',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Formül soruları cihaz içi matematik doğrulayıcısı ile, sözel sorular kavram rubriği ile puanlanır.',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      const SizedBox(height: 16),
                      if (_grades.isNotEmpty) ...<Widget>[
                        Container(
                          margin: const EdgeInsets.only(bottom: 18),
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: ed.surface,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: ed.hairline),
                          ),
                          child: Container(
                            decoration: BoxDecoration(
                              border: Border(
                                left: BorderSide(color: ed.accent, width: 3),
                              ),
                            ),
                            padding: const EdgeInsets.only(left: 12),
                            child: Text(
                              'Sınav Sonucu: $totalEarned / $totalPossible puan (lokal geçmişe kaydedildi)',
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                          ),
                        ),
                      ],
                      ...questions.asMap().entries.map(
                        (MapEntry<int, MockExamQuestion> entry) {
                          final idx = entry.key;
                          final q = entry.value;
                          final grade = _grades[q.questionId];
                          return Container(
                            margin: const EdgeInsets.only(bottom: 16),
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(
                              color: ed.surface,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: ed.hairline),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: <Widget>[
                                    Expanded(
                                      child: Text(
                                        'Soru ${idx + 1} · ${q.topic}',
                                        style: Theme.of(context)
                                            .textTheme
                                            .labelSmall,
                                      ),
                                    ),
                                    Text(
                                      '${q.points} puan',
                                      style:
                                          Theme.of(context).textTheme.bodySmall,
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  q.prompt,
                                  style: Theme.of(context).textTheme.titleMedium,
                                ),
                                const SizedBox(height: 12),
                                TextField(
                                  controller: _ctrlFor(q.questionId),
                                  minLines: 2,
                                  maxLines: 4,
                                  decoration: InputDecoration(
                                    hintText: q.verificationRhs != null
                                        ? 'Matematiksel ifadeyi veya sonucu yazın'
                                        : 'Yanıtınızı yazın',
                                    filled: true,
                                    fillColor: ed.canvas,
                                    border: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(8),
                                      borderSide:
                                          BorderSide(color: ed.hairline),
                                    ),
                                    enabledBorder: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(8),
                                      borderSide:
                                          BorderSide(color: ed.hairline),
                                    ),
                                  ),
                                ),
                                if (grade != null) ...<Widget>[
                                  const SizedBox(height: 10),
                                  Container(
                                    decoration: BoxDecoration(
                                      border: Border(
                                        left: BorderSide(
                                          color: grade.passed
                                              ? ed.greenMark
                                              : ed.amberMark,
                                          width: 3,
                                        ),
                                      ),
                                    ),
                                    padding: const EdgeInsets.only(left: 10),
                                    child: Text(
                                      grade.feedback,
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodySmall
                                          ?.copyWith(color: ed.ink),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          );
                        },
                      ),
                      FilledButton.icon(
                        key: const Key('grade-exam-btn'),
                        onPressed: () => _gradeExam(bundle, questions),
                        icon: const Icon(Icons.fact_check_outlined, size: 18),
                        label: const Text('Cevapları Değerlendir'),
                      ),
                    ],
                  );
                },
              ),
            ],
            if (widget.store.examResults.isNotEmpty) ...<Widget>[
              const SizedBox(height: 28),
              const SectionKicker(title: 'Geçmiş Sınav Sonuçları'),
              const SizedBox(height: 10),
              ...widget.store.examResults.take(5).map((ExamResultRecord rec) {
                final date =
                    rec.takenAt.toLocal().toIso8601String().substring(0, 10);
                return Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          '${rec.courseName} ($date)',
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                      ),
                      Text(
                        '${rec.earnedPoints} / ${rec.totalPoints}',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ],
                  ),
                );
              }),
            ],
            const SizedBox(height: 32),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ed = StudySyncTheme.colorsOf(context);

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final isWide = constraints.maxWidth >= 760;
        if (isWide) {
          return Row(
            children: <Widget>[
              SizedBox(
                width: 360,
                child: Container(
                  color: ed.sidebar,
                  child: _buildLmsPane(context, true),
                ),
              ),
              VerticalDivider(width: 1, thickness: 1, color: ed.hairline),
              Expanded(child: _buildExamPane(context, true)),
            ],
          );
        }

        return Column(
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: SegmentedButton<int>(
                segments: const <ButtonSegment<int>>[
                  ButtonSegment<int>(
                    value: 0,
                    label: Text('LMS & Takvim'),
                    icon: Icon(Icons.event_note_outlined),
                  ),
                  ButtonSegment<int>(
                    value: 1,
                    label: Text('Sınav Stüdyosu'),
                    icon: Icon(Icons.quiz_outlined),
                  ),
                ],
                selected: <int>{_mobileSubTab},
                onSelectionChanged: (Set<int> val) {
                  setState(() {
                    _mobileSubTab = val.first;
                  });
                },
              ),
            ),
            Expanded(
              child: _mobileSubTab == 0
                  ? _buildLmsPane(context, false)
                  : _buildExamPane(context, false),
            ),
          ],
        );
      },
    );
  }
}

class _QuestionGrade {
  const _QuestionGrade({
    required this.earned,
    required this.possible,
    required this.passed,
    required this.feedback,
  });

  final int earned;
  final int possible;
  final bool passed;
  final String feedback;
}
