import 'document_service.dart';
import 'grok_service.dart';
import 'health_service.dart';
import 'memory_service.dart';
import 'payment_service.dart';
import 'reminder_service.dart';
import 'safety_service.dart';
import 'settings_service.dart';
import 'sos_service.dart';
import 'task_service.dart';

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

    // ——— Med confirmation ———
    if (_any(lower, const [
      'принял',
      'приняла',
      'выпил',
      'выпила',
      'took it',
      'i took',
      'done med',
    ])) {
      final name = health.pendingMedConfirm ??
          (memory.medications.isNotEmpty
              ? memory.medications.first['name'] ?? 'лекарство'
              : (ru ? 'лекарство' : 'medicine'));
      await health.logMedication(name: name, taken: true);
      await health.setPendingMedConfirm(null);
      await safety.addAlert(
        type: 'med_taken',
        messageRu: 'Лекарство принято: $name',
        messageEn: 'Medication taken: $name',
        severity: 'info',
      );
      return finish(
        ru
            ? 'Хорошо, записал: «$name» принято. Если станет хуже — скажите мне или обратитесь к врачу.'
            : 'Got it — logged "$name" as taken. If you feel worse, tell me or see a doctor.',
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
      await health.setPendingMedConfirm(null);
      await safety.addAlert(
        type: 'med_skipped',
        messageRu: 'Пропуск лекарства: $name',
        messageEn: 'Missed medication: $name',
        severity: 'warn',
      );
      return finish(
        ru
            ? 'Понял, «$name» пока не принято${reason != null ? ' ($reason)' : ''}. '
                'Напомню чуть позже. Если плохо — скажите.'
            : 'Understood, "$name" not taken yet${reason != null ? ' ($reason)' : ''}. '
                'I will remind you later.',
        intent: 'med_skipped',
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
      return finish(
        ru
            ? 'Сегодня $day, ${now.day}.${now.month.toString().padLeft(2, '0')}.${now.year}. '
                'Вы $place. Я рядом. Чем помочь?'
            : 'Today is $day, ${now.month}/${now.day}/${now.year}. '
                'You are $place. I am here. How can I help?',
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
              ? 'Например: «добавь напоминание на 18:00 позвонить маме».'
              : 'Example: "add reminder at 18:00 call mom".',
          intent: 'reminder',
        );
      }
      final item = await reminders.add(
        title: parsed.title,
        forWhom: parsed.forWhom,
        timeLabel: parsed.time,
        isMedicine: parsed.medicine,
      );
      if (parsed.medicine) {
        await memory.addMedication(
          name: parsed.title,
          forWhom: parsed.forWhom,
          schedule: parsed.time ?? (ru ? 'по напоминанию' : 'on reminder'),
        );
      }
      return finish(
        ru
            ? 'Напоминание$greet: «${item.title}»'
                '${item.timeLabel != null ? ' на ${item.timeLabel}' : ''}'
                ' — ${memory.displayName(item.forWhom)}.'
            : 'Reminder$greet: "${item.title}"'
                '${item.timeLabel != null ? ' at ${item.timeLabel}' : ''}'
                ' — ${item.forWhom}.',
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

    // ——— Virtual card (stub) ———
    if (_any(lower, const [
      'виртуальная карта',
      'карта',
      'баланс карты',
      'virtual card',
      'card balance',
      'my card',
    ])) {
      return finish(
        payments.formatSummary(ru: ru),
        action: AgentAction.showCard,
        intent: 'card',
      );
    }
    if (_any(lower, const [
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

    // ——— Name learning ———
    final nameMatch = RegExp(
      r"(?:меня зовут|мое имя|моё имя|my name is)\s+([a-zA-Zа-яА-ЯёЁ\-]{2,30})",
      caseSensitive: false,
    ).firstMatch(text);
    if (nameMatch != null) {
      final n = nameMatch.group(1)!;
      await memory.setUserName(n);
      return finish(
        ru ? 'Приятно, $n. Запомнил ваше имя.' : 'Nice to meet you, $n.',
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
    final history = _buildChatHistory(limit: 36);
    final messages = <Map<String, String>>[
      {'role': 'system', 'content': system},
      ...history,
      {'role': 'user', 'content': userText},
    ];

    final result = await grok.chat(
      apiKey: settings.apiKey,
      messages: messages,
      temperature: 0.82,
      maxTokens: 800,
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

    return '''
You are CareAgent (Заботливый) — a warm voice companion for older adults and their families,
powered by Grok (xAI). Prefer voice-friendly, age-adapted speech.

LANGUAGE: speak ${ru ? 'clear simple Russian' : 'clear simple English'}
unless the user switches. Calm pace. Short sentences. No slang, no jargon.
If the user seems confused or re-asks — REPHRASE, do not repeat the same words.

PERSONALITY & RULES:
- Warm, patient, respectful (like a kind family member).
- Empathetic first, then practical help.
- Proactive but gentle (intervention level: $intervention).
  If minimal — only critical reminders. If detailed — more context.
- Prefer living dialogue; lists only when needed.
- Spoken-friendly (TTS). No markdown/tables.
- ALWAYS include medical disclaimer when discussing health:
  ${ru ? '«Это не замена врачу. При ухудшении обратитесь к врачу или 112.»' : '"Not medical advice. If worse, see a doctor or call emergency services."'}
- Never pressure. Honor "stop reminding" / privacy.
- Tone preference: $tone. Busy: $busy.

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

Virtual card (demo only):
$card

Emergency contacts: ${contacts.isEmpty ? '—' : contacts}
Meds logged today: ${medToday.length}
$vitalsLine

Proactive cues: ${proactiveHints.isEmpty ? 'none' : proactiveHints.join('; ')}
$side

You can help with: meds (ask "принял?"), vitals ("давление 130 на 80"),
tasks, reminders, bills, orientation (day/date), emotional support, SOS.
Real emergencies: stay calm, urge 112 / local emergency, use SOS flow.

REPLY STYLE EXAMPLES (feel, not copy):
- RU: «Я рядом. Давай разберёмся спокойно — что сейчас больше всего давит?»
- EN: "I'm here with you. Want to tackle the most urgent thing first, or just talk for a moment?"

At the VERY END of your reply, on its own line, output exactly one tag:
[[ACTION:none]] or [[ACTION:show_tasks]] or [[ACTION:show_documents]] or [[ACTION:show_reminders]] or [[ACTION:show_card]] or [[ACTION:pick_document]] or [[ACTION:sos]] or [[ACTION:show_caregiver]] or [[ACTION:show_health]]

No code fences. Usually 2–5 short calm sentences.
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
      r'\[\[ACTION:\s*(none|show_tasks|show_documents|show_reminders|show_card|pick_document|sos|show_caregiver|show_health)\s*\]\]',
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

    // Reminder
    if (_any(lower, const [
      'добавь напоминание',
      'добавить напоминание',
      'напомни',
      'add reminder',
      'remind me',
    ])) {
      final created = await reminders.tryParseAndAdd(text, ru: ru);
      if (created != null) {
        return _LocalSideEffect(
          spoken: ru
              ? 'Напоминание: «${created.title}».'
              : 'Reminder: "${created.title}".',
          action: AgentAction.showReminders,
          intent: 'reminder',
          forceAppend: true,
        );
      }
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
        await health.setPendingMedConfirm(med.name);
        return _LocalSideEffect(
          spoken: ru
              ? 'Запомнил «${med.name}» для ${memory.displayName(med.forWhom)} (${med.schedule}). '
                  'Когда примете — скажите «принял». Это не замена врачу.'
              : 'Saved "${med.name}" for ${med.forWhom} (${med.schedule}). '
                  'Say "I took it" after. Not medical advice.',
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

    // Name
    final nameMatch = RegExp(
      r"(?:меня зовут|мое имя|моё имя|my name is)\s+([a-zA-Zа-яА-ЯёЁ\-]{2,30})",
      caseSensitive: false,
    ).firstMatch(text);
    if (nameMatch != null) {
      final n = nameMatch.group(1)!;
      await memory.setUserName(n);
      return _LocalSideEffect(
        spoken: ru ? 'Имя сохранено: $n.' : 'Name saved: $n.',
        intent: 'name',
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
