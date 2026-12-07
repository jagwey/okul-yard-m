// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../models/studysync_models.dart';
import '../theme/app_theme.dart';

class StudyReaderScreen extends StatefulWidget {
  const StudyReaderScreen({
    super.key,
    required this.bundle,
  });

  final StudyBundle bundle;

  @override
  State<StudyReaderScreen> createState() => _StudyReaderScreenState();
}

class _StudyReaderScreenState extends State<StudyReaderScreen> {
  final Set<int> _flippedCards = <int>{};

  @override
  Widget build(BuildContext context) {
    final bundle = widget.bundle;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: <Widget>[
        Text(
          '1. 3 Cümlede Feynman Özeti',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: bundle.feynmanSummary
                  .map(
                    (String s) => Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Text('• $s'),
                    ),
                  )
                  .toList(),
            ),
          ),
        ),
        if (bundle.boardErrorFlags.isNotEmpty) ...<Widget>[
          const SizedBox(height: 16),
          Text(
            '2. Tahta Hatası Dedektörü',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          ...bundle.boardErrorFlags.map(
            (BoardErrorFlag flag) => Card(
              child: ListTile(
                leading: const Icon(
                  Icons.warning_amber_rounded,
                  color: StudySyncTheme.examYellow,
                ),
                title: Text(
                  'Sayfa ${flag.pageIndex}: ${flag.studentWrote} → ${flag.likelyIntended}',
                ),
                subtitle: Text(flag.explanation),
              ),
            ),
          ),
        ],
        const SizedBox(height: 16),
        Text(
          '3. Sokratik Yeşil Ödevler',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        ...bundle.socraticHomeworks.asMap().entries.map(
          (MapEntry<int, SocraticHomework> entry) {
            final hw = entry.value;
            final verified = hw.verification?.verified ?? false;
            return Card(
              margin: const EdgeInsets.only(bottom: 12),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        const Icon(
                          Icons.check_circle_outline,
                          color: StudySyncTheme.homeworkGreen,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Sayfa ${hw.sourcePage}: ${hw.problemSummary}',
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ),
                        if (hw.verification != null)
                          Chip(
                            label: Text(
                              verified
                                  ? 'Doğrulandı (${hw.verification!.method})'
                                  : 'Kontrol Gerekli',
                            ),
                          ),
                      ],
                    ),
                    ExpansionTile(
                      key: Key('hw-${entry.key}-hint1'),
                      title: const Text('İpucu 1 (Yöntem / Teorem)'),
                      children: <Widget>[
                        Padding(
                          padding: const EdgeInsets.all(12),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: Text(hw.hint1Method),
                          ),
                        ),
                      ],
                    ),
                    ExpansionTile(
                      key: Key('hw-${entry.key}-hint2'),
                      title: const Text('İpucu 2 (İlk Adım)'),
                      children: <Widget>[
                        Padding(
                          padding: const EdgeInsets.all(12),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: Text(hw.hint2FirstStep),
                          ),
                        ),
                      ],
                    ),
                    ExpansionTile(
                      key: Key('hw-${entry.key}-solution'),
                      title: const Text('Tam Çözüm (Spoiler)'),
                      children: <Widget>[
                        Padding(
                          padding: const EdgeInsets.all(12),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: Text(hw.fullSolutionLatex),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        ),
        if (bundle.confusedExplanations.isNotEmpty) ...<Widget>[
          const SizedBox(height: 16),
          Text(
            '4. Kırmızı Anlaşılmayan Yerler',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          ...bundle.confusedExplanations.map(
            (String text) => Card(
              child: ListTile(
                leading: const Icon(
                  Icons.help_outline,
                  color: StudySyncTheme.confusedRed,
                ),
                title: Text(text),
              ),
            ),
          ),
        ],
        const SizedBox(height: 16),
        Text(
          '5. Active Recall Kartları (Çevirmek için dokunun)',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        ...bundle.activeRecallCards.asMap().entries.map(
          (MapEntry<int, ActiveRecallCard> entry) {
            final idx = entry.key;
            final card = entry.value;
            final isFlipped = _flippedCards.contains(idx);
            return Card(
              key: Key('flashcard-$idx'),
              margin: const EdgeInsets.only(bottom: 10),
              child: InkWell(
                borderRadius: BorderRadius.circular(16),
                onTap: () {
                  setState(() {
                    if (isFlipped) {
                      _flippedCards.remove(idx);
                    } else {
                      _flippedCards.add(idx);
                    }
                  });
                },
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        isFlipped ? 'CEVAP' : 'SORU',
                        style: Theme.of(context).textTheme.labelSmall,
                      ),
                      const SizedBox(height: 6),
                      Text(
                        isFlipped ? card.back : card.front,
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      if (isFlipped && card.examTrapWarning != null) ...<Widget>[
                        const SizedBox(height: 8),
                        Text(
                          '⚠️ Sınav Tuzağı: ${card.examTrapWarning}',
                          style: const TextStyle(
                            color: StudySyncTheme.examYellow,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}
