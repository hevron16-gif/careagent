# CareAgent (Заботливый)

Голосовой ИИ-помощник для пожилых и ухаживающих: **Grok (xAI)** + **ElevenLabs**, память, лекарства, SOS, панель ухаживающего.

## MVP брифа (внедрено)

- Голос + Grok, речь «для возраста», дисклеймер про врача
- Лекарства: «принял» / «не сейчас», отчёт врачу
- Показатели: «давление 130 на 80», сахар
- SOS: контакты, гео (если разрешено), SMS
- Проверка «вы в порядке?» при долгой неактивности
- Антифрод по фразам, «хватит напоминать»
- Ориентация: «какой сегодня день»
- Панель ухаживающего (статус, сводка, задачи)
- Onboarding: язык, имя, семья, SOS-контакт

## Возможности

- **Grok API** — все текстовые и голосовые сообщения уходят в `https://api.x.ai/v1/chat/completions`
- Ответ **текстом и голосом** (TTS)
- **Контекст диалога** (Hive, до ~60 реплик) + факты о семье
- Onboarding, документы (OCR), виртуальная карта (stub), RU/EN
- Офлайн-fallback, если ключ не задан или API недоступен

## Настройка Grok + ElevenLabs

1. **Grok:** [console.x.ai](https://console.x.ai) → `XAI_API_KEY`
2. **ElevenLabs (голос):** [elevenlabs.io](https://elevenlabs.io) → API Key  
   Голоса: Rachel / Adam / Bella / Antoni (multilingual, RU+EN)
3. В приложении **🔑** — вставьте оба ключа и выберите голос  
   **или** при запуске:

```powershell
cd C:\Users\User\Desktop\create\careagent
flutter run -d chrome `
  --dart-define=XAI_API_KEY=xai-your-key `
  --dart-define=ELEVENLABS_API_KEY=your-eleven-key
```

Модель Grok по умолчанию: `grok-4.5`.  
Без ElevenLabs — системный TTS. В **Chrome** ElevenLabs может не работать из‑за CORS; на Windows/Android — нормально.

> Ключи в web-клиенте видны в бандле — для продакшена нужен сервер-прокси.

## Запуск

```powershell
cd C:\Users\User\Desktop\create\careagent
flutter pub get
flutter run -d chrome
# или windows / android, если toolchain установлен
```

## Тесты

```powershell
flutter test
flutter analyze
```
