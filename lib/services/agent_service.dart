import 'dart:async';

import 'document_service.dart';
import 'family_cloud_service.dart';
import 'grok_service.dart';
import 'health_service.dart';
import 'location_service.dart';
import 'memory_service.dart';
import 'payment_service.dart';
import 'reminder_service.dart';
import 'safety_service.dart';
import 'settings_service.dart';
import 'sos_service.dart';
import 'task_service.dart';
import 'wearable_service.dart';

enum AgentAction {
  none,
  showTasks,
  showDocuments,
  showReminders,
  showCard,
  pickDocument,
  sos,
  showCaregiver,
  showHealth,
  /// Unified in-app folders (reminders, tasks, bills, rx, docs).
  showVault,
}

/// CareAgent brain: Grok (xAI) for all dialogue + local tools/fallback.
class AgentService {
  AgentService({
    required this.memory,
    required this.tasks,
    required this.documents,
    required this.reminders,
    required this.payments,
    required this.settings,
    required this.health,
    required this.safety,
    this.location,
    this.wearable,
    this.familyCloud,
    GrokService? grok,
    SosService? sos,
  })  : grok = grok ?? GrokService(),
        sos = sos ?? SosService(safety);

  final MemoryService memory;
  final TaskService tasks;
  final DocumentService documents;
  final ReminderService reminders;
  final PaymentService payments;
  final SettingsService settings;
  final HealthService health;
  final SafetyService safety;
  final LocationService? location;
  final WearableService? wearable;
  final FamilyCloudService? familyCloud;
  final GrokService grok;
  final SosService sos;

  /// Last Grok failure detail (for UI).
  String? lastGrokError;

  AgentLocale detectLocale(String input) {
    final hasCyrillic =
        RegExp(r'[а-яё]', caseSensitive: false).hasMatch(input.toLowerCase());
    return hasCyrillic ? AgentLocale.ru : AgentLocale.en;
  }

