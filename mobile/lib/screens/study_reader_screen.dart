// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../models/studysync_models.dart';
import '../services/local_bundle_parser.dart';
import '../services/local_tts_service.dart';
import '../services/local_workspace_store.dart';
import '../services/share_and_saf_bridge.dart';
import '../theme/app_theme.dart';
import '../widgets/editorial_components.dart';

class StudyReaderScreen extends StatefulWidget {
  const StudyReaderScreen({
    super.key,
    required this.store,
    required this.ttsService,
    required this.bridge,
    required this.onOpenPasteSheet,
    required this.onStoreChanged,
    this.initialBundleId,
    this.onOpenExamForBundle,
  });

  final LocalWorkspaceStore store;
  final LocalTtsService ttsService;
  final ShareAndSafBridge bridge;
  final Future<void> Function({
    ParsedNotebook? notebook,
    String? initialText,
  }) onOpenPasteSheet;
  final VoidCallback onStoreChanged;
  final String? initialBundleId;
  final ValueChanged<StudyBundle>? onOpenExamForBundle;

  @override
  State<StudyReaderScreen> createState() => _StudyReaderScreenState();
}

class _StudyReaderScreenState extends State<StudyReaderScreen> {
  final TextEditingController _searchCtrl = TextEditingController();
  String? _selectedBundleId;
  bool _showMobileDetail = false;
  bool _isSpeaking = false;

  @override
  void initState() {
    super.initState();
    _selectedBundleId = widget.initialBundleId ??
        (widget.store.bundles.isNotEmpty
            ? widget.store.bundles.first.effectiveId
            : null);
  }

