// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../models/studysync_models.dart';
import '../services/local_workspace_store.dart';
import '../theme/app_theme.dart';
import '../widgets/editorial_components.dart';
import 'lms_and_deadlines_screen.dart';

class OnboardingDialog extends StatefulWidget {
  const OnboardingDialog({
    super.key,
    required this.store,
    required this.onCompleted,
  });

  final LocalWorkspaceStore store;
  final VoidCallback onCompleted;

  static Future<void> showIfNeeded(
    BuildContext context, {
    required LocalWorkspaceStore store,
    required VoidCallback onCompleted,
  }) async {
    if (store.settings.onboardingCompleted) return;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (BuildContext ctx) => Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: OnboardingDialog(
            store: store,
            onCompleted: onCompleted,
          ),
        ),
      ),
    );
  }

  @override
  State<OnboardingDialog> createState() => _OnboardingDialogState();
}

class _OnboardingDialogState extends State<OnboardingDialog> {
  late String _universityId;
  late String _aiMode;

  @override
  void initState() {
    super.initState();
    _universityId = findUniversityById(widget.store.settings.universityId)
        .universityId;
    _aiMode = widget.store.settings.aiMode;
  }

  Future<void> _finish({bool withSample = false}) async {
    await widget.store.updateSettings(
      widget.store.settings.copyWith(
        universityId: _universityId,
        aiMode: _aiMode,
        onboardingCompleted: true,
      ),
    );
    if (withSample && widget.store.notes.isEmpty) {
      await widget.store.seedSampleData();
    }
    widget.onCompleted();
    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final ed = StudySyncTheme.colorsOf(context);
    return Container(
      color: ed.canvas,
      padding: const EdgeInsets.all(24),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            const SectionKicker(title: 'Hoş Geldiniz'),
            const SizedBox(height: 12),
            Text(
              'StudySync Tablet Kurulumu',
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: 8),
            Text(
              'Tüm notlarınız, özetleriniz ve kart ilerlemeniz yalnızca cihazınızda saklanır.',
              style: Theme.of(context)
                  .textTheme
                  .bodyMedium
                  ?.copyWith(color: ed.inkMuted),
            ),
            const SizedBox(height: 20),
            DropdownButtonFormField<String>(
              initialValue: _universityId,
              isExpanded: true,
              decoration: InputDecoration(
                labelText: '1. Üniversiteniz',
                filled: true,
                fillColor: ed.surface,
                border: OutlineInputBorder(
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
              onChanged: (String? id) {
                if (id == null) return;
                setState(() {
                  _universityId = id;
                });
              },
            ),
            const SizedBox(height: 16),
            DropdownButtonFormField<String>(
              initialValue: _aiMode,
              isExpanded: true,
              decoration: InputDecoration(
                labelText: '2. Tercih Ettiğiniz Yapay Zeka Akışı',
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
                  child: Text('Gemini AI Studio API (Doğrudan Özet)'),
                ),
                DropdownMenuItem<String>(
                  value: 'notebooklm',
                  child: Text('Google NotebookLM Workspace'),
                ),
                DropdownMenuItem<String>(
                  value: 'student_pack',
                  child: Text('API Anahtarsız Web + Yanıt Yapıştır'),
                ),
              ],
              onChanged: (String? mode) {
                if (mode == null) return;
                setState(() {
                  _aiMode = mode;
                });
              },
            ),
            const SizedBox(height: 24),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              alignment: WrapAlignment.end,
              children: <Widget>[
                OutlinedButton(
                  onPressed: () => _finish(withSample: true),
                  child: const Text('Örnek Notla Başla'),
                ),
                FilledButton(
                  key: const Key('onboarding-start-btn'),
                  onPressed: () => _finish(withSample: false),
                  child: const Text('Çalışmaya Başla'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