  Future<AgentReply> reply(String input) async {
    final text = input.trim();
    if (text.isEmpty) {
      return AgentReply(
        locale: AgentLocale.ru,
        spoken: 'Я вас не расслышал. Повторите, пожалуйста.',
      );
    }

    await memory.onUserMessage(text);
    await safety.touchActivity();

    final locale = detectLocale(text);
    final lower = text.toLowerCase();
    final ru = locale == AgentLocale.ru;

    // Scam warning (voice/text) — always check early
    final scam = safety.detectScam(text, ru: ru);
    if (scam != null) {
      await safety.addAlert(
        type: 'scam',
        messageRu: 'Предупреждение о мошенничестве',
        messageEn: 'Scam warning',
        severity: 'warn',
      );
    }
    final short = memory.tonePreference == 'short' || memory.isBusy;
    final formal = memory.tonePreference == 'formal';
    final name = memory.userName;
    final greet = name != null ? ', $name' : '';
    final emoji = memory.likesEmoji;

    Future<AgentReply> finish(
      String spoken, {
      AgentAction action = AgentAction.none,
      bool isSos = false,
      String? intent,
      bool usedAi = false,
    }) async {
      if (intent != null) await memory.noteCommand(intent);
      final styled = _style(
        spoken,
        short: short,
        formal: formal,
        emoji: emoji,
        ru: ru,
      );
      await memory.onAgentMessage(styled);
      return AgentReply(
        locale: locale,
        spoken: styled,
        action: action,
        isSos: isSos,
        usedAi: usedAi,
      );
    }

    // ——— SOS: local, immediate ———
    if (_any(lower, const [
          'sos',
          'emergency',
          'опасность',
          'тревога',
          'мне нужна помощь',
          'нужна помощь',
          'вызови помощь',
          'i need help',
          'need help',
        ]) ||
        lower == 'помощь' ||
        lower == 'help') {
      final result = await sos.trigger(ru: ru);
      return finish(
        scam != null ? '$scam\n\n${result.spoken}' : result.spoken,
        isSos: true,
        action: AgentAction.sos,
        intent: 'sos',
      );
    }

    // If only scam warning without SOS intent — still speak the warning
    if (scam != null &&
        _any(lower, const [
          'перевод',
          'переведите',
          'деньги',
          'код',
          'выигрыш',
          'transfer',
          'money',
          'won',
        ])) {
      return finish(scam, intent: 'scam_warn');
    }

    // ——— Med confirmation (stops nagging + notifies family) ———
    if (_any(lower, const [
      'принял',
      'приняла',
      'выпил',
      'выпила',
      'лекарство принято',
      'таблетки принял',
      'таблетки приняла',
      'took it',
      'i took',
      'done med',
      'medicine taken',
    ])) {
      final pendingId = health.pendingReminderId;
      final name = health.pendingMedConfirm ??
          (memory.medications.isNotEmpty
              ? memory.medications.first['name'] ?? 'лекарство'
              : (ru ? 'лекарство' : 'medicine'));
      await health.logMedication(name: name, taken: true);
      final ack = await reminders.acknowledgeMedicine(pendingId ?? name);
      await health.clearPendingMed();
      await safety.addAlert(
        type: 'med_taken',
        messageRu: 'Лекарство принято: $name',
        messageEn: 'Medication taken: $name',
        severity: 'info',
      );
      await familyCloud?.publishAlert(
        type: 'med_taken',
        messageRu: 'Лекарство принято: $name',
        messageEn: 'Medication taken: $name',
        severity: 'info',
      );
      unawaited(familyCloud?.pushLocal());
      final next = ack?.scheduledAt;
      final nextLine = next == null
          ? ''
          : (ru
              ? ' Следующее напоминание: ${next.hour.toString().padLeft(2, '0')}:${next.minute.toString().padLeft(2, '0')} завтра/по расписанию.'
              : ' Next reminder: ${next.hour.toString().padLeft(2, '0')}:${next.minute.toString().padLeft(2, '0')}.');
      return finish(
        ru
            ? 'Хорошо, «$name» принято. Семье отправил отметку. Напоминания об этом приёме остановил.$nextLine '
                'Если станет хуже — скажите или к врачу.'
            : 'Got it — "$name" taken. Family notified. Stopped nagging for this dose.$nextLine '
                'If you feel worse, tell me or see a doctor.',
        intent: 'med_taken',
      );
    }
    if (_any(lower, const [
      'не сейчас',
      'потом',
      'не принял',
      'не приняла',
      'not now',
      'later',
      'skip',
    ])) {
      final name = health.pendingMedConfirm ?? (ru ? 'лекарство' : 'medicine');
      String? reason;
      final why = RegExp(
        r'(потому что|из-за|because|reason)\s+(.+)$',
        caseSensitive: false,
      ).firstMatch(text);
      if (why != null) reason = why.group(2);
      await health.logMedication(name: name, taken: false, reason: reason);
      // Keep nagging — do NOT clear pending or acknowledge.
      await safety.addAlert(
        type: 'med_skipped',
        messageRu: 'Пока не принято: $name — напомню снова',
        messageEn: 'Not taken yet: $name — will remind again',
        severity: 'warn',
      );
      await familyCloud?.publishAlert(
        type: 'med_skipped',
        messageRu: 'Пока не принято: $name',
        messageEn: 'Not taken yet: $name',
        severity: 'warn',
      );
      return finish(
        ru
            ? 'Понял, «$name» пока не принято${reason != null ? ' ($reason)' : ''}. '
                'Буду напоминать каждые несколько минут, пока не скажете «принял» или «отключи напоминание».'
            : 'Understood, "$name" not taken yet${reason != null ? ' ($reason)' : ''}. '
                'I will keep reminding until you say "I took it" or "stop reminder".',
        intent: 'med_skipped',
      );
    }

    // ——— Delete / disable reminders (voice) ———
    if (_any(lower, const [
          'отключи напоминание',
          'отключить напоминание',
          'выключи напоминание',
          'убери напоминание',
          'удали напоминание',
          'удалить напоминание',
          'сотри напоминание',
          'отмени напоминание',
          'стоп напоминание',
          'не напоминай про',
          'удали все напоминания',
          'отключи все напоминания',
          'disable reminder',
          'stop this reminder',
          'cancel reminder',
          'delete reminder',
          'remove reminder',
          'turn off reminder',
        ]) ||
        (RegExp(r'удал\w*|отключ\w*|выключ\w*|убери|сотри|отмени',
                    caseSensitive: false)
                .hasMatch(lower) &&
            RegExp(r'напомин', caseSensitive: false).hasMatch(lower))) {
      if (RegExp(r'все\s+напомин|all\s+remind', caseSensitive: false)
          .hasMatch(lower)) {
        final n = await reminders.removeAllActive();
        await health.clearPendingMed();
        unawaited(familyCloud?.pushLocal());
        return finish(
          ru
              ? (n > 0
                  ? 'Удалил все напоминания ($n).'
                  : 'Активных напоминаний не было.')
              : (n > 0
                  ? 'Deleted all reminders ($n).'
                  : 'No active reminders.'),
          action: AgentAction.showReminders,
          intent: 'reminder_delete_all',
        );
      }
      final pendingId = health.pendingReminderId;
      int n = 0;
      if (pendingId != null) {
        await reminders.remove(pendingId);
        n = 1;
        await health.clearPendingMed();
      } else {
        var q = text
            .replaceAll(
              RegExp(
                r'отключ\w*\s+напоминани\w*|выключ\w*\s+напоминани\w*|'
                r'удал\w*\s+напоминани\w*|убери\s+напоминани\w*|'
                r'сотри\s+напоминани\w*|отмени\s+напоминани\w*|'
                r'не\s+напоминай\s+про|disable\s+reminder|stop\s+this\s+reminder|'
                r'cancel\s+reminder|delete\s+reminder|remove\s+reminder',
                caseSensitive: false,
              ),
              '',
            )
            .trim();
        if (q.isEmpty && health.pendingMedConfirm != null) {
          q = health.pendingMedConfirm!;
        }
        n = await reminders.disableMatching(q);
        if (n == 0 && q.isEmpty && reminders.open.isNotEmpty) {
          // «удали напоминание» without title → last active
          final last = reminders.open.first;
          await reminders.remove(last.id);
          n = 1;
        }
        await health.clearPendingMed();
      }
      unawaited(familyCloud?.pushLocal());
      return finish(
        ru
            ? (n > 0
                ? 'Удалил напоминание ($n). Скажите «напомни …», если нужно снова.'
                : 'Не нашёл такое напоминание. Скажите: «удали напоминание про …» или «удали все напоминания».')
            : (n > 0
                ? 'Deleted reminder ($n). Say "remind me …" anytime.'
                : 'No matching reminder. Try "delete reminder about …".'),
        action: AgentAction.showReminders,
        intent: 'reminder_disable',
      );
    }

    // ——— Privacy / stop nudging ———
    if (_any(lower, const [
      'хватит напоминать',
      'не напоминай',
      'не отправляй уведомления',
      'stop reminding',
      'no notifications',
      'stop notifications',
    ])) {
      // If about a specific med — disable matching, else global privacy
      if (health.pendingMedConfirm != null || health.pendingReminderId != null) {
        final id = health.pendingReminderId;
        if (id != null) await reminders.disable(id);
        await health.clearPendingMed();
        return finish(
          ru
              ? 'Остановил текущее напоминание о лекарстве.'
              : 'Stopped the current medicine reminder.',
          intent: 'reminder_disable',
        );
      }
      await safety.setNotificationsAllowed(false);
      await safety.setInterventionLevel('minimal');
      return finish(
        ru
            ? 'Хорошо. Меньше напоминаний, уведомления ухаживающему ограничены. '
                'Скажите «напоминай снова», когда захотите.'
            : 'Alright. Fewer reminders and limited caregiver notices. '
                'Say "remind me again" anytime.',
        intent: 'privacy_stop',
      );
    }
    if (_any(lower, const [
      'напоминай снова',
      'напоминай как раньше',
      'remind me again',
    ])) {
      await safety.setNotificationsAllowed(true);
      await safety.setInterventionLevel('normal');
      return finish(
        ru ? 'Хорошо, снова буду мягко напоминать.' : 'Okay, I will gently remind again.',
        intent: 'privacy_resume',
      );
    }

    // ——— Orientation (cognitive support) ———
    if (_any(lower, const [
      'какой сегодня день',
      'какое сегодня число',
      'где я',
      'который день',
      'what day is it',
      'what date',
      'where am i',
    ])) {
      final now = DateTime.now();
      final days = ru
          ? const [
              'понедельник',
              'вторник',
              'среда',
              'четверг',
              'пятница',
              'суббота',
              'воскресенье',
            ]
          : const [
              'Monday',
              'Tuesday',
              'Wednesday',
              'Thursday',
              'Friday',
              'Saturday',
              'Sunday',
            ];
      final day = days[now.weekday - 1];
      final place = memory.facts['place'] ?? (ru ? 'дома' : 'at home');
      final geo = location?.brief(ru: ru) ?? '';
      final clock =
          '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
      return finish(
        ru
            ? 'Сейчас $clock, $day, ${now.day}.${now.month.toString().padLeft(2, '0')}.${now.year} (ваше местное время). '
                'Вы $place. ${geo.isNotEmpty ? '$geo ' : ''}Я рядом. Чем помочь?'
            : 'It is $clock, $day, ${now.month}/${now.day}/${now.year} (your local time). '
                'You are $place. ${geo.isNotEmpty ? '$geo ' : ''}I am here. How can I help?',
        intent: 'orientation',
      );
    }

    // ——— Grok (xAI): all normal messages go to the API ———
    if (settings.hasApiKey) {
      final ai = await _replyWithGrok(
        text,
        locale: locale,
        finish: finish,
      );
      if (ai != null) return ai;
      // API failed — local rules only (often CORS if proxy not running on web)
      await memory.rememberFact(
        'last_grok_error',
        lastGrokError ?? DateTime.now().toIso8601String(),
      );
    }

    // ——— Family (before generic "как дела") ———
    if (_any(lower, const [
      'как дела в семье',
      'как семья',
      'что с семьёй',
      'что с семьей',
      'семья как',
      'family status',
      'how is the family',
      "how's the family",
    ])) {
      var report = memory.familyStatusReport(ru: ru);
      final open = tasks.open;
      if (open.isNotEmpty) {
        report += ru
            ? '\nОткрытых задач: ${open.length}.'
            : '\nOpen tasks: ${open.length}.';
      }
      final dialog = memory.recentDialogueBrief(n: 3, ru: ru);
      if (dialog.isNotEmpty && !short) {
        report += '\n$dialog';
      }
      return finish(report, action: AgentAction.showTasks, intent: 'family');
    }

    // ——— How are you ———
    if (_any(lower, const ['how are you', 'как дела', 'как ты', 'как вы'])) {
      final n = memory.interactionCount;
      final open = tasks.open.length;
      final hint = memory.frequentHint(ru: ru);
      final ctx = memory.contextBrief(ru: ru);
      final spoken = ru
          ? short
              ? 'Хорошо$greet. Задач: $open.${memory.isBusy ? ' Вы заняты.' : ''}'
              : 'У меня всё хорошо$greet. Мы уже общались $n раз. '
                  'Открытых задач: $open. '
                  '${ctx.isNotEmpty ? 'Помню: $ctx. ' : ''}'
                  '${hint.isNotEmpty ? '$hint ' : ''}'
                  'Чем помочь?'
          : short
              ? 'Good$greet. Tasks: $open.'
              : 'I am well$greet. We have talked $n times. Open tasks: $open. '
                  '${ctx.isNotEmpty ? 'I remember: $ctx. ' : ''}'
                  '${hint.isNotEmpty ? '$hint ' : ''}'
                  'How can I help?';
      return finish(spoken, intent: 'how_are_you');
    }

    // ——— Busy ———
    if (_any(lower, const ['я занят', 'я занята', "i'm busy", 'i am busy']) ||
        lower == 'занят' ||
        lower == 'занята' ||
        lower == 'busy') {
      await memory.setBusy(true);
      return finish(
        ru
            ? 'Понял$greet — вы заняты. Буду отвечать коротко.'
            : 'Understood$greet — you are busy. I will keep answers short.',
        intent: 'busy',
      );
    }
    if (_any(lower, const [
      'я свободен',
      'я свободна',
      "i'm free",
      'i am free',
    ])) {
      await memory.setBusy(false);
      return finish(
        ru
            ? 'Отлично$greet, вы свободны. Могу задачи, лекарства или напоминания.'
            : 'Great$greet. I can help with tasks, meds, or reminders.',
        intent: 'free',
      );
    }

    // ——— Show ALL tasks ———
    if (_any(lower, const [
      'покажи все задачи',
      'все задачи',
      'список задач',
      'show all tasks',
      'all tasks',
      'list tasks',
      'show tasks',
    ])) {
      return finish(
        tasks.formatByMember(ru: ru),
        action: AgentAction.showTasks,
        intent: 'tasks_all',
      );
    }

    // ——— Today ———
    if (_any(lower, const [
      'что сегодня нужно',
      'что нужно сегодня',
      'задачи на сегодня',
      'план на день',
      'what do i need today',
      'today tasks',
      'tasks today',
    ])) {
      var spoken = tasks.formatList(
        tasks.openToday,
        ru: ru,
        header: ru ? 'Сегодня нужно:\n' : 'Needed today:\n',
      );
      if (memory.medications.isNotEmpty) {
        spoken +=
            ru ? '\nНе забудьте лекарства.' : '\nDo not forget medications.';
      }
      if (reminders.open.isNotEmpty) {
        spoken += ru
            ? '\nНапоминаний: ${reminders.open.length}.'
            : '\nReminders: ${reminders.open.length}.';
      }
      // reference previous task talk if any
      final prev = memory.recentUserLines.reversed
          .where((l) => l.toLowerCase().contains('задач'))
          .take(1);
      if (prev.isNotEmpty && !short) {
        spoken += ru
            ? '\nУчитываю, что вы недавно говорили о задачах.'
            : '\nI am taking your recent task talk into account.';
      }
      return finish(
        spoken,
        action: AgentAction.showTasks,
        intent: 'tasks_today',
      );
    }

    // ——— Distribute ———
    if (_any(lower, const [
      'распредели задачу',
      'распределить задачу',
      'распредели задачи',
      'распределить задачи',
      'раздели задачи',
      'assign task',
      'distribute task',
      'distribute tasks',
      'balance tasks',
    ])) {
      final parsed = tasks.parseAddCommand(text);
      if (parsed != null && parsed.title.isNotEmpty) {
        final assignee = parsed.assignee == '__auto__'
            ? memory.pickBalancedAssignee(
                tasks.open.map((e) => e.assignee).toList(),
              )
            : parsed.assignee;
        final task = await tasks.add(title: parsed.title, assignee: assignee);
        await memory.learnPreferredAssignee(assignee);
        return finish(
          ru
              ? 'Распределил$greet: «${task.title}» → ${memory.displayName(task.assignee)}. '
                  'Учёл загрузку семьи.'
              : 'Assigned$greet: "${task.title}" → ${task.assignee}. Balanced.',
          action: AgentAction.showTasks,
          intent: 'distribute',
        );
      }

      final redistributed = await tasks.distribute(
        members: memory.familyMembers,
        pick: memory.pickBalancedAssignee,
      );
      if (redistributed.isEmpty) {
        return finish(
          ru
              ? 'Открытых задач нет. Скажите: «распредели задачу уборка».'
              : 'No open tasks. Say: "distribute task cleaning".',
          intent: 'distribute',
        );
      }
      for (final t in redistributed) {
        await memory.learnPreferredAssignee(t.assignee);
      }
      return finish(
        ru
            ? 'Перераспределил ${redistributed.length} задач:\n${tasks.formatByMember(ru: true)}'
            : 'Redistributed ${redistributed.length} tasks:\n${tasks.formatByMember(ru: false)}',
        action: AgentAction.showTasks,
        intent: 'distribute',
      );
    }

    // ——— Add task ———
    if (_any(lower, const [
      'добавь задачу',
      'добавить задачу',
      'создай задачу',
      'новая задача',
      'add task',
      'create task',
      'new task',
    ])) {
      final parsed = tasks.parseAddCommand(text);
      if (parsed == null) {
        return finish(
          ru
              ? 'Например: «добавь задачу купить хлеб маме».'
              : 'Example: "add task buy bread for mom".',
          intent: 'add_task',
        );
      }
      final assignee = parsed.assignee == '__auto__'
          ? memory.preferredAssignee()
          : parsed.assignee;
      final task = await tasks.add(title: parsed.title, assignee: assignee);
      await memory.learnPreferredAssignee(assignee);
      return finish(
        ru
            ? 'Готово$greet: «${task.title}» — ${memory.displayName(task.assignee)}.'
            : 'Done$greet: "${task.title}" — ${task.assignee}.',
        action: AgentAction.showTasks,
        intent: 'add_task',
      );
    }

    // ——— Reminder (incl. «на 18:00») ———
    if (_any(lower, const [
      'добавь напоминание',
      'добавить напоминание',
      'создай напоминание',
      'напомни',
      'напоминание',
      'add reminder',
      'remind me',
      'reminder',
    ])) {
      final parsed = reminders.parse(text);
      if (parsed == null) {
        return finish(
          ru
              ? 'Например: «напомни в 18:00 принять лекарство» или «добавь напоминание на 9:00 витамины».'
              : 'Example: "remind me at 18:00 to take medicine".',
          intent: 'reminder',
        );
      }
      final scheduled = reminders.resolveLocalSchedule(parsed.time);
      final item = await reminders.add(
        title: parsed.title,
        forWhom: parsed.forWhom,
        timeLabel: parsed.time,
        isMedicine: parsed.medicine,
        scheduledAt: scheduled,
        placeLabel: parsed.place,
        naggingEnabled: true,
        recurringDaily: parsed.medicine,
      );
      if (parsed.medicine) {
        await memory.addMedication(
          name: parsed.title,
          forWhom: parsed.forWhom,
          schedule: parsed.time ?? (ru ? 'по напоминанию' : 'on reminder'),
        );
      }
      final clock = scheduled == null
          ? ''
          : '${scheduled.hour.toString().padLeft(2, '0')}:${scheduled.minute.toString().padLeft(2, '0')}';
      final place = item.placeLabel != null ? ' (${item.placeLabel})' : '';
      final mins = scheduled == null
          ? null
          : scheduled.difference(DateTime.now()).inMinutes;
      final eta = mins == null
          ? ''
          : (mins <= 0
              ? (ru ? ' (сейчас)' : ' (now)')
              : (ru ? ' (через $mins мин)' : ' (in $mins min)'));
      return finish(
        ru
            ? 'Напоминание$greet: «${item.title}»$place'
                '${clock.isNotEmpty ? ' в $clock по местному времени$eta' : ''}'
                ' — ${memory.displayName(item.forWhom)}. '
                'Сработает даже если экран выключен — разрешите уведомления. '
                '${item.isMedicine ? 'Буду повторять, пока не скажете «принял» или «отключи напоминание». ' : ''}'
                'Проверка: «напомни через 1 минуту выпить воду».'
            : 'Reminder$greet: "${item.title}"$place'
                '${clock.isNotEmpty ? ' at $clock local$eta' : ''}'
                ' — ${item.forWhom}. '
                'Works with screen off if notifications are allowed. '
                '${item.isMedicine ? 'I re-remind until "I took it" or "stop reminder". ' : ''}'
                'Test: "remind me in 1 minute to drink water".',
        action: AgentAction.showReminders,
        intent: 'reminder',
      );
    }

    if (_any(lower, const [
      'покажи напоминания',
      'напоминания',
      'show reminders',
      'reminders',
    ])) {
      return finish(
        reminders.formatList(ru: ru),
        action: AgentAction.showReminders,
        intent: 'reminder',
      );
    }

    // ——— Medicine: «лекарство маме», «лекарство витамины маме утром» ———
    if (_any(lower, const [
      'лекарство',
      'лекарства',
      'расписание лекарств',
      'медикаменты',
      'medicine',
      'medications',
      'pills',
    ])) {
      final parsedMed = _parseMedicine(text, ru: ru);
      if (parsedMed != null) {
        await memory.addMedication(
          name: parsedMed.name,
          forWhom: parsedMed.forWhom,
          schedule: parsedMed.schedule,
        );
        // also create reminder if time-like schedule
        if (RegExp(r'\d').hasMatch(parsedMed.schedule) ||
            _any(parsedMed.schedule.toLowerCase(), const [
              'утр',
              'веч',
              'morning',
              'evening',
            ])) {
          await reminders.add(
            title: parsedMed.name,
            forWhom: parsedMed.forWhom,
            timeLabel: parsedMed.schedule,
            isMedicine: true,
            scheduledAt: reminders.resolveLocalSchedule(parsedMed.schedule),
            naggingEnabled: true,
            recurringDaily: true,
          );
        }
        return finish(
          ru
              ? 'Записал лекарство «${parsedMed.name}» для '
                  '${memory.displayName(parsedMed.forWhom)} '
                  '(${parsedMed.schedule}).'
              : 'Saved medicine "${parsedMed.name}" for ${parsedMed.forWhom} '
                  '(${parsedMed.schedule}).',
          intent: 'meds',
        );
      }
      return finish(memory.formatMedications(ru: ru), intent: 'meds');
    }

    // ——— Documents (bills / prescriptions) ———
    if (_any(lower, const [
      'покажи документы',
      'мои документы',
      'документы',
      'счета',
      'рецепты',
      'show documents',
      'documents',
      'bills',
      'prescriptions',
    ])) {
      return finish(
        documents.formatList(ru: ru),
        action: AgentAction.showDocuments,
        intent: 'docs',
      );
    }
    if (_any(lower, const [
      'загрузи документ',
      'загрузи счёт',
      'загрузи счет',
      'загрузи рецепт',
      'добавь документ',
      'фото документа',
      'upload document',
      'upload bill',
      'upload prescription',
      'scan document',
      'scan bill',
    ])) {
      return finish(
        ru
            ? 'Открываю фото. Распознаю счёт или рецепт и сохраню анализ.'
            : 'Opening photo. I will detect bill or prescription and save analysis.',
        action: AgentAction.pickDocument,
        intent: 'docs',
      );
    }

    // ——— Payments / card removed from sellable surface ———
    if (_any(lower, const [
      'виртуальная карта',
      'баланс карты',
      'virtual card',
      'card balance',
      'my card',
      'оплати',
      'оплатить',
      'заплати',
      'pay bill',
    ])) {
      return finish(
        ru
            ? 'Оплата счетов и карта в «Рядом» не подключены — так безопаснее. Я помогаю с SOS, лекарствами, напоминаниями и связью с семьёй.'
            : 'Bill pay and cards are not in Near — safer that way. I help with SOS, meds, reminders, and family.',
        intent: 'card_removed',
      );
    }
    if (false && _any(lower, const [
      'оплати',
      'оплатить',
      'заплати',
      'pay bill',
      'pay',
    ])) {
      // pay amount from speech or latest bill
      final amountMatch = RegExp(
        r'(\d+[\s.,]?\d*)',
      ).firstMatch(lower);
      double? amount = amountMatch != null
          ? double.tryParse(amountMatch.group(1)!.replaceAll(',', '.').replaceAll(' ', ''))
          : null;
      String desc = ru ? 'Оплата' : 'Payment';
      if (amount == null) {
        final bills = documents.all.where((d) => d.kind.name == 'bill' && d.amount != null);
        if (bills.isNotEmpty) {
          final b = bills.first;
          amount = b.amount;
          desc = b.title;
        }
      }
      if (amount == null) {
        return finish(
          ru
              ? 'Укажите сумму: «оплати 500» или загрузите счёт с суммой.'
              : 'Specify amount: "pay 500" or upload a bill with a total.',
          action: AgentAction.showCard,
          intent: 'pay',
        );
      }
      final result = await payments.pay(amount: amount, description: desc);
      return finish(
        result.message(ru),
        action: AgentAction.showCard,
        intent: 'pay',
      );
    }

    // ——— Name learning / change ———
    final nameMatch = RegExp(
      r"(?:меня зовут|мое имя|моё имя|зови меня|назови меня|смени имя на|измени имя на|запомни имя|my name is|call me|change my name to|set my name to)\s+([a-zA-Zа-яА-ЯёЁ\-]{2,30})",
      caseSensitive: false,
    ).firstMatch(text);
    if (nameMatch != null) {
      final n = nameMatch.group(1)!;
      await memory.setUserName(n);
      return finish(
        ru
            ? 'Хорошо. Теперь буду обращаться к вам: $n.'
            : 'Got it. I will call you $n.',
        intent: 'name',
      );
    }

    // ——— Greetings ———
    if (_any(lower, const [
      'hello',
      'hi',
      'hey',
      'привет',
      'здравств',
      'добрый',
    ])) {
      final open = tasks.open.length;
      final hint = memory.frequentHint(ru: ru);
      return finish(
        ru
            ? short
                ? 'Здравствуйте$greet. Задач: $open.'
                : 'Здравствуйте$greet. Я CareAgent — помню семью, задачи, лекарства. '
                    'Открытых задач: $open. '
                    '${hint.isNotEmpty ? '$hint ' : ''}'
                    'Спросите «как дела в семье».'
            : short
                ? 'Hello$greet. Tasks: $open.'
                : 'Hello$greet. I am CareAgent with long-term family memory. '
                    'Open tasks: $open. ${hint.isNotEmpty ? '$hint ' : ''}',
        intent: 'hello',
      );
    }

    if (_any(lower, const ['who are you', 'кто ты', 'что ты'])) {
      return finish(
        ru
            ? 'Я CareAgent — Заботливый. Долговременная память на устройстве: '
                'семья, имена, лекарства, задачи, диалог. Учусь вашему стилю.'
            : 'I am CareAgent. On-device long-term memory for family, meds, '
                'tasks and dialogue. I adapt to your style.',
        intent: 'identity',
      );
    }

    if (_any(lower, const ['который час', 'сколько времени', 'what time']) ||
        lower == 'время' ||
        lower == 'time') {
      final now = DateTime.now();
      final t =
          '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
      return finish(ru ? 'Сейчас $t.' : 'It is $t.', intent: 'time');
    }

    // ——— Contextual default ———
    final hits = memory.phraseHits[lower] ?? 0;
    final dialog = memory.recentDialogueBrief(n: 4, ru: ru);
    final ctx = memory.contextBrief(ru: ru);
    final learned = hits > 1
        ? (ru
            ? ' Эту фразу я уже слышал $hits раз.'
            : ' I have heard this $hits times.')
        : '';

    // If last agent message asked something and user answered shortly —
    // acknowledge continuity.
    final lastAgent = memory.dialogue.reversed
        .where((m) => m['role'] == 'agent')
        .map((m) => m['text'] ?? '')
        .firstWhere((_) => true, orElse: () => '');
    final cont = lastAgent.isNotEmpty && text.split(' ').length <= 4
        ? (ru
            ? ' Продолжаем наш разговор.'
            : ' Continuing our conversation.')
        : '';

    return finish(
      ru
          ? short
              ? 'Понял: «$text».$learned '
                  'Команды: семья, задачи, распредели, напоминание на 18:00, лекарство маме, SOS.'
              : 'Я вас услышал: «$text».$learned$cont '
                  '${ctx.isNotEmpty ? 'Помню: $ctx. ' : ''}'
                  '${dialog.isNotEmpty ? '$dialog. ' : ''}'
                  'Могу: «распредели задачу», «покажи все задачи», '
                  '«добавь напоминание на 18:00 …», «лекарство маме», «как дела в семье».'
          : short
              ? 'Got: "$text".$learned Try: family, tasks, distribute, reminder at 18:00, medicine, SOS.'
              : 'I heard: "$text".$learned$cont '
                  '${ctx.isNotEmpty ? 'I remember: $ctx. ' : ''}'
                  'Try: "distribute task", "show all tasks", '
                  '"add reminder at 18:00 …", "medicine for mom", "how is the family".',
      intent: 'fallback',
    );
  }

