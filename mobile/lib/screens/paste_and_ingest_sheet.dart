// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/studysync_models.dart';
import '../services/local_bundle_parser.dart';
import '../services/local_workspace_store.dart';
import '../theme/app_theme.dart';
import '../widgets/editorial_components.dart';

class PasteAndIngestSheet extends StatefulWidget {
  const PasteAndIngestSheet({
    super.key,
    required this.store,
    required this.onSaved,
    this.notebook,
    this.initialText,
  });

  final LocalWorkspaceStore store;
  final ValueChanged<StudyBundle> onSaved;
  final ParsedNotebook? notebook;
  final String? initialText;

  static Future<StudyBundle?> show(
    BuildContext context, {
    required LocalWorkspaceStore store,
    required ValueChanged<StudyBundle> onSaved,
    ParsedNotebook? notebook,
    String? initialText,
  }) {
    return showDialog<StudyBundle>(
      context: context,
      builder: (BuildContext ctx) => Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680, maxHeight: 680),
          child: PasteAndIngestSheet(
            store: store,
            onSaved: onSaved,
            notebook: notebook,
            initialText: initialText,
          ),
        ),
      ),
    );
  }

  @override
  State<PasteAndIngestSheet> createState() => _PasteAndIngestSheetState();
}

class _PasteAndIngestSheetState extends State<PasteAndIngestSheet> {
  late final TextEditingController _courseCtrl;
  late final TextEditingController _rawCtrl;
  String? _errorText;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _courseCtrl = TextEditingController(
      text: widget.notebook?.effectiveCourseName ?? '',
    );
    _rawCtrl = TextEditingController(text: widget.initialText ?? '');
  }

  @override
  void dispose() {
    _courseCtrl.dispose();
    _rawCtrl.dispose();
    super.dispose();
  }

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text ?? '';
    if (text.trim().isEmpty) {
      if (mounted) {
        setState(() {
          _errorText = 'Panoda metin bulunamadı.';
        });
      }
      return;
    }
    if (mounted) {
      setState(() {
        _rawCtrl.text = text;
        _errorText = null;
      });
    }
  }

  Future<void> _ingestAndSave() async {
    final raw = _rawCtrl.text.trim();
    if (raw.isEmpty) {
      setState(() {
        _errorText =
            'Lütfen Gemini veya NotebookLM çıktısını (JSON ya da Markdown) yapıştırın.';
      });
      return;
    }

    setState(() {
      _saving = true;
      _errorText = null;
    });

    try {
      final course = _courseCtrl.text.trim().isNotEmpty
          ? _courseCtrl.text.trim()
          : (widget.notebook?.effectiveCourseName ?? 'Ders Özeti');
      final diffSavings = widget.notebook != null
          ? widget.store.previewDiff(widget.notebook!).savingsPercent
          : 0.0;

      final parsed = LocalBundleParser.parseBundleFromText(
        raw,
        courseName: course,
        noteId: widget.notebook?.notebookId,
        provider: 'student_pack',
        diffSavingsPercent: diffSavings,
      );

      if (widget.notebook != null) {
        await widget.store.commitNoteDiff(
          widget.notebook!,
          savingsPercent: diffSavings,
        );
      }
      final saved = await widget.store.saveBundle(parsed);
      widget.onSaved(saved);
      if (mounted) {
        Navigator.of(context).pop(saved);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorText = 'Çıktı ayrıştırılamadı: $e';
          _saving = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final ed = StudySyncTheme.colorsOf(context);
    return Container(
      color: ed.canvas,
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SectionKicker(
            title: 'Yanıtı İçe Aktar',
            trailing: IconButton(
              tooltip: 'Kapat',
              onPressed: () => Navigator.of(context).pop(),
              icon: Icon(Icons.close, size: 18, color: ed.inkMuted),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            'API anahtarı olmadan webdeki Gemini veya NotebookLM yanıtını yapıştırarak etkileşimli kartlara dönüştürün.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _courseCtrl,
            decoration: InputDecoration(
              labelText: 'Ders Adı',
              hintText: 'Örn: Diferansiyel Denklemler',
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
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: <Widget>[
              Text(
                'JSON veya Markdown Çıktısı',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              TextButton.icon(
                onPressed: _pasteFromClipboard,
                icon: const Icon(Icons.content_paste_go_outlined, size: 16),
                label: const Text('Panoyu Getir'),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Expanded(
            child: TextField(
              key: const Key('paste-json-field'),
              controller: _rawCtrl,
              maxLines: null,
              expands: true,
              textAlignVertical: TextAlignVertical.top,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
              decoration: InputDecoration(
                hintText:
                    '{"feynman_summary": [...], "socratic_homeworks": [...]} veya başlıklandırılmış Türkçe ders özeti...',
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
          ),
          if (_errorText != null) ...<Widget>[
            const SizedBox(height: 10),
            Text(
              _errorText!,
              style: Theme.of(context)
                  .textTheme
                  .bodySmall
                  ?.copyWith(color: ed.redMark),
            ),
          ],
          const SizedBox(height: 14),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: <Widget>[
              OutlinedButton(
                onPressed:
                    _saving ? null : () => Navigator.of(context).pop(),
                child: const Text('Vazgeç'),
              ),
              const SizedBox(width: 10),
              FilledButton(
                key: const Key('ingest-save-btn'),
                onPressed: _saving ? null : _ingestAndSave,
                child: const Text('Özeti Ayrıştır ve Kaydet'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
