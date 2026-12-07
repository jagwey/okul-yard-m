// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../models/studysync_models.dart';
import '../theme/app_theme.dart';

class SectionKicker extends StatelessWidget {
  const SectionKicker({
    super.key,
    required this.title,
    this.trailing,
  });

  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final ed = StudySyncTheme.colorsOf(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: <Widget>[
            Text(
              title.toUpperCase(),
              style: Theme.of(context).textTheme.labelSmall,
            ),
            if (trailing != null) trailing!,
          ],
        ),
        const SizedBox(height: 6),
        Divider(color: ed.hairline, height: 1),
      ],
    );
  }
}

class InkDotCount extends StatelessWidget {
  const InkDotCount({
    super.key,
    required this.color,
    required this.label,
    required this.count,
  });

  final Color color;
  final String label;
  final int count;

  @override
  Widget build(BuildContext context) {
    final ed = StudySyncTheme.colorsOf(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
          ),
        ),
        const SizedBox(width: 5),
        Text(
          '$count $label',
          style: TextStyle(fontSize: 12.5, color: ed.inkMuted),
        ),
      ],
    );
  }
}

class SessionExpiredStrip extends StatelessWidget {
  const SessionExpiredStrip({
    super.key,
    required this.universityName,
    required this.onRenew,
  });

  final String universityName;
  final VoidCallback onRenew;