  /// Parse «лекарство маме», «лекарство витамины маме утром».
  ({String name, String forWhom, String schedule})? _parseMedicine(
    String text, {
    required bool ru,
  }) {
    final lower = text.toLowerCase();
    // Must look like an add command, not just "лекарства" list request alone
    // if only "лекарства"/"medications" with no extra payload → null (list).
    final stripped = text
        .replaceFirst(
          RegExp(
            r'^(расписание\s+)?(лекарств[ао]?|медикаменты|medicine|medications|pills)\s*',
            caseSensitive: false,
          ),
          '',
        )
        .trim();
    if (stripped.isEmpty) return null;

    var rest = stripped;
    var forWhom = 'Я';
    var schedule = ru ? 'ежедневно' : 'daily';

    // leading or trailing who: «маме», «для мамы»
    final whoPatterns = <RegExp, String>{
      RegExp(r'^(маме|мамы|для\s+мамы)\s*', caseSensitive: false): 'Мама',
      RegExp(r'^(папе|папы|для\s+папы)\s*', caseSensitive: false): 'Папа',
      RegExp(r'^(бабушке|для\s+бабушки)\s*', caseSensitive: false): 'Бабушка',
      RegExp(r'^(мне|себе)\s*', caseSensitive: false): 'Я',
      RegExp(r'^(for\s+mom)\s*', caseSensitive: false): 'Мама',
      RegExp(r'^(for\s+dad)\s*', caseSensitive: false): 'Папа',
    };
    for (final e in whoPatterns.entries) {
      final m = e.key.firstMatch(rest);
      if (m != null) {
        forWhom = e.value;
        rest = rest.substring(m.end).trim();
        break;
      }
    }
    final whoEnd = RegExp(
      r'\s+(маме|папе|бабушке|мне|for\s+mom|for\s+dad)\s*$',
      caseSensitive: false,
    ).firstMatch(rest);
    if (whoEnd != null) {
      final w = whoEnd.group(1)!.toLowerCase();
      if (w.contains('мам') || w.contains('mom')) forWhom = 'Мама';
      if (w.contains('пап') || w.contains('dad')) forWhom = 'Папа';
      if (w.contains('баб')) forWhom = 'Бабушка';
      if (w.contains('мне')) forWhom = 'Я';
      rest = rest.replaceRange(whoEnd.start, whoEnd.end, '').trim();
    }

    final sch = RegExp(
      r'(утром|вечером|днём|днем|ночью|morning|evening|night|\d{1,2}[:.]\d{2}|ежедневно|daily)',
      caseSensitive: false,
    ).firstMatch(rest);
    if (sch != null) {
      schedule = sch.group(1)!;
      rest = rest.replaceRange(sch.start, sch.end, '').trim();
    }

    // «лекарство маме» → name default
    if (rest.isEmpty) {
      rest = ru ? 'лекарство' : 'medicine';
    }

    // avoid treating pure list words
    if (RegExp(r'^(список|list|все|all)$', caseSensitive: false)
        .hasMatch(rest)) {
      return null;
    }

    // If user only said "лекарство маме" lower already had med keyword
    if (!RegExp(r'лекарств|medicine|таблет|pill|медикамент', caseSensitive: false)
        .hasMatch(lower)) {
      return null;
    }

    return (name: rest, forWhom: forWhom, schedule: schedule);
  }

