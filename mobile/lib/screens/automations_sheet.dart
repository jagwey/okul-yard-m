import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../models/studysync_models.dart';
import '../services/local_workspace_store.dart';
import '../services/note_automation_service.dart';
import '../services/share_and_saf_bridge.dart';
import '../theme/app_theme.dart';
import '../widgets/editorial_components.dart';

class AutomationsSheet extends StatefulWidget {
  const AutomationsSheet({
    super.key,
    required this.store,
    required this.bridge,
    required this.runner,
    required this.onWorkspaceUpdated,
  });

  final LocalWorkspaceStore store;
  final ShareAndSafBridge bridge;
  final NoteAutomationRunner runner;
  final ValueChanged<AutomationRunResult?> onWorkspaceUpdated;

  static Future<void> show(
    BuildContext context, {
    required LocalWorkspaceStore store,
    required ShareAndSafBridge bridge,
    required NoteAutomationRunner runner,
    required ValueChanged<AutomationRunResult?> onWorkspaceUpdated,
  }) {
    return showDialog<void>(
      context: context,
      builder: (BuildContext ctx) => Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 700, maxHeight: 720),
          child: AutomationsSheet(
            store: store,
            bridge: bridge,
            runner: runner,
            onWorkspaceUpdated: onWorkspaceUpdated,
          ),
        ),
      ),
    );
  }

  @override
  State<AutomationsSheet> createState() => _AutomationsSheetState();
}

class _AutomationsSheetState extends State<AutomationsSheet> {
  final TextEditingController _commandCtrl = TextEditingController();
  final TextEditingController _keywordCtrl = TextEditingController();
  final TextEditingController _nameCtrl = TextEditingController();
  final TextEditingController _driveFolderCtrl =
      TextEditingController(text: 'GoodNotes');

  bool _showManualForm = false;
  AutomationSource _source = AutomationSource.safFolder;
  AutomationAction _action = AutomationAction.importOnly;
  int _hour = 21;
  int _minute = 0;
  final Set<int> _weekdays = <int>{1, 2, 3, 4, 5, 6, 7};

  bool _busy = false;
  bool _canScheduleExactAlarms = true;
  String? _statusMessage;
  bool _statusIsError = false;

  @override
  void initState() {
    super.initState();
    unawaited(_initPermissions());
  }

  Future<void> _initPermissions() async {
    await widget.bridge.requestNotificationPermission();
    final exact = await widget.bridge.canScheduleExactAlarms();
    if (!mounted) return;
    setState(() {
      _canScheduleExactAlarms = exact;
    });
  }

  @override
  void dispose() {
    _commandCtrl.dispose();
    _keywordCtrl.dispose();
    _nameCtrl.dispose();
    _driveFolderCtrl.dispose();
    super.dispose();
  }

  Future<void> _syncAndNotify([AutomationRunResult? runResult]) async {
    await widget.bridge.syncNativeAutomations(widget.store.automations);
    widget.onWorkspaceUpdated(runResult);
    if (mounted) setState(() {});
  }

  Future<void> _addFromCommand() async {
    final text = _commandCtrl.text.trim();
    if (text.isEmpty) {
      setState(() {
        _statusIsError = true;
        _statusMessage =
            'Örn: "Her gün 21:00\'de Goodnotes\'tan Soyut notlarını al"';
      });
      return;
    }

    final rule = AutomationCommandParser.parse(text);
    await widget.store.upsertAutomation(rule);
    await _syncAndNotify();
    _commandCtrl.clear();
    if (mounted) {
      setState(() {
        _statusIsError = false;
        _statusMessage =
            '${rule.name} (${rule.scheduleLabel}) otomasyonu kaydedildi.';
      });
    }
    await widget.bridge.requestNotificationPermission();
    final exact = await widget.bridge.canScheduleExactAlarms();
    if (mounted) {
      setState(() {
        _canScheduleExactAlarms = exact;
      });
    }
  }

  Future<void> _addManualRule() async {
    final kw = _keywordCtrl.text.trim();
    final name = _nameCtrl.text.trim().isNotEmpty
        ? _nameCtrl.text.trim()
        : (kw.isNotEmpty ? '$kw Notları' : 'Goodnotes Otomatik Tarama');

    final days = _weekdays.isEmpty
        ? const <int>[1, 2, 3, 4, 5, 6, 7]
        : (_weekdays.toList()..sort());

    final rule = NoteAutomationRule(
      id: 'auto-${DateTime.now().millisecondsSinceEpoch}',
      name: name,
      keywordFilter: kw,
      source: _source,
      driveFolderName: _driveFolderCtrl.text.trim().isNotEmpty
          ? _driveFolderCtrl.text.trim()
          : 'GoodNotes',
      hour: _hour,
      minute: _minute,
      weekdays: days,
      action: _action,
      enabled: true,
    );

    await widget.store.upsertAutomation(rule);
    await _syncAndNotify();
    _keywordCtrl.clear();
    _nameCtrl.clear();
    if (mounted) {
      setState(() {
        _showManualForm = false;
        _statusIsError = false;
        _statusMessage = '${rule.name} (${rule.scheduleLabel}) eklendi.';
      });
    }
    await widget.bridge.requestNotificationPermission();
    final exact = await widget.bridge.canScheduleExactAlarms();
    if (mounted) {
      setState(() {
        _canScheduleExactAlarms = exact;
      });
    }
  }