  @override
  void didUpdateWidget(covariant StudyReaderScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialBundleId != null &&
        widget.initialBundleId != oldWidget.initialBundleId) {
      _selectedBundleId = widget.initialBundleId;
      _showMobileDetail = true;
    } else if (_selectedBundleId == null && widget.store.bundles.isNotEmpty) {
      _selectedBundleId = widget.store.bundles.first.effectiveId;
    } else if (_selectedBundleId != null &&
        widget.store.bundles.every(
          (StudyBundle b) => b.effectiveId != _selectedBundleId,
        )) {
      _selectedBundleId = widget.store.bundles.isNotEmpty
          ? widget.store.bundles.first.effectiveId
          : null;
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  StudyBundle? _resolveSelected(List<StudyBundle> all) {
    if (all.isEmpty) return null;
    if (_selectedBundleId != null) {
      for (final StudyBundle b in all) {
        if (b.effectiveId == _selectedBundleId) return b;
      }
    }
    return all.first;
  }

  Future<void> _toggleSpeech(StudyBundle bundle) async {
    if (_isSpeaking) {
      await widget.ttsService.stop();
      if (mounted) {
        setState(() {
          _isSpeaking = false;
        });
      }
      return;
    }
    final script = LocalBundleParser.buildPodcastScript(bundle);
    setState(() {
      _isSpeaking = true;
    });
    await widget.ttsService.speak(script);
  }

  String _providerLabel(String provider) {
    switch (provider) {
      case 'gemini_api':
        return 'Gemini API';
      case 'notebooklm':
        return 'NotebookLM';
      case 'student_pack':
        return 'Yapıştırılan Yanıt';
      case 'companion':
        return 'Masaüstü / MCP';
      default:
        return 'Yerel';
    }
  }

  Widget _buildMasterList(BuildContext context, bool isWide) {
    final ed = StudySyncTheme.colorsOf(context);
    final filtered = widget.store.searchBundles(_searchCtrl.text);
    final selected = _resolveSelected(widget.store.bundles);

    return Container(
      color: isWide ? ed.sidebar : ed.canvas,
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SectionKicker(
            title: 'Çalışma Paketi',
            trailing: Text(
              '${widget.store.bundles.length} özet',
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
              hintText: 'Özet, formül veya kart ara',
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
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              key: const Key('reader-paste-btn'),
              onPressed: () => widget.onOpenPasteSheet(),
              icon: const Icon(Icons.content_paste_outlined, size: 18),
              label: const Text('Yanıt Yapıştır'),
            ),
          ),
          const SizedBox(height: 10),
          Divider(color: ed.hairline, height: 1),
          const SizedBox(height: 6),
          Expanded(
            child: filtered.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(
                        widget.store.bundles.isEmpty
                            ? 'Henüz çalışma özeti yok.'
                            : 'Eşleşen özet bulunamadı.',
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
                      final b = filtered[i];
                      final isSelected =
                          selected?.effectiveId == b.effectiveId;
                      return InkWell(
                        onTap: () {
                          setState(() {
                            _selectedBundleId = b.effectiveId;
                            _showMobileDetail = true;
                          });
                        },
                        child: Container(
                          decoration: BoxDecoration(
                            color:
                                isSelected ? ed.surface : Colors.transparent,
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
                                b.courseName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context)
                                    .textTheme
                                    .titleMedium
                                    ?.copyWith(fontSize: 15),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                '${_providerLabel(b.provider)} · '
                                '${b.socraticHomeworks.length} ödev · '
                                '${b.activeRecallCards.length} kart',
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
              const SectionKicker(title: 'Çalışma Paketi'),
              const SizedBox(height: 16),
              Text(
                'Henüz kayıtlı bir çalışma özeti yok',
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 10),
              Text(
                'Notlar sekmesinden bir defter seçip "Gemini ile Özetle" diyebilir ya da webdeki Gemini/NotebookLM yanıtını doğrudan buraya yapıştırabilirsiniz.',
                style: Theme.of(context)
                    .textTheme
                    .bodyMedium
                    ?.copyWith(color: ed.inkMuted),
              ),
              const SizedBox(height: 18),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: <Widget>[
                  FilledButton.icon(
                    onPressed: () => widget.onOpenPasteSheet(),
                    icon: const Icon(Icons.content_paste_outlined, size: 18),
                    label: const Text('Yanıt Yapıştır'),
                  ),
                  OutlinedButton(
                    onPressed: () async {
                      await widget.store.seedSampleData();
                      widget.onStoreChanged();
                    },
                    child: const Text('Örnek Özet Yükle'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _accentCallout(
    BuildContext context, {
    required Color accentColor,
    required String text,
    String? caption,
  }) {
    final ed = StudySyncTheme.colorsOf(context);
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: ed.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: ed.hairline),
      ),
      child: Container(
        decoration: BoxDecoration(
          border: Border(
            left: BorderSide(color: accentColor, width: 3),
          ),
        ),
        padding: const EdgeInsets.only(left: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            if (caption != null) ...<Widget>[
              Text(
                caption,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: accentColor,
                ),
              ),
              const SizedBox(height: 3),
            ],
            Text(text, style: Theme.of(context).textTheme.bodyMedium),
          ],
        ),
      ),
    );
  }

  Widget _buildDetailPane(
    BuildContext context,
    StudyBundle bundle,
    bool isWide,
  ) {
    final ed = StudySyncTheme.colorsOf(context);
    final dateStr =
        bundle.generatedAt.toLocal().toIso8601String().substring(0, 10);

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
                  label: const Text('Özetler'),
                ),
              ),
              const SizedBox(height: 4),
            ],
            SectionKicker(
              title: _providerLabel(bundle.provider),
              trailing: Text(
                bundle.diffSavingsPercent > 0
                    ? '$dateStr · %${bundle.diffSavingsPercent.toStringAsFixed(0)} token tasarrufu'
                    : dateStr,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Expanded(
                  child: Text(
                    bundle.courseName,
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                ),
                IconButton(
                  tooltip: 'Özeti Sil',
                  onPressed: () async {
                    if (_isSpeaking) {
                      await widget.ttsService.stop();
                      _isSpeaking = false;
                    }
                    await widget.store.deleteBundle(bundle.effectiveId);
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
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                OutlinedButton.icon(
                  onPressed: () {
                    final md = LocalBundleParser.formatStudyMarkdown(bundle);
                    widget.bridge.shareText(
                      md,
                      subject: '${bundle.courseName} — StudySync Özet',
                    );
                  },
                  icon: const Icon(Icons.ios_share_outlined, size: 17),
                  label: const Text('Markdown Paylaş'),
                ),
                if (bundle.activeRecallCards.isNotEmpty)
                  OutlinedButton.icon(
                    onPressed: () {
                      final tsv = LocalBundleParser.formatAnkiTsv(
                        bundle.activeRecallCards,
                      );
                      widget.bridge.shareText(
                        tsv,
                        subject: '${bundle.courseName} — Anki TSV',
                      );
                    },
                    icon: const Icon(Icons.style_outlined, size: 17),
                    label: const Text('Anki TSV'),
                  ),
                if (bundle.notebookLmUrl != null &&
                    bundle.notebookLmUrl!.trim().isNotEmpty)
                  OutlinedButton.icon(
                    onPressed: () async {
                      final clip = await widget.bridge.openWebWorkspace(
                        url: bundle.notebookLmUrl!,
                        title: 'NotebookLM — ${bundle.courseName}',
                      );
                      if (clip.trim().isNotEmpty) {
                        await widget.onOpenPasteSheet(initialText: clip);
                      }
                    },
                    icon: const Icon(Icons.open_in_new_outlined, size: 17),
                    label: const Text("NotebookLM'de Aç"),
                  ),
                if (widget.onOpenExamForBundle != null)
                  OutlinedButton.icon(
                    onPressed: () => widget.onOpenExamForBundle!(bundle),
                    icon: const Icon(Icons.assignment_outlined, size: 17),
                    label: const Text('Deneme Sınavı'),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            AudioBriefingBar(
              isPlaying: _isSpeaking,
              onTogglePlay: () => _toggleSpeech(bundle),
            ),
            if (bundle.feynmanSummary.isNotEmpty) ...<Widget>[
              const SizedBox(height: 24),
              const SectionKicker(title: 'Feynman Özeti'),
              const SizedBox(height: 12),
              ...bundle.feynmanSummary.map(
                (String line) => Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Container(
                    decoration: BoxDecoration(
                      border: Border(
                        left: BorderSide(color: ed.accent, width: 3),
                      ),
                    ),
                    padding: const EdgeInsets.only(left: 12),
                    child: Text(
                      line,
                      style: Theme.of(context).textTheme.bodyLarge,
                    ),
                  ),
                ),
              ),
            ],
            if (bundle.boardErrorFlags.isNotEmpty) ...<Widget>[
              const SizedBox(height: 20),
              const SectionKicker(title: 'Tahta Hata Kontrolleri'),
              const SizedBox(height: 12),
              ...bundle.boardErrorFlags.map(
                (BoardErrorFlag flag) => _accentCallout(
                  context,
                  accentColor: ed.amberMark,
                  caption: 'Sayfa ${flag.pageIndex} — Dikkat',
                  text:
                      'Yazılan: "${flag.studentWrote}" → Doğrusu: "${flag.likelyIntended}". ${flag.explanation}',
                ),
              ),
            ],
            if (bundle.socraticHomeworks.isNotEmpty) ...<Widget>[
              const SizedBox(height: 20),
              const SectionKicker(title: 'Yeşil Ödev Soruları'),
              const SizedBox(height: 12),
              for (var i = 0; i < bundle.socraticHomeworks.length; i++)
                SocraticExerciseBlock(
                  index: i,
                  homework: bundle.socraticHomeworks[i],
                ),
            ],
            if (bundle.confusedExplanations.isNotEmpty) ...<Widget>[
              const SizedBox(height: 20),
              const SectionKicker(title: 'Kırmızı — Sıfırdan Açıklama'),
              const SizedBox(height: 12),
              ...bundle.confusedExplanations.map(
                (String exp) => _accentCallout(
                  context,
                  accentColor: ed.redMark,
                  text: exp,
                ),
              ),
            ],
            if (bundle.formulasAndTheorems.isNotEmpty) ...<Widget>[
              const SizedBox(height: 20),
              const SectionKicker(title: 'Mavi — Formüller ve Teoremler'),
              const SizedBox(height: 12),
              ...bundle.formulasAndTheorems.map(
                (String formula) => Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: ed.formulaSurface,
                    borderRadius: BorderRadius.circular(8),
                    border: Border(
                      left: BorderSide(color: ed.blueMark, width: 3),
                    ),
                  ),
                  child: SelectableText(
                    formula,
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 13.5,
                      color: ed.ink,
                      height: 1.5,
                    ),
                  ),
                ),
              ),
            ],
            if (bundle.keyExamplesAndProofs.isNotEmpty) ...<Widget>[
              const SizedBox(height: 20),
              const SectionKicker(title: 'Temel Örnekler ve İspatlar'),
              const SizedBox(height: 12),
              ...bundle.keyExamplesAndProofs.map(
                (String ex) => Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    '• $ex',
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ),
              ),
            ],
            if (bundle.matchedPastQuestions.isNotEmpty) ...<Widget>[
              const SizedBox(height: 20),
              const SectionKicker(title: 'Çıkmış Benzer Sorular'),
              const SizedBox(height: 12),
              ...bundle.matchedPastQuestions.map(
                (String q) => _accentCallout(
                  context,
                  accentColor: ed.amberMark,
                  text: q,
                ),
              ),
            ],
            if (bundle.examTraps.isNotEmpty) ...<Widget>[
              const SizedBox(height: 20),
              const SectionKicker(title: 'Sınav Tuzakları'),
              const SizedBox(height: 12),
              ...bundle.examTraps.map(
                (String trap) => _accentCallout(
                  context,
                  accentColor: ed.amberMark,
                  text: trap,
                ),
              ),
            ],
            if (bundle.activeRecallCards.isNotEmpty) ...<Widget>[
              const SizedBox(height: 24),
              const SectionKicker(title: 'Aktif Tekrar Kartları'),
              const SizedBox(height: 12),
              InteractiveFlashcardDeck(
                bundleId: bundle.effectiveId,
                cards: bundle.activeRecallCards,
                masteryLookup: widget.store.getFlashcardMastery,
                onMasteryChanged: (String key, FlashcardMastery state) async {
                  await widget.store.setFlashcardMastery(key, state);
                  widget.onStoreChanged();
                  if (mounted) setState(() {});
                },
              ),
            ],
            const SizedBox(height: 36),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ed = StudySyncTheme.colorsOf(context);
    final selected = _resolveSelected(widget.store.bundles);

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final isWide = constraints.maxWidth >= 760;
        if (isWide) {
          return Row(
            children: <Widget>[
              SizedBox(
                width: 280,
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