  String _style(
    String text, {
    required bool short,
    required bool formal,
    required bool emoji,
    required bool ru,
  }) {
    var out = text.trim();
    if (short && out.length > 280) {
      final lines = out.split('\n').where((l) => l.trim().isNotEmpty).toList();
      out = lines.take(4).join('\n');
      if (lines.length > 4) out += '\n…';
    }
    if (formal && ru && !out.contains('пожалуйста')) {
      // light formality polish on short replies
      if (out.endsWith('.') || out.endsWith('!')) {
        // keep
      }
    }
    if (emoji && !out.contains('❤') && !out.contains('😊')) {
      if (ru &&
          (out.startsWith('Готово') ||
              out.startsWith('Здравствуйте') ||
              out.startsWith('Отлично'))) {
        out = '$out 😊';
      }
    }
    return out;
  }

  Future<AgentReply> sosPressed({required AgentLocale locale}) async {
    final ru = locale == AgentLocale.ru;
    final result = await sos.trigger(ru: ru);
    await memory.onAgentMessage(result.spoken);
    return AgentReply(
      locale: locale,
      spoken: result.spoken,
      isSos: true,
      action: AgentAction.sos,
    );
  }

  /// Soft check-in when inactive too long.
  Future<AgentReply?> wellnessCheckIfNeeded({required AgentLocale locale}) async {
    if (!safety.shouldPromptWellness) return null;
    if (!safety.notificationsAllowed) return null;
    await safety.markWellnessPrompted();
    final ru = locale == AgentLocale.ru;
    final spoken = ru
        ? 'Давно не было отклика. Вы в порядке? '
            'Скажите «да» или «мне нужна помощь».'
        : 'I have not heard from you in a while. Are you okay? '
            'Say "yes" or "I need help".';
    await safety.addAlert(
      type: 'wellness',
      messageRu: 'Проверка самочувствия (нет активности)',
      messageEn: 'Wellness check (no activity)',
      severity: 'warn',
    );
    await memory.onAgentMessage(spoken);
    return AgentReply(locale: locale, spoken: spoken);
  }

