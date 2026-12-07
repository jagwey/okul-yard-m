// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../models/studysync_models.dart';

class LmsAndDeadlinesScreen extends StatelessWidget {
  const LmsAndDeadlinesScreen({
    super.key,
    required this.universities,
    required this.selectedUniversity,
    required this.announcements,
    required this.deadlines,
    required this.onSelectUniversity,
    required this.onOpenWebViewLogin,
  });

  final List<UniversityConfig> universities;
  final UniversityConfig selectedUniversity;
  final List<LmsAnnouncement> announcements;
  final List<LmsDeadline> deadlines;
  final ValueChanged<UniversityConfig> onSelectUniversity;
  final VoidCallback onOpenWebViewLogin;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: <Widget>[
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  'Üniversite LMS Yapılandırması (Zero-Trust)',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: selectedUniversity.universityId,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    border: OutlineInputBorder(),
                    labelText: 'Üniversite Seçin',
                  ),
                  items: universities
                      .map(
                        (UniversityConfig u) => DropdownMenuItem<String>(
                          value: u.universityId,
                          child: Text(
                            u.universityName,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      )
                      .toList(),
                  onChanged: (String? id) {
                    if (id == null) return;
                    final matched = universities.firstWhere(
                      (UniversityConfig u) => u.universityId == id,
                    );
                    onSelectUniversity(matched);
                  },
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: onOpenWebViewLogin,
                  icon: const Icon(Icons.login),
                  label: const Text('In-App WebView ile Giriş / Çerez Al'),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        Text(
          'Yaklaşan Teslimler & Sınavlar',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        if (deadlines.isEmpty)
          const Card(
            child: ListTile(title: Text('Yaklaşan teslim tarihi bulunmuyor.')),
          )
        else
          ...deadlines.map(
            (LmsDeadline dl) {
              final remainingDays =
                  dl.dueAt.difference(DateTime.now().toUtc()).inDays;
              return Card(
                child: ListTile(
                  leading: const Icon(Icons.event_available),
                  title: Text('[${dl.kind.toUpperCase()}] ${dl.title}'),
                  subtitle: Text(dl.course),
                  trailing: Chip(
                    label: Text(
                      remainingDays >= 0 ? '$remainingDays gün' : 'Geçti',
                    ),
                  ),
                ),
              );
            },
          ),
        const SizedBox(height: 16),
        Text(
          'Son 48 Saat LMS Duyuruları',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        ...announcements.map(
          (LmsAnnouncement ann) => Card(
            child: ListTile(
              leading: const Icon(Icons.campaign),
              title: Text(ann.title),
              subtitle: Text('${ann.course} — ${ann.body}'),
            ),
          ),
        ),
      ],
    );
  }
}
