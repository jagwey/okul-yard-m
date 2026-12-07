// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../models/studysync_models.dart';
import '../theme/app_theme.dart';

class ExamStudioScreen extends StatefulWidget {
  const ExamStudioScreen({
    super.key,
    required this.courseName,
    required this.questions,
    required this.podcastPreviewScript,
  });

  final String courseName;
  final List<MockExamQuestion> questions;
  final String podcastPreviewScript;

  @override
  State<ExamStudioScreen> createState() => _ExamStudioScreenState();
}

class _ExamStudioScreenState extends State<ExamStudioScreen> {
  final Map<String, TextEditingController> _controllers =
      <String, TextEditingController>{};
  int? _score;
  int? _maxScore;
  String? _errorBadge;

  @override
  void dispose() {
    for (final TextEditingController ctrl in _controllers.values) {
      ctrl.dispose();
    }
    super.dispose();
  }

  TextEditingController _controllerFor(String questionId) {
    return _controllers.putIfAbsent(
      questionId,
      () => TextEditingController(),
    );
  }

  void _gradeLocalMock() {
    var earned = 0;
    var total = 0;
    var hadMistake = false;

    for (final MockExamQuestion q in widget.questions) {
      total += q.points;
      final ans = _controllerFor(q.questionId).text.trim().toLowerCase();
      if (ans.isNotEmpty &&
          ans.contains(q.expectedAnswer.trim().toLowerCase())) {
        earned += q.points;
      } else if (ans.isNotEmpty) {
        earned += (q.points / 2).floor();
        hadMistake = true;
      } else {
        hadMistake = true;
      }
    }

    setState(() {
      _score = earned;
      _maxScore = total;
      _errorBadge = !hadMistake
          ? 'dogru'
          : (earned > total / 2 ? 'islem_hatasi' : 'kavram_hatasi');
    });
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: <Widget>[
        Card(
          child: ListTile(
            leading: const Icon(
              Icons.podcasts,
              color: StudySyncTheme.formulaBlue,
            ),
            title: Text('${widget.courseName} — 3 Dk Sesli Özet (Podcast)'),
            subtitle: Text(widget.podcastPreviewScript),
          ),
        ),
        const SizedBox(height: 16),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: <Widget>[
            Text(
              'Vize / Final Karma Deneme Sınavı',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            if (_score != null && _maxScore != null)
              Chip(
                label: Text('Puan: $_score / $_maxScore ($_errorBadge)'),
              ),
          ],
        ),
        const SizedBox(height: 8),
        ...widget.questions.map(
          (MockExamQuestion q) => Card(
            margin: const EdgeInsets.only(bottom: 12),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: <Widget>[
                      Text(
                        '${q.topic} (${q.points} puan)',
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      Chip(label: Text(q.sourceTag)),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(q.prompt),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _controllerFor(q.questionId),
                    decoration: const InputDecoration(
                      border: OutlineInputBorder(),
                      labelText: 'Cevabınız veya matematik ifadesi',
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        FilledButton.icon(
          onPressed: _gradeLocalMock,
          icon: const Icon(Icons.grading),
          label: const Text('Rubrik ile Notlandır'),
        ),
      ],
    );
  }
}