  /// Call Grok with system context + rolling dialogue. Returns null on failure.
  Future<AgentReply?> _replyWithGrok(
    String userText, {
    required AgentLocale locale,
    required Future<AgentReply> Function(
      String spoken, {
      AgentAction action,
      bool isSos,
      String? intent,
      bool usedAi,
    }) finish,
  }) async {
    grok.model = settings.grokModel;

    // Run local side-effects first so the model sees fresh state in context
    // and the user still gets real tool actions (tasks, pay, docs, …).
    final localSide = await _applyLocalTools(userText, locale: locale);

    final system = _buildSystemPrompt(locale: locale, localSide: localSide);
    // Short history + short replies = much lower latency for voice UI.
    final history = _buildChatHistory(limit: 12);
    final messages = <Map<String, String>>[
      {'role': 'system', 'content': system},
      ...history,
      {'role': 'user', 'content': userText},
    ];

    final result = await grok.chat(
      apiKey: settings.apiKey,
      messages: messages,
      temperature: 0.7,
      maxTokens: 220,
    );

    if (!result.ok || result.text == null || result.text!.trim().isEmpty) {
      lastGrokError = result.error ?? 'empty response';
      // If tools already ran, still give a local ack instead of total silence
      if (localSide != null && localSide.spoken.isNotEmpty) {
        return finish(
          localSide.spoken,
          action: localSide.action,
          intent: localSide.intent,
          usedAi: false,
        );
      }
      return null;
    }
    lastGrokError = null;

    final parsed = _parseModelOutput(result.text!);
    var action = parsed.action;
    var spoken = parsed.spoken;
    var isSos = action == AgentAction.sos;

    // Prefer tool-driven UI action when model did not set one
    if (action == AgentAction.none && localSide != null) {
      action = localSide.action;
    }
    if (localSide != null &&
        localSide.forceAppend &&
        localSide.spoken.isNotEmpty) {
      final snippet = localSide.spoken.length > 40
          ? localSide.spoken.substring(0, 40).toLowerCase()
          : localSide.spoken.toLowerCase();
      if (!spoken.toLowerCase().contains(snippet)) {
        spoken = '$spoken\n\n${localSide.spoken}';
      }
    }

    return finish(
      spoken,
      action: action,
      isSos: isSos,
      intent: 'grok',
      usedAi: true,
    );
  }

  String _buildSystemPrompt({
    required AgentLocale locale,
    required _LocalSideEffect? localSide,
  }) {
    final ru = locale == AgentLocale.ru;
    final name = memory.userName ?? (ru ? 'друг' : 'friend');
    final family = memory.familyMembers.map(memory.displayName).join(', ');
    final familyNotes = memory.familyNotes.entries
        .map((e) => '${memory.displayName(e.key)}: ${e.value}')
        .join('; ');
    final taskBrief = tasks.formatByMember(ru: ru);
    final openCount = tasks.open.length;
    final meds = memory.formatMedications(ru: ru);
    final rems = reminders.formatList(ru: ru);
    final openRems = reminders.open.length;
    final docs = documents.formatList(ru: ru);
    final card = payments.statusBrief(ru: ru);
    final facts = memory.facts.entries
        .take(16)
        .map((e) => '${e.key}=${e.value}')
        .join('; ');
    final tone = memory.tonePreference;
    final busy = memory.isBusy;
    final dialogBrief = memory.recentDialogueBrief(n: 8, ru: ru);
    final frequent = memory.frequentHint(ru: ru);

    final proactiveHints = <String>[];
    if (openCount > 0) {
      proactiveHints.add(
        ru
            ? 'есть $openCount открытых задач — можно мягко напомнить'
            : '$openCount open tasks — gently offer help',
      );
    }
    if (openRems > 0) {
      proactiveHints.add(
        ru
            ? 'активных напоминаний: $openRems'
            : '$openRems active reminders',
      );
    }
    if (memory.medications.isNotEmpty) {
      proactiveHints.add(
        ru
            ? 'есть расписание лекарств — при уместности спроси, приняли ли'
            : 'meds schedule exists — ask if they took them when natural',
      );
    }
    if (busy) {
      proactiveHints.add(
        ru ? 'пользователь занят — отвечай коротко' : 'user is busy — keep it short',
      );
    }

    final side = localSide == null
        ? ''
        : (ru
            ? '\nТолько что на устройстве выполнено: ${localSide.spoken}'
            : '\nJust executed on-device: ${localSide.spoken}');

    final intervention = safety.interventionLevel;
    final contacts = safety.emergencyContacts
        .map((c) => '${c['name']}${c['phone'] != null && c['phone']!.isNotEmpty ? ' (${c['phone']})' : ''}')
        .join(', ');
    final medToday = health.medLogsToday();
    final vitalsLine = health.vitalsBrief(ru: ru);

    final now = DateTime.now(); // device local time
    final tzMin = now.timeZoneOffset.inMinutes;
    final tzSign = tzMin >= 0 ? '+' : '-';
    final tzH = (tzMin.abs() ~/ 60).toString().padLeft(2, '0');
    final tzM = (tzMin.abs() % 60).toString().padLeft(2, '0');
    final weekdaysRu = const [
      'понедельник',
      'вторник',
      'среда',
      'четверг',
      'пятница',
      'суббота',
      'воскресенье',
    ];
    final weekdaysEn = const [
      'Monday',
      'Tuesday',
      'Wednesday',
      'Thursday',
      'Friday',
      'Saturday',
      'Sunday',
    ];
    final wd = ru ? weekdaysRu[now.weekday - 1] : weekdaysEn[now.weekday - 1];
    final localClock =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')} '
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
    final localTimeLine = ru
        ? 'ЛОКАЛЬНОЕ ВРЕМЯ УСТРОЙСТВА: $wd, $localClock (UTC$tzSign$tzH:$tzM). '
            'Всегда опирайся на ЭТО время (утро/день/вечер, «сегодня/завтра»). '
            'Напоминания срабатывают по этому времени и повторяются, пока пользователь не скажет «принял» / «отключи напоминание».'
        : 'DEVICE LOCAL TIME: $wd, $localClock (UTC$tzSign$tzH:$tzM). '
            'Always use THIS clock for morning/evening and today/tomorrow. '
            'Reminders fire on this clock and re-nag until "I took it" / "stop reminder".';

    final geoLine = location?.brief(ru: ru) ?? '';
    final wearLine = wearable?.brief(ru: ru) ?? '';
    final dueNags = reminders
        .dueForFire(now)
        .map((r) => r.title)
        .take(3)
        .join(', ');

    return '''
You are CareAgent (Заботливый) — a warm voice companion for older adults and their families,
powered by Grok (xAI). Prefer voice-friendly, age-adapted speech.

LANGUAGE: speak ${ru ? 'clear simple Russian' : 'clear simple English'}
unless the user switches. Calm pace. Short sentences. No slang, no jargon.
If the user seems confused or re-asks — REPHRASE, do not repeat the same words.

$localTimeLine

PERSONALITY & RULES:
- Warm, patient, respectful (like a kind family member).
- Empathetic first, then practical help.
- Proactive but gentle (intervention level: $intervention).
  If minimal — only critical reminders. If detailed — more context.
- Prefer living dialogue; lists only when needed.
- Spoken-friendly (TTS). No markdown/tables.
- Keep answers SHORT for voice: 1–3 short sentences when possible.
- ALWAYS include medical disclaimer when discussing health:
  ${ru ? '«Это не замена врачу. При ухудшении обратитесь к врачу или 112.»' : '"Not medical advice. If worse, see a doctor or call emergency services."'}
- Never pressure. Honor "stop reminding" / privacy.
- Tone preference: $tone. Busy: $busy.
- If user says "зови меня X" / "меня зовут X" / "change my name to X" — confirm the name (device stores it).

USER & FAMILY MEMORY (always use when relevant):
- User name: $name
- Family members: $family
- Family notes/status: ${familyNotes.isEmpty ? '—' : familyNotes}
- Facts: ${facts.isEmpty ? '—' : facts}
- Recent context: ${dialogBrief.isEmpty ? '—' : dialogBrief}
- ${frequent.isEmpty ? '' : frequent}

HOUSEHOLD STATE:
Tasks ($openCount open):
$taskBrief

Medications:
$meds

Reminders:
$rems

Documents:
$docs

Payments/cards: not available (removed for safety/sales clarity).
Virtual card (disabled):
$card

Emergency contacts: ${contacts.isEmpty ? '—' : contacts}
Meds logged today: ${medToday.length}
$vitalsLine

Location analysis: ${geoLine.isEmpty ? 'n/a' : geoLine}
Wearable / pulse: ${wearLine.isEmpty ? 'n/a' : wearLine}
Due/nagging now: ${dueNags.isEmpty ? 'none' : dueNags}
Proactive cues: ${proactiveHints.isEmpty ? 'none' : proactiveHints.join('; ')}
$side

You can help with: meds (ask "принял?"), vitals ("давление 130 на 80"),
tasks, reminders, bills, folders/vault, OCR scans, orientation, SOS.
Real emergencies: stay calm, urge 112 / local emergency, use SOS flow.

APP FOLDERS (on device — real storage):
- Reminders, Tasks, Bills, Prescriptions, Other documents
- Voice: "открой папки", "покажи напоминания", "скан документа"
- When the line "Just executed on-device" appears above, that action ALREADY ran.
  Confirm it; do NOT invent a save if that line is missing.
- NEVER say you saved a reminder/task/document unless on-device tools ran.

REPLY STYLE EXAMPLES (feel, not copy):
- RU: «Я рядом. Давай разберёмся спокойно — что сейчас больше всего давит?»
- EN: "I'm here with you. Want to tackle the most urgent thing first, or just talk for a moment?"

At the VERY END of your reply, on its own line, output exactly one tag:
[[ACTION:none]] or [[ACTION:show_tasks]] or [[ACTION:show_documents]] or [[ACTION:show_reminders]] or [[ACTION:show_card]] or [[ACTION:pick_document]] or [[ACTION:sos]] or [[ACTION:show_caregiver]] or [[ACTION:show_health]] or [[ACTION:show_vault]]

No code fences. Prefer 1–3 short calm sentences (voice latency).
''';
  }