  Future<void> _runRuleNow(NoteAutomationRule rule) async {
    setState(() {
      _busy = true;
      _statusMessage = null;
      _statusIsError = false;
    });
    try {
      final res = await widget.runner.runRule(rule);
      await _syncAndNotify(res);
      if (mounted) {
        setState(() {
          _statusIsError = false;
          _statusMessage = res.summary;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _statusIsError = true;
          _statusMessage = 'Otomasyon çalıştırılamadı: $e';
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

  Future<void> _pickTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: _hour, minute: _minute),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _hour = picked.hour;
      _minute = picked.minute;
    });
  }

  @override
  Widget build(BuildContext context) {
    final ed = StudySyncTheme.colorsOf(context);
    final rules = widget.store.automations;
    const dayLabels = <int, String>{
      1: 'Pzt',
      2: 'Sal',
      3: 'Çar',
      4: 'Per',
      5: 'Cum',
      6: 'Cmt',
      7: 'Paz',
    };

    return Container(
      color: ed.canvas,
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SectionKicker(
            title: 'Zamanlanmış Goodnotes / Not Otomasyonu',
            trailing: IconButton(
              tooltip: 'Kapat',
              onPressed: () => Navigator.of(context).pop(),
              icon: Icon(Icons.close, size: 18, color: ed.inkMuted),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            'Belirlediğin saatte cihaz klasöründen (SAF) veya Google Drive GoodNotes yedeğinden yalnızca seçtiğin dersin notlarını otomatik toplar.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          if (!_canScheduleExactAlarms) ...<Widget>[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: ed.surface,
                borderRadius: BorderRadius.circular(8),
                border: Border(
                  left: BorderSide(color: ed.amberMark, width: 3),
                ),
              ),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      'Tam saatinde arka plan taraması için tam alarm izni gerekiyor.',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(
                    key: const Key('exact-alarm-settings-btn'),
                    onPressed: () async {
                      await widget.bridge.openExactAlarmSettings();
                      final exact =
                          await widget.bridge.canScheduleExactAlarms();
                      if (mounted) {
                        setState(() {
                          _canScheduleExactAlarms = exact;
                        });
                      }
                    },
                    child: const Text('Tam Alarm İzni'),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 14),
          Row(
            children: <Widget>[
              Expanded(
                child: TextField(
                  key: const Key('automation-command-field'),
                  controller: _commandCtrl,
                  onSubmitted: (_) => _addFromCommand(),
                  decoration: InputDecoration(
                    isDense: true,
                    hintText:
                        "Örn: Her gün 21:00'de Goodnotes'tan Soyut notlarını al",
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
              const SizedBox(width: 8),
              FilledButton(
                key: const Key('automation-command-add-btn'),
                onPressed: _busy ? null : _addFromCommand,
                child: const Text('Kural Ekle'),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () {
                setState(() {
                  _showManualForm = !_showManualForm;
                });
              },
              icon: Icon(
                _showManualForm ? Icons.expand_less : Icons.tune,
                size: 16,
              ),
              label: Text(
                _showManualForm
                    ? 'Ayrıntılı Kural Formunu Gizle'
                    : 'Manuel Saat / Gün / Kaynak Seç',
              ),
            ),
          ),
          if (_showManualForm) ...<Widget>[
            Container(
              padding: const EdgeInsets.all(14),
              margin: const EdgeInsets.only(bottom: 12),
              decoration: BoxDecoration(
                color: ed.surface,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: ed.hairline),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: TextField(
                          controller: _keywordCtrl,
                          decoration: const InputDecoration(
                            isDense: true,
                            labelText: 'Ders / Dosya Filtresi (Örn: Soyut)',
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      OutlinedButton.icon(
                        onPressed: _pickTime,
                        icon: const Icon(Icons.schedule, size: 16),
                        label: Text(
                          '${_hour.toString().padLeft(2, '0')}:${_minute.toString().padLeft(2, '0')}',
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: dayLabels.entries.map((MapEntry<int, String> e) {
                      final active = _weekdays.contains(e.key);
                      return FilterChip(
                        label: Text(e.value),
                        selected: active,
                        onSelected: (bool v) {
                          setState(() {
                            if (v) {
                              _weekdays.add(e.key);
                            } else {
                              _weekdays.remove(e.key);
                            }
                          });
                        },
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: DropdownButtonFormField<AutomationSource>(
                          initialValue: _source,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            isDense: true,
                            labelText: 'Kaynak',
                          ),
                          items: AutomationSource.values
                              .map(
                                (AutomationSource s) =>
                                    DropdownMenuItem<AutomationSource>(
                                  value: s,
                                  child: Text(s.turkishLabel),
                                ),
                              )
                              .toList(),
                          onChanged: (AutomationSource? val) {
                            if (val == null) return;
                            setState(() {
                              _source = val;
                            });
                          },
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: DropdownButtonFormField<AutomationAction>(
                          initialValue: _action,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            isDense: true,
                            labelText: 'Alındıktan Sonra',
                          ),
                          items: AutomationAction.values
                              .map(
                                (AutomationAction a) =>
                                    DropdownMenuItem<AutomationAction>(
                                  value: a,
                                  child: Text(a.turkishLabel),
                                ),
                              )
                              .toList(),
                          onChanged: (AutomationAction? val) {
                            if (val == null) return;
                            setState(() {
                              _action = val;
                            });
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Align(
                    alignment: Alignment.centerRight,
                    child: FilledButton(
                      onPressed: _busy ? null : _addManualRule,
                      child: const Text('Manuel Kuralı Kaydet'),
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (_busy) ...<Widget>[
            LinearProgressIndicator(
              minHeight: 2,
              color: ed.accent,
              backgroundColor: ed.hairline,
            ),
            const SizedBox(height: 8),
          ],
          if (_statusMessage != null) ...<Widget>[
            Container(
              width: double.infinity,
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: ed.surface,
                borderRadius: BorderRadius.circular(8),
                border: Border(
                  left: BorderSide(
                    color: _statusIsError ? ed.redMark : ed.greenMark,
                    width: 3,
                  ),
                ),
              ),
              child: Text(
                _statusMessage!,
                style: Theme.of(context)
                    .textTheme
                    .bodySmall
                    ?.copyWith(color: ed.ink),
              ),
            ),
          ],
          Expanded(
            child: rules.isEmpty
                ? Center(
                    child: Text(
                      'Henüz otomasyon kuralı yok. Yukarıya "Her gün 21:00\'de Soyut notlarını al" yazabilirsin.',
                      style: Theme.of(context).textTheme.bodySmall,
                      textAlign: TextAlign.center,
                    ),
                  )
                : ListView.separated(
                    itemCount: rules.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 10),
                    itemBuilder: (BuildContext context, int i) {
                      final r = rules[i];
                      return Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: ed.surface,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: ed.hairline),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Row(
                              children: <Widget>[
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: <Widget>[
                                      Text(
                                        r.name,
                                        style: Theme.of(context)
                                            .textTheme
                                            .titleMedium,
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        '${r.scheduleLabel} · ${r.source.turkishLabel} · '
                                        'Filtre: ${r.keywordFilter.isEmpty ? 'Tümü' : r.keywordFilter}',
                                        style: Theme.of(context)
                                            .textTheme
                                            .bodySmall,
                                      ),
                                    ],
                                  ),
                                ),
                                Switch(
                                  value: r.enabled,
                                  onChanged: _busy
                                      ? null
                                      : (_) async {
                                          await widget.store
                                              .toggleAutomation(r.id);
                                          await _syncAndNotify();
                                        },
                                ),
                              ],
                            ),
                            if (r.lastRunSummary != null) ...<Widget>[
                              const SizedBox(height: 6),
                              Text(
                                'Son çalışma: ${r.lastRunSummary} (Toplam: ${r.importedCount})',
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ],
                            const SizedBox(height: 10),
                            Row(
                              children: <Widget>[
                                OutlinedButton.icon(
                                  key: Key('run-automation-$i'),
                                  onPressed:
                                      _busy ? null : () => _runRuleNow(r),
                                  icon: const Icon(
                                    Icons.play_arrow_outlined,
                                    size: 16,
                                  ),
                                  label: const Text('Şimdi Çalıştır'),
                                ),
                                const Spacer(),
                                IconButton(
                                  tooltip: 'Kuralı Sil',
                                  onPressed: _busy
                                      ? null
                                      : () async {
                                          await widget.store
                                              .deleteAutomation(r.id);
                                          await _syncAndNotify();
                                        },
                                  icon: Icon(
                                    Icons.delete_outline,
                                    size: 18,
                                    color: ed.inkMuted,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
          const SizedBox(height: 8),
          Text(
            'İpucu: Goodnotes dışa aktarmalarını tablette bir klasöre kaydedip "Klasör Tara" ile seçebilir veya Ayarlar\'dan Google Drive Auto-Backup bağlayabilirsiniz.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}