  @override
  Widget build(BuildContext context) {
    final ed = StudySyncTheme.colorsOf(context);
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      decoration: BoxDecoration(
        color: ed.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: ed.hairline),
      ),
      child: Container(
        decoration: BoxDecoration(
          border: Border(
            left: BorderSide(color: ed.redMark, width: 3),
          ),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: <Widget>[
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    'Oturum Süresi Doldu ($universityName)',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          color: ed.redMark,
                        ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Duyuru ve ders materyallerini çekmek için tarayıcı penceresinden girişi yenileyin.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            FilledButton(
              key: const Key('renew-lms-btn'),
              onPressed: onRenew,
              child: const Text('Oturumu Yenile'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Yeşil ödev sorusu için Sokratik kademeli açılan editorial okuma bloğu.
class SocraticExerciseBlock extends StatefulWidget {
  const SocraticExerciseBlock({
    super.key,
    required this.index,
    required this.homework,
  });

  final int index;
  final SocraticHomework homework;

  @override
  State<SocraticExerciseBlock> createState() => _SocraticExerciseBlockState();
}

class _SocraticExerciseBlockState extends State<SocraticExerciseBlock> {
  int _revealStage = 0; // 0: kapalı, 1: ipucu1, 2: ipucu2, 3: tam çözüm

  @override
  Widget build(BuildContext context) {
    final ed = StudySyncTheme.colorsOf(context);
    final hw = widget.homework;
    final ver = hw.verification;

    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      decoration: BoxDecoration(
        color: ed.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: ed.hairline),
      ),
      child: Container(
        decoration: BoxDecoration(
          border: Border(
            left: BorderSide(color: ed.greenMark, width: 3),
          ),
        ),
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Expanded(
                  child: Text(
                    'Sayfa ${hw.sourcePage} — ${hw.problemSummary}',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                if (ver != null)
                  Padding(
                    padding: const EdgeInsets.only(left: 12),
                    child: Text(
                      ver.verified
                          ? 'Doğrulandı (${ver.method})'
                          : 'Kontrol Gerekli',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: ver.verified ? ed.greenMark : ed.amberMark,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                OutlinedButton(
                  key: Key('hw-${widget.index}-hint1'),
                  onPressed: () {
                    setState(() {
                      _revealStage = _revealStage == 1 ? 0 : 1;
                    });
                  },
                  child: Text(
                    _revealStage >= 1 ? 'İpucu 1 Açık' : '1. İpucunu Göster',
                  ),
                ),
                OutlinedButton(
                  key: Key('hw-${widget.index}-hint2'),
                  onPressed: () {
                    setState(() {
                      _revealStage = _revealStage == 2 ? 1 : 2;
                    });
                  },
                  child: Text(
                    _revealStage >= 2 ? 'İpucu 2 Açık' : '2. İpucunu Göster',
                  ),
                ),
                OutlinedButton(
                  key: Key('hw-${widget.index}-solution'),
                  onPressed: () {
                    setState(() {
                      _revealStage = _revealStage == 3 ? 2 : 3;
                    });
                  },
                  child: Text(
                    _revealStage >= 3 ? 'Çözümü Gizle' : 'Tam Çözümü Aç',
                  ),
                ),
              ],
            ),
            AnimatedSize(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOut,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  if (_revealStage >= 1) ...<Widget>[
                    const SizedBox(height: 12),
                    _stepLine(
                      context,
                      'Yöntem İpucu',
                      hw.hint1Method,
                      ed.greenMark,
                    ),
                  ],
                  if (_revealStage >= 2) ...<Widget>[
                    const SizedBox(height: 10),
                    _stepLine(
                      context,
                      'İlk Adım',
                      hw.hint2FirstStep,
                      ed.blueMark,
                    ),
                  ],
                  if (_revealStage >= 3) ...<Widget>[
                    const SizedBox(height: 12),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: ed.formulaSurface,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: SelectableText(
                        hw.fullSolutionLatex,
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 13.5,
                          color: ed.ink,
                          height: 1.5,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _stepLine(
    BuildContext context,
    String title,
    String body,
    Color labelColor,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          title,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: labelColor,
          ),
        ),
        const SizedBox(height: 2),
        Text(body, style: Theme.of(context).textTheme.bodyMedium),
      ],
    );
  }
}

/// Tek karta odaklanan, dokunarak açılan ve ustalık bilgisini lokale kaydeden Active Recall destesi.
class InteractiveFlashcardDeck extends StatefulWidget {
  const InteractiveFlashcardDeck({
    super.key,
    required this.bundleId,
    required this.cards,
    required this.masteryLookup,
    required this.onMasteryChanged,
  });

  final String bundleId;
  final List<ActiveRecallCard> cards;
  final FlashcardMastery Function(String cardKey) masteryLookup;
  final Future<void> Function(String cardKey, FlashcardMastery state)
      onMasteryChanged;

  @override
  State<InteractiveFlashcardDeck> createState() =>
      _InteractiveFlashcardDeckState();
}

class _InteractiveFlashcardDeckState extends State<InteractiveFlashcardDeck> {
  int _index = 0;
  bool _showBack = false;

  String _cardKey(int i) => '${widget.bundleId}_card_$i';

  @override
  void didUpdateWidget(covariant InteractiveFlashcardDeck oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.bundleId != widget.bundleId ||
        _index >= widget.cards.length) {
      _index = 0;
      _showBack = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.cards.isEmpty) {
      return const SizedBox.shrink();
    }
    final ed = StudySyncTheme.colorsOf(context);
    final safeIdx = _index.clamp(0, widget.cards.length - 1);
    final card = widget.cards[safeIdx];
    final key = _cardKey(safeIdx);
    final mastery = widget.masteryLookup(key);

    var knownCount = 0;
    for (var i = 0; i < widget.cards.length; i++) {
      if (widget.masteryLookup(_cardKey(i)) == FlashcardMastery.known) {
        knownCount++;
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: <Widget>[
            Text(
              'Kart ${safeIdx + 1} / ${widget.cards.length}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            Text(
              '$knownCount / ${widget.cards.length} öğrenildi',
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: ed.greenMark,
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(2),
          child: LinearProgressIndicator(
            minHeight: 3,
            value: knownCount / widget.cards.length,
            backgroundColor: ed.hairline,
            valueColor: AlwaysStoppedAnimation<Color>(ed.greenMark),
          ),
        ),
        const SizedBox(height: 12),
        InkWell(
          key: const Key('flashcard-0'),
          borderRadius: BorderRadius.circular(10),
          onTap: () {
            setState(() {
              _showBack = !_showBack;
            });
          },
          child: Container(
            width: double.infinity,
            constraints: const BoxConstraints(minHeight: 156),
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: ed.surface,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: mastery == FlashcardMastery.known
                    ? ed.greenMark
                    : ed.hairline,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: <Widget>[
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: <Widget>[
                    Text(
                      _showBack ? 'CEVAP' : 'SORU',
                      style: Theme.of(context).textTheme.labelSmall,
                    ),
                    Text(
                      _showBack ? 'Gizlemek için dokun' : 'Cevabı gör',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Text(
                  _showBack ? card.back : card.front,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        height: 1.5,
                      ),
                ),
                if (_showBack && card.examTrapWarning != null) ...<Widget>[
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 8),
                    decoration: BoxDecoration(
                      color: ed.formulaSurface,
                      border: Border(
                        left: BorderSide(color: ed.amberMark, width: 3),
                      ),
                    ),
                    child: Text(
                      'Sınav Tuzağı: ${card.examTrapWarning}',
                      style: TextStyle(fontSize: 13, color: ed.ink),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: <Widget>[
            IconButton(
              tooltip: 'Önceki kart',
              onPressed: safeIdx > 0
                  ? () {
                      setState(() {
                        _index = safeIdx - 1;
                        _showBack = false;
                      });
                    }
                  : null,
              icon: const Icon(Icons.chevron_left),
            ),
            const Spacer(),
            OutlinedButton(
              onPressed: () async {
                await widget.onMasteryChanged(key, FlashcardMastery.learning);
                if (!mounted) return;
                if (safeIdx + 1 < widget.cards.length) {
                  setState(() {
                    _index = safeIdx + 1;
                    _showBack = false;
                  });
                }
              },
              child: const Text('Tekrar Et'),
            ),
            const SizedBox(width: 8),
            FilledButton(
              key: const Key('flashcard-known-btn'),
              onPressed: () async {
                await widget.onMasteryChanged(key, FlashcardMastery.known);
                if (!mounted) return;
                if (safeIdx + 1 < widget.cards.length) {
                  setState(() {
                    _index = safeIdx + 1;
                    _showBack = false;
                  });
                }
              },
              child: const Text('Bildim'),
            ),
            const Spacer(),
            IconButton(
              tooltip: 'Sonraki kart',
              onPressed: safeIdx + 1 < widget.cards.length
                  ? () {
                      setState(() {
                        _index = safeIdx + 1;
                        _showBack = false;
                      });
                    }
                  : null,
              icon: const Icon(Icons.chevron_right),
            ),
          ],
        ),
      ],
    );
  }
}

class AudioBriefingBar extends StatelessWidget {
  const AudioBriefingBar({
    super.key,
    required this.isPlaying,
    required this.onTogglePlay,
  });

  final bool isPlaying;
  final VoidCallback onTogglePlay;

  @override
  Widget build(BuildContext context) {
    final ed = StudySyncTheme.colorsOf(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: ed.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: ed.hairline),
      ),
      child: Row(
        children: <Widget>[
          Icon(
            isPlaying ? Icons.graphic_eq : Icons.headphones_outlined,
            color: ed.accent,
            size: 20,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  'Sesli Ders Özeti (Türkçe)',
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                ),
                Text(
                  isPlaying
                      ? 'Cihaz ses motoruyla okunuyor...'
                      : 'Yolda dinlemek için çevrimdışı sesli okuma.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
          OutlinedButton(
            onPressed: onTogglePlay,
            child: Text(isPlaying ? 'Durdur' : 'Dinle'),
          ),
        ],
      ),
    );
  }
}