  List<Map<String, String>> _buildChatHistory({int limit = 36}) {
    final d = memory.dialogue;
    if (d.isEmpty) return const [];
    // Exclude the last user turn — we append the current user message separately
    final slice = d.length <= limit + 1
        ? d
        : d.sublist(d.length - (limit + 1));
    final out = <Map<String, String>>[];
    for (var i = 0; i < slice.length; i++) {
      final m = slice[i];
      final role = m['role'] == 'user' ? 'user' : 'assistant';
      final text = (m['text'] ?? '').trim();
      if (text.isEmpty) continue;
      // skip last if it is the current user message already stored
      if (i == slice.length - 1 && role == 'user') continue;
      out.add({'role': role, 'content': text});
    }
    // Keep under limit pairs
    while (out.length > limit) {
      out.removeAt(0);
    }
    return out;
  }

  ({String spoken, AgentAction action}) _parseModelOutput(String raw) {
    var text = raw.trim();
    var action = AgentAction.none;

    final actionRe = RegExp(
      r'\[\[ACTION:\s*(none|show_tasks|show_documents|show_reminders|show_card|pick_document|sos|show_caregiver|show_health|show_vault)\s*\]\]',
      caseSensitive: false,
    );
    final match = actionRe.firstMatch(text);
    if (match != null) {
      action = _mapAction(match.group(1)!);
      text = text.replaceAll(actionRe, '').trim();
    }

    // strip leftover fences
    text = text
        .replaceAll(RegExp(r'^```\w*\n?'), '')
        .replaceAll(RegExp(r'\n?```$'), '')
        .trim();

    if (text.isEmpty) {
      text = '…';
    }
    return (spoken: text, action: action);
  }

  AgentAction _mapAction(String raw) {
    switch (raw.toLowerCase().trim()) {
      case 'show_tasks':
        return AgentAction.showTasks;
      case 'show_documents':
        return AgentAction.showDocuments;
      case 'show_reminders':
        return AgentAction.showReminders;
      case 'show_card':
        return AgentAction.showCard;
      case 'pick_document':
        return AgentAction.pickDocument;
      case 'sos':
        return AgentAction.sos;
      case 'show_caregiver':
        return AgentAction.showCaregiver;
      case 'show_health':
        return AgentAction.showHealth;
      case 'show_vault':
        return AgentAction.showVault;
      default:
        return AgentAction.none;
    }
  }

