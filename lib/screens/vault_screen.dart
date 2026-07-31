import 'package:flutter/material.dart';

import '../models/document_item.dart';
import '../services/document_service.dart';
import '../services/reminder_service.dart';
import '../services/settings_service.dart';
import '../services/task_service.dart';

/// In-app "folders" — reminders, tasks, bills, prescriptions, other docs.
class VaultScreen extends StatelessWidget {
  const VaultScreen({
    super.key,
    required this.reminders,
    required this.tasks,
    required this.documents,
    required this.settings,
    this.initialFolder,
  });

  final ReminderService reminders;
  final TaskService tasks;
  final DocumentService documents;
  final SettingsService settings;

  /// Optional: open a specific folder tab index.
  final int? initialFolder;

  @override
  Widget build(BuildContext context) {
    final ru = settings.isRu;
    final rems = reminders.open;
    final openTasks = tasks.open;
    final bills =
        documents.all.where((d) => d.kind == DocumentKind.bill).toList();
    final rx = documents.all
        .where((d) => d.kind == DocumentKind.prescription)
        .toList();
    final other =
        documents.all.where((d) => d.kind == DocumentKind.other).toList();

    final tabs = <_FolderTab>[
      _FolderTab(
        icon: Icons.alarm_rounded,
        label: ru ? 'Напоминания' : 'Reminders',
        count: rems.length,
        empty: ru ? 'Папка пуста. Скажите: «запиши в напоминания …»' : 'Empty. Say: "remind me …"',
        builder: (ctx) => ListView(
          children: rems
              .map(
                (r) => ListTile(
                  leading: Icon(
                    r.isMedicine
                        ? Icons.medication_rounded
                        : Icons.notifications_active_outlined,
                  ),
                  title: Text(r.title),
                  subtitle: Text(
                    [
                      if (r.timeLabel != null) r.timeLabel!,
                      r.forWhom,
                    ].join(' · '),
                  ),
                ),
              )
              .toList(),
        ),
      ),
      _FolderTab(
        icon: Icons.checklist_rounded,
        label: ru ? 'Задачи' : 'Tasks',
        count: openTasks.length,
        empty: ru ? 'Нет задач' : 'No tasks',
        builder: (ctx) => ListView(
          children: openTasks
              .map(
                (t) => ListTile(
                  leading: const Icon(Icons.task_alt_rounded),
                  title: Text(t.title),
                  subtitle: Text(
                    t.dueDate != null
                        ? '${t.assignee} · ${t.dueDate!.day}.${t.dueDate!.month}'
                        : t.assignee,
                  ),
                ),
              )
              .toList(),
        ),
      ),
      _FolderTab(
        icon: Icons.receipt_long_rounded,
        label: ru ? 'Счета' : 'Bills',
        count: bills.length,
        empty: ru ? 'Нет счетов. Скажите «скан документа»' : 'No bills. Say "scan document"',
        builder: (ctx) => _docList(bills, ru),
      ),
      _FolderTab(
        icon: Icons.medical_information_outlined,
        label: ru ? 'Рецепты' : 'Rx',
        count: rx.length,
        empty: ru ? 'Нет рецептов' : 'No prescriptions',
        builder: (ctx) => _docList(rx, ru),
      ),
      _FolderTab(
        icon: Icons.folder_open_rounded,
        label: ru ? 'Документы' : 'Docs',
        count: other.length,
        empty: ru ? 'Нет прочих документов' : 'No other documents',
        builder: (ctx) => _docList(other, ru),
      ),
    ];

    return DefaultTabController(
      length: tabs.length,
      initialIndex: (initialFolder ?? 0).clamp(0, tabs.length - 1),
      child: Scaffold(
        appBar: AppBar(
          title: Text(ru ? 'Папки CareAgent' : 'CareAgent folders'),
          bottom: TabBar(
            isScrollable: true,
            tabs: [
              for (final t in tabs)
                Tab(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(t.icon, size: 18),
                      const SizedBox(width: 6),
                      Text('${t.label} (${t.count})'),
                    ],
                  ),
                ),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            for (final t in tabs)
              t.count == 0
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          t.empty,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 16,
                            color: Colors.black.withValues(alpha: 0.45),
                          ),
                        ),
                      ),
                    )
                  : t.builder(context),
          ],
        ),
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Text(
              ru
                  ? 'Голос: «открой папки», «покажи напоминания», «скан документа». '
                      'Сканы счетов/рецептов раскладываются сами.'
                  : 'Voice: "open folders", "show reminders", "scan document". '
                      'Bills/Rx scans auto-file.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12,
                color: Colors.black.withValues(alpha: 0.5),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _docList(List docs, bool ru) {
    return ListView(
      children: [
        for (final d in docs)
          ListTile(
            leading: const Icon(Icons.description_outlined),
            title: Text((d as DocumentItem).title),
            subtitle: Text(
              d.summary.isNotEmpty
                  ? d.summary
                  : d.kindLabel(ru),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
      ],
    );
  }
}

class _FolderTab {
  const _FolderTab({
    required this.icon,
    required this.label,
    required this.count,
    required this.empty,
    required this.builder,
  });

  final IconData icon;
  final String label;
  final int count;
  final String empty;
  final Widget Function(BuildContext) builder;
}
