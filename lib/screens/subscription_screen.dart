import 'package:flutter/material.dart';

import '../l10n/app_strings.dart';
import '../services/settings_service.dart';

/// Commercial plan screen — focus on sellable value only.
class SubscriptionScreen extends StatelessWidget {
  const SubscriptionScreen({super.key, required this.settings});

  final SettingsService settings;

  @override
  Widget build(BuildContext context) {
    final ru = settings.isRu;
    final plan = settings.subscriptionPlan;
    final name = AppStrings.ofLang(settings.languageCode).appName;

    return Scaffold(
      appBar: AppBar(
        title: Text(ru ? 'Подписка семьи' : 'Family plan'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text(
            ru
                ? '$name — голос для мамы, спокойствие для детей: SOS, напоминания, код семьи.'
                : '$name — voice for seniors, peace of mind for family: SOS, reminders, family code.',
            style: const TextStyle(fontSize: 17, height: 1.35),
          ),
          const SizedBox(height: 16),
          _PlanCard(
            title: ru ? 'Пробный период' : 'Free trial',
            price: ru ? '0 ₽ · 14 дней' : '\$0 · 14 days',
            selectLabel: ru ? 'Выбрать' : 'Select',
            selectedLabel: ru ? 'Выбрано' : 'Selected',
            features: ru
                ? const [
                    '1 пожилой + 2 ухаживающих',
                    'Голосовой помощник (без ключей)',
                    'SOS + гео семье в приложении',
                    'Напоминания (в т.ч. при экране off)',
                    'Код семьи и общие задачи',
                  ]
                : const [
                    '1 senior + 2 caregivers',
                    'Voice assistant (no API keys)',
                    'SOS + location to family in-app',
                    'Reminders (including screen off)',
                    'Family code & shared tasks',
                  ],
            selected: plan == 'family_trial',
            onSelect: () async {
              await settings.setSubscriptionPlan('family_trial');
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                      ru ? 'Пробный период активен' : 'Trial active',
                    ),
                  ),
                );
                Navigator.pop(context);
              }
            },
          ),
          const SizedBox(height: 12),
          _PlanCard(
            title: ru ? 'Семья' : 'Family',
            price: ru ? '990 ₽ / мес' : '\$14.99 / mo',
            selectLabel: ru ? 'Выбрать' : 'Select',
            selectedLabel: ru ? 'Выбрано' : 'Selected',
            features: ru
                ? const [
                    'Всё из пробного',
                    'Облако семьи (SOS, напоминания, задачи)',
                    'Приоритет: push-алерты (в обновлениях)',
                    'Поддержка семьи',
                  ]
                : const [
                    'Everything in trial',
                    'Family cloud (SOS, reminders, tasks)',
                    'Priority: push alerts (rolling out)',
                    'Family support',
                  ],
            selected: plan == 'family',
            highlight: true,
            onSelect: () async {
              await settings.setSubscriptionPlan('family');
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                      ru
                          ? 'Тариф «Семья» выбран. Оплата через магазин приложений подключается.'
                          : 'Family plan selected. Store billing is being connected.',
                    ),
                  ),
                );
                Navigator.pop(context);
              }
            },
          ),
          const SizedBox(height: 20),
          Text(
            ru
                ? 'Не замена врачу и не 112. SOS уведомляет ваши контакты и семью в приложении. SMS — подтвердите «Отправить».'
                : 'Not medical care and not emergency dispatch. SOS notifies your contacts and family in-app. SMS requires tapping Send.',
            style: TextStyle(
              fontSize: 13,
              color: Colors.black.withValues(alpha: 0.5),
            ),
          ),
        ],
      ),
    );
  }
}

class _PlanCard extends StatelessWidget {
  const _PlanCard({
    required this.title,
    required this.price,
    required this.features,
    required this.onSelect,
    required this.selectLabel,
    required this.selectedLabel,
    this.selected = false,
    this.highlight = false,
  });

  final String title;
  final String price;
  final List<String> features;
  final VoidCallback onSelect;
  final String selectLabel;
  final String selectedLabel;
  final bool selected;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: selected || highlight
              ? const Color(0xFFE53935)
              : const Color(0xFFEEEEF0),
          width: selected ? 2 : 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 6),
          Text(
            price,
            style: const TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w800,
              color: Color(0xFFE53935),
            ),
          ),
          const SizedBox(height: 12),
          for (final f in features)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('✓  ', style: TextStyle(fontWeight: FontWeight.w800)),
                  Expanded(child: Text(f, style: const TextStyle(fontSize: 15))),
                ],
              ),
            ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: onSelect,
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFFE53935),
                minimumSize: const Size.fromHeight(48),
              ),
              child: Text(selected ? selectedLabel : selectLabel),
            ),
          ),
        ],
      ),
    );
  }
}