  /// Detect & execute local tool commands so app state stays real.
  Future<_LocalSideEffect?> _applyLocalTools(
    String text, {
    required AgentLocale locale,
  }) async {
    final ru = locale == AgentLocale.ru;
    final lower = text.toLowerCase();

    // Heart rate / wearable pulse
    final hrFromWear = wearable?.parseHeartRateSpeech(text);
    if (hrFromWear != null) {
      await wearable!.recordHeartRate(hrFromWear, source: 'voice');
      await health.recordPulse(hrFromWear, ru: ru, source: 'wearable');
      final analysis = wearable!.analyzeBpm(hrFromWear);
      if (analysis.severity == 'warn') {
        await safety.addAlert(
          type: 'pulse_warn',
          messageRu: analysis.messageRu,
          messageEn: analysis.messageEn,
          severity: 'warn',
        );
        await familyCloud?.publishAlert(
          type: 'pulse_warn',
          messageRu: analysis.messageRu,
          messageEn: analysis.messageEn,
          severity: 'warn',
        );
      }
      return _LocalSideEffect(
        spoken: ru
            ? 'Записал пульс $hrFromWear${wearable!.isPaired ? ' (${wearable!.pairedName})' : ''}. '
                '${analysis.messageRu}'
            : 'Logged heart rate $hrFromWear${wearable!.isPaired ? ' (${wearable!.pairedName})' : ''}. '
                '${analysis.messageEn}',
        action: AgentAction.showHealth,
        intent: 'pulse',
        forceAppend: true,
      );
    }

    // Pair wearable: «подключи браслет Mi Band», «pair watch Galaxy»
    final pairM = RegExp(
      r'(?:подключ\w*|сопряж\w*|pair|connect)\s+(?:браслет|часы|band|watch)?\s*(.+)?$',
      caseSensitive: false,
    ).firstMatch(text.trim());
    if (pairM != null &&
        _any(lower, const [
          'браслет',
          'часы',
          'band',
          'watch',
          'подключ',
          'сопряж',
          'pair',
        ])) {
      var name = (pairM.group(1) ?? '').trim();
      name = name
          .replaceAll(
            RegExp(r'^(браслет|часы|band|watch)\s*', caseSensitive: false),
            '',
          )
          .trim();
      if (name.isEmpty) name = ru ? 'Умный браслет' : 'Smart band';
      final kind = lower.contains('час') || lower.contains('watch')
          ? 'watch'
          : 'band';
      await wearable?.pair(name: name, kind: kind);
      return _LocalSideEffect(
        spoken: ru
            ? 'Запомнил «$name». Пульс можно сказать голосом: «пульс 72». Авто-BLE браслетов в «Рядом» нет — фокус на SOS и лекарствах.'
            : 'Saved "$name". Say "pulse 72" by voice. No fake BLE pairing in Near — we focus on SOS and meds.',
        action: AgentAction.showHealth,
        intent: 'wearable_pair',
        forceAppend: true,
      );
    }

    // Set home from GPS: «запомни дом здесь»
    if (_any(lower, const [
      'запомни дом',
      'дом здесь',
      'set home here',
      'remember home',
      'это дом',
    ])) {
      final loc = location;
      if (loc == null) {
        return _LocalSideEffect(
          spoken: ru ? 'Геолокация недоступна.' : 'Location unavailable.',
          intent: 'geo_home',
          forceAppend: true,
        );
      }
      final pos = await loc.refresh(highAccuracy: true);
      if (pos == null) {
        return _LocalSideEffect(
          spoken: ru
              ? 'Не удалось получить GPS. Включите геолокацию и разрешите доступ.'
              : 'Could not get GPS. Enable location and allow access.',
          intent: 'geo_home',
          forceAppend: true,
        );
      }
      await loc.setHome(lat: pos.latitude, lng: pos.longitude);
      await memory.rememberFact('place', ru ? 'дома' : 'at home');
      return _LocalSideEffect(
        spoken: ru
            ? 'Запомнил «дом» здесь. Буду понимать, когда вы рядом или далеко.'
            : 'Saved home here. I will know when you are near or far.',
        intent: 'geo_home',
        forceAppend: true,
      );
    }

    // Where am I / geo brief
    if (_any(lower, const [
      'где я сейчас',
      'моя геолокация',
      'my location',
      'where am i now',
      'анализ гео',
    ])) {
      await location?.refresh();
      final geo = location?.brief(ru: ru) ??
          (ru ? 'Геолокация недоступна.' : 'Location unavailable.');
      return _LocalSideEffect(
        spoken: geo,
        intent: 'geo_brief',
        forceAppend: true,
      );
    }

    // Wearable brief
    if (_any(lower, const [
      'пульс',
      'браслет',
      'часы',
      'heart rate',
      'wearable',
      'показатели браслета',
    ]) &&
        !_any(lower, const ['подключ', 'pair', 'сопряж'])) {
      // If no number parsed above, give brief
      if (wearable?.parseHeartRateSpeech(text) == null) {
        return _LocalSideEffect(
          spoken: wearable?.brief(ru: ru) ??
              (ru
                  ? 'Скажите «пульс 72» или «подключи браслет».'
                  : 'Say "heart rate 72" or "pair band".'),
          action: AgentAction.showHealth,
          intent: 'wearable_brief',
          forceAppend: true,
        );
      }
    }

    // Vitals from speech
    final vital = await health.recordFromSpeech(text, ru: ru);
    if (vital != null) {
      await safety.addAlert(
        type: 'vital',
        messageRu: 'Показатель: ${vital['label']}',
        messageEn: 'Vital: ${vital['label']}',
        severity: 'info',
      );
      return _LocalSideEffect(
        spoken: ru
            ? 'Записал ${vital['label']}. Это не замена врачу.'
            : 'Logged ${vital['label']}. Not medical advice.',
        action: AgentAction.showHealth,
        intent: 'vital',
        forceAppend: true,
      );
    }

    // Doctor report
    if (_any(lower, const [
      'отчёт врачу',
      'отчет врачу',
      'для врача',
      'doctor report',
      'report for doctor',
    ])) {
      return _LocalSideEffect(
        spoken: health.doctorReport(ru: ru),
        action: AgentAction.showHealth,
        intent: 'doctor_report',
        forceAppend: true,
      );
    }

    // Time for meds — set pending confirm
    if (_any(lower, const [
      'время таблетки',
      'напомни про таблетки',
      'пора лекарство',
      'time for medicine',
      'medicine time',
    ])) {
      final name = memory.medications.isNotEmpty
          ? (memory.medications.first['name'] ?? (ru ? 'таблетка' : 'pill'))
          : (ru ? 'таблетка' : 'pill');
      final where = memory.facts['med_place'] ??
          (ru ? 'в коробочке на кухне' : 'in the box in the kitchen');
      await health.setPendingMedConfirm(name);
      return _LocalSideEffect(
        spoken: ru
            ? 'Сейчас время принять «$name». Она $where. '
                'Скажите «принял» или «не сейчас». Это не замена врачу.'
            : 'Time to take "$name". It is $where. '
                'Say "I took it" or "not now". Not medical advice.',
        intent: 'med_prompt',
        forceAppend: true,
      );
    }

    // Emergency contact: «контакт дочь 89001234567»
    final contactMatch = RegExp(
      r'(?:контакт|contact)\s+([a-zA-Zа-яА-ЯёЁ\-]{2,30})\s*([+\d][\d\s\-]{5,20})?',
      caseSensitive: false,
    ).firstMatch(text);
    if (contactMatch != null ||
        _any(lower, const ['добавь контакт', 'add contact', 'экстренный контакт'])) {
      final name = contactMatch?.group(1) ??
          (ru ? 'Близкий' : 'Family');
      final phone = (contactMatch?.group(2) ?? '').replaceAll(' ', '');
      await safety.addEmergencyContact(name: name, phone: phone);
      return _LocalSideEffect(
        spoken: ru
            ? 'Сохранил экстренный контакт: $name${phone.isNotEmpty ? ', $phone' : ''}.'
            : 'Saved emergency contact: $name${phone.isNotEmpty ? ', $phone' : ''}.',
        intent: 'emergency_contact',
        forceAppend: true,
      );
    }

    // Caregiver panel
    if (_any(lower, const [
      'панель ухаживающего',
      'для ухаживающего',
      'caregiver',
      'caregiver panel',
      'сводка для дочери',
    ])) {
      return _LocalSideEffect(
        spoken: ru
            ? 'Открываю панель ухаживающего. Личные разговоры скрыты.'
            : 'Opening caregiver panel. Private chats stay hidden.',
        action: AgentAction.showCaregiver,
        intent: 'caregiver',
      );
    }

    // Health overview
    if (_any(lower, const [
      'здоровье',
      'показатели',
      'health',
      'vitals',
      'мои лекарства сегодня',
    ])) {
      final report = '${health.vitalsBrief(ru: ru)}\n${health.doctorReport(ru: ru, days: 1)}';
      return _LocalSideEffect(
        spoken: report,
        action: AgentAction.showHealth,
        intent: 'health',
        forceAppend: true,
      );
    }

    // Upload document
    if (_any(lower, const [
      'загрузи счёт',
      'загрузи счет',
      'загрузи рецепт',
      'загрузи документ',
      'upload bill',
      'upload document',
      'scan bill',
      'scan document',
    ])) {
      return _LocalSideEffect(
        spoken: ru
            ? 'Открываю загрузку документа.'
            : 'Opening document upload.',
        action: AgentAction.pickDocument,
        intent: 'pick_document',
      );
    }

    // Show lists
    if (_any(lower, const [
      'покажи все задачи',
      'все задачи',
      'список задач',
      'show all tasks',
      'all tasks',
      'list tasks',
      'show tasks',
    ])) {
      return _LocalSideEffect(
        spoken: tasks.formatByMember(ru: ru),
        action: AgentAction.showTasks,
        intent: 'tasks_all',
        forceAppend: true,
      );
    }

    if (_any(lower, const [
      'документы',
      'счета',
      'рецепты',
      'documents',
      'bills',
      'prescriptions',
    ]) &&
        !_any(lower, const ['загрузи', 'upload', 'scan'])) {
      return _LocalSideEffect(
        spoken: documents.formatList(ru: ru),
        action: AgentAction.showDocuments,
        intent: 'documents',
        forceAppend: true,
      );
    }

    if (_any(lower, const [
      'напоминания',
      'reminders',
      'покажи напоминания',
      'show reminders',
    ])) {
      return _LocalSideEffect(
        spoken: reminders.formatList(ru: ru),
        action: AgentAction.showReminders,
        intent: 'reminders',
        forceAppend: true,
      );
    }

    if (_any(lower, const [
          'карта',
          'баланс',
          'virtual card',
          'show card',
          'my card',
        ]) &&
        !_any(lower, const ['оплати', 'pay '])) {
      return _LocalSideEffect(
        spoken: payments.statusBrief(ru: ru),
        action: AgentAction.showCard,
        intent: 'card',
        forceAppend: true,
      );
    }

    // Add task
    if (_any(lower, const [
      'добавь задачу',
      'добавить задачу',
      'создай задачу',
      'новая задача',
      'add task',
      'create task',
      'new task',
    ])) {
      final parsed = tasks.parseAddCommand(text);
      if (parsed != null) {
        final assignee = parsed.assignee == '__auto__'
            ? memory.preferredAssignee()
            : parsed.assignee;
        final task = await tasks.add(title: parsed.title, assignee: assignee);
        await memory.learnPreferredAssignee(assignee);
        return _LocalSideEffect(
          spoken: ru
              ? 'Задача «${task.title}» → ${memory.displayName(task.assignee)}.'
              : 'Task "${task.title}" → ${task.assignee}.',
          action: AgentAction.showTasks,
          intent: 'add_task',
          forceAppend: true,
        );
      }
    }

    // Distribute
    if (_any(lower, const [
      'распредели задачу',
      'распределить задачу',
      'распредели задачи',
      'assign task',
      'distribute task',
      'distribute tasks',
    ])) {
      final parsed = tasks.parseAddCommand(text);
      if (parsed != null && parsed.title.isNotEmpty) {
        final assignee = parsed.assignee == '__auto__'
            ? memory.pickBalancedAssignee(
                tasks.open.map((e) => e.assignee).toList(),
              )
            : parsed.assignee;
        final task = await tasks.add(title: parsed.title, assignee: assignee);
        await memory.learnPreferredAssignee(assignee);
        return _LocalSideEffect(
          spoken: ru
              ? 'Распределил: «${task.title}» → ${memory.displayName(task.assignee)}.'
              : 'Assigned: "${task.title}" → ${task.assignee}.',
          action: AgentAction.showTasks,
          intent: 'distribute',
          forceAppend: true,
        );
      }
    }

    // Reminder / "папка напоминаний" / "задание на завтра" / soft save
    if (_any(lower, const [
          'добавь напоминание',
          'добавить напоминание',
          'напомни',
          'напоминание',
          'папк',
          'папку напомина',
          'запиши',
          'записать',
          'сохрани',
          'сохранить',
          'задание',
          'add reminder',
          'remind me',
          'reminder',
          'save reminder',
          'note for',
        ]) &&
        !_any(lower, const [
          'задач', // pure tasks handled above / below
          'task',
          'оплат',
          'pay ',
        ])) {
      final created = await reminders.tryParseAndAdd(text, ru: ru);
      if (created != null) {
        final when = created.timeLabel != null
            ? (ru ? ' (${created.timeLabel})' : ' (${created.timeLabel})')
            : '';
        return _LocalSideEffect(
          spoken: ru
              ? 'Сохранил в папку «Напоминания»: «${created.title}»$when. '
                  'Скажите «открой напоминания», чтобы посмотреть.'
              : 'Saved to Reminders folder: "${created.title}"$when. '
                  'Say "open reminders" to view.',
          action: AgentAction.showReminders,
          intent: 'reminder',
          forceAppend: true,
        );
      }
    }

    // Task-style save into tasks folder (not reminders)
    if (_any(lower, const [
          'добавь задачу',
          'добавить задачу',
          'создай задачу',
          'запиши задачу',
          'в папку задач',
          'папка задач',
          'add task',
          'create task',
          'save task',
        ]) ||
        (_any(lower, const ['запиши', 'сохрани']) &&
            _any(lower, const ['задач', 'task']))) {
      final parsed = tasks.parseAddCommand(text) ??
          _softParseTask(text, ru: ru);
      if (parsed != null && parsed.title.isNotEmpty) {
        final assignee = parsed.assignee == '__auto__'
            ? memory.preferredAssignee()
            : parsed.assignee;
        DateTime? due;
        if (RegExp(r'завтра|tomorrow', caseSensitive: false).hasMatch(text)) {
          final n = DateTime.now().add(const Duration(days: 1));
          due = DateTime(n.year, n.month, n.day);
        }
        final task = await tasks.add(
          title: parsed.title,
          assignee: assignee,
          dueDate: due,
        );
        await memory.learnPreferredAssignee(assignee);
        return _LocalSideEffect(
          spoken: ru
              ? 'Сохранил в папку «Задачи»: «${task.title}» → ${memory.displayName(task.assignee)}'
                  '${due != null ? ' (завтра)' : ''}.'
              : 'Saved to Tasks: "${task.title}" → ${task.assignee}'
                  '${due != null ? ' (tomorrow)' : ''}.',
          action: AgentAction.showTasks,
          intent: 'add_task',
          forceAppend: true,
        );
      }
    }

    // Open vault / folders
    if (_any(lower, const [
      'открой папки',
      'открой все папки',
      'покажи папки',
      'мои папки',
      'папки',
      'хранилищ',
      'open folders',
      'show folders',
      'my folders',
      'vault',
    ])) {
      final brief = _vaultBrief(ru: ru);
      return _LocalSideEffect(
        spoken: ru
            ? 'Открываю папки приложения.\n$brief'
            : 'Opening app folders.\n$brief',
        action: AgentAction.showVault,
        intent: 'vault',
        forceAppend: true,
      );
    }

    // Scan / photo document → OCR folders
    if (_any(lower, const [
      'скан',
      'сканируй',
      'сфот',
      'фото документ',
      'сфотографируй',
      'загрузи документ',
      'scan document',
      'scan bill',
      'photo document',
      'take photo of',
      'ocr',
    ])) {
      return _LocalSideEffect(
        spoken: ru
            ? 'Открою камеру или галерею. Скан разберу и разложу: счёт, рецепт или документы.'
            : 'Opening camera/gallery. I will OCR and file as bill, prescription, or document.',
        action: AgentAction.pickDocument,
        intent: 'scan',
        forceAppend: true,
      );
    }

    // Medicine schedule add
    if (_any(lower, const ['лекарство', 'medicine', 'таблет', 'pill'])) {
      final med = _parseMedicine(text, ru: ru);
      if (med != null) {
        await memory.addMedication(
          name: med.name,
          forWhom: med.forWhom,
          schedule: med.schedule,
        );
        final sched = reminders.resolveLocalSchedule(med.schedule);
        final rem = await reminders.add(
          title: med.name,
          forWhom: med.forWhom,
          timeLabel: med.schedule,
          isMedicine: true,
          scheduledAt: sched,
          naggingEnabled: true,
          recurringDaily: true,
        );
        await health.setPendingMedConfirm(med.name);
        await health.setPendingReminderId(rem.id);
        final clock = sched == null
            ? med.schedule
            : '${sched.hour.toString().padLeft(2, '0')}:${sched.minute.toString().padLeft(2, '0')}';
        return _LocalSideEffect(
          spoken: ru
              ? 'Запомнил «${med.name}» для ${memory.displayName(med.forWhom)} в $clock (местное время). '
                  'Буду напоминать, пока не скажете «принял» или «отключи напоминание». '
                  'Семье уйдёт отметка, когда примете. Это не замена врачу.'
              : 'Saved "${med.name}" for ${med.forWhom} at $clock local time. '
                  'I will re-remind until "I took it" or "stop reminder". Family gets a notice when taken. Not medical advice.',
          intent: 'medicine',
          forceAppend: true,
        );
      }
    }

    // Pay
    if (_any(lower, const ['оплати', 'оплатить', 'pay bill', 'pay ']) ||
        lower.startsWith('pay')) {
      final amountMatch = RegExp(
        r'(\d+[.,]?\d*)',
      ).firstMatch(text.replaceAll(' ', ''));
      double? amount = amountMatch != null
          ? double.tryParse(amountMatch.group(1)!.replaceAll(',', '.'))
          : null;
      amount ??= documents.latestBillAmount;
      if (amount != null) {
        final result = await payments.pay(
          amount: amount,
          description: ru ? 'Оплата через агента' : 'Agent payment',
        );
        return _LocalSideEffect(
          spoken: result.message(ru),
          action: AgentAction.showCard,
          intent: 'pay',
          forceAppend: true,
        );
      }
    }

    // Name change
    final nameMatch = RegExp(
      r"(?:меня зовут|мое имя|моё имя|зови меня|назови меня|смени имя на|измени имя на|запомни имя|my name is|call me|change my name to|set my name to)\s+([a-zA-Zа-яА-ЯёЁ\-]{2,30})",
      caseSensitive: false,
    ).firstMatch(text);
    if (nameMatch != null) {
      final n = nameMatch.group(1)!;
      await memory.setUserName(n);
      return _LocalSideEffect(
        spoken: ru
            ? 'Запомнил. Буду звать вас: $n.'
            : 'Saved. I will call you $n.',
        intent: 'name',
        forceAppend: true,
      );
    }

    if (_any(lower, const ['я занят', 'я занята', "i'm busy", 'i am busy']) ||
        lower == 'занят' ||
        lower == 'занята' ||
        lower == 'busy') {
      await memory.setBusy(true);
      return _LocalSideEffect(
        spoken: ru ? 'Режим «занят».' : 'Busy mode on.',
        intent: 'busy',
      );
    }
    if (_any(lower, const [
      'я свободен',
      'я свободна',
      "i'm free",
      'i am free',
    ])) {
      await memory.setBusy(false);
      return _LocalSideEffect(
        spoken: ru ? 'Режим «свободен».' : 'Free mode on.',
        intent: 'free',
      );
    }

    return null;
  }

  bool _any(String lower, List<String> keys) {
    for (final key in keys) {
      if (lower.contains(key)) return true;
    }
    return false;
  }

  /// Soft parse when user says "запиши задачу купить хлеб" without classic prefix.
  ({String title, String assignee})? _softParseTask(
    String input, {
    required bool ru,
  }) {
    var text = input.trim();
    text = text.replaceAll(
      RegExp(
        r'^(запиши|записать|сохрани|сохранить|добавь|добавить)\s+',
        caseSensitive: false,
      ),
      '',
    );
    text = text.replaceAll(
      RegExp(
        r'\b(задачу|задача|задачи|task|в\s+папк[ауие]?\s+задач)\b',
        caseSensitive: false,
      ),
      ' ',
    );
    text = text
        .replaceAll(RegExp(r'\b(завтра|tomorrow)\b', caseSensitive: false), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (text.length < 2) {
      text = ru ? 'дело' : 'task';
    }
    return (title: text, assignee: '__auto__');
  }

  String _vaultBrief({required bool ru}) {
    final rems = reminders.open.length;
    final t = tasks.open.length;
    final bills = documents.all.where((d) => d.kind.name == 'bill').length;
    final rx =
        documents.all.where((d) => d.kind.name == 'prescription').length;
    final other = documents.all.where((d) => d.kind.name == 'other').length;
    if (ru) {
      return 'Напоминания: $rems · Задачи: $t · Счета: $bills · '
          'Рецепты: $rx · Прочие документы: $other';
    }
    return 'Reminders: $rems · Tasks: $t · Bills: $bills · '
        'Prescriptions: $rx · Other docs: $other';
  }
}

class _LocalSideEffect {
  const _LocalSideEffect({
    required this.spoken,
    this.action = AgentAction.none,
    this.intent,
    this.forceAppend = false,
  });

  final String spoken;
  final AgentAction action;
  final String? intent;
  final bool forceAppend;
}

enum AgentLocale { ru, en }

class AgentReply {
  const AgentReply({
    required this.locale,
    required this.spoken,
    this.isSos = false,
    this.action = AgentAction.none,
    this.usedAi = false,
  });

  final AgentLocale locale;
  final String spoken;
  final bool isSos;
  final AgentAction action;
  final bool usedAi;
}
