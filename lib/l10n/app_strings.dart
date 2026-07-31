/// Lightweight i18n for US-first CareAgent: English, Spanish, Russian.
class AppStrings {
  AppStrings(this.lang);

  /// 'en' | 'es' | 'ru'
  final String lang;

  factory AppStrings.ofLang(String code) {
    final c = code.toLowerCase();
    if (c == 'es' || c == 'ru') return AppStrings(c);
    return AppStrings('en');
  }

  /// Backward-compatible factory used across the app.
  factory AppStrings.of(bool isRu) => AppStrings(isRu ? 'ru' : 'en');

  bool get isRu => lang == 'ru';
  bool get isEs => lang == 'es';
  bool get isEn => lang == 'en';

  String _t(String en, {String? es, String? ru}) {
    switch (lang) {
      case 'ru':
        return ru ?? en;
      case 'es':
        return es ?? en;
      default:
        return en;
    }
  }

  /// Consumer brand (sales). Package id stays com.careagent.app.
  String get appName => _t('Near', es: 'Cerca', ru: 'Рядом');
  String get appSubtitle => _t(
        'Family care · SOS · reminders',
        es: 'Cuidado familiar · SOS · recordatorios',
        ru: 'Забота о близких · SOS · напоминания',
      );

  String get sos => 'SOS';
  String get sosSubtitle => _t(
        'Press if you need help',
        es: 'Pulse si necesita ayuda',
        ru: 'Нажмите, если нужна помощь',
      );
  String get chatHint => _t(
        'Type a message…',
        es: 'Escriba un mensaje…',
        ru: 'Напишите сообщение…',
      );
  String get listening => _t(
        'Listening… speak now',
        es: 'Escuchando… hable ahora',
        ru: 'Слушаю… говорите',
      );
  String get agentActive => _t(
        'Here with you · voice + memory',
        es: 'Con usted · voz + memoria',
        ru: 'С вами · голос + память',
      );
  String get agentOffline => _t(
        'No internet · reminders & SOS still work',
        es: 'Sin internet · recordatorios y SOS siguen',
        ru: 'Нет сети · напоминания и SOS работают',
      );
  String get micOff => _t(
        'Microphone off',
        es: 'Micrófono apagado',
        ru: 'Микрофон выключен',
      );
  String get tasks => _t('Tasks', es: 'Tareas', ru: 'Задачи');
  String get reminders =>
      _t('Reminders', es: 'Recordatorios', ru: 'Напоминания');
  String get documents =>
      _t('Documents', es: 'Documentos', ru: 'Документы');
  String get card => _t('Card', es: 'Tarjeta', ru: 'Карта');
  String get empty => _t('Empty', es: 'Vacío', ru: 'Пока пусто');
  String get close => _t('Close', es: 'Cerrar', ru: 'Закрыть');
  String get cancel => _t('Cancel', es: 'Cancelar', ru: 'Отмена');
  String get next => _t('Next', es: 'Siguiente', ru: 'Далее');
  String get skip => _t('Skip', es: 'Omitir', ru: 'Пропустить');
  String get done => _t('Done', es: 'Listo', ru: 'Готово');
  String get add => _t('Add', es: 'Añadir', ru: 'Добавить');
  String get gallery => _t('Gallery', es: 'Galería', ru: 'Галерея');
  String get camera => _t('Camera', es: 'Cámara', ru: 'Камера');
  String get familyTasks =>
      _t('Family tasks', es: 'Tareas familiares', ru: 'Задачи семьи');
  String get payStub =>
      _t('Pay (demo)', es: 'Pagar (demo)', ru: 'Оплатить (демо)');
  String get balance => _t('Balance', es: 'Saldo', ru: 'Баланс');
  String get virtualCard =>
      _t('Virtual card', es: 'Tarjeta virtual', ru: 'Виртуальная карта');
  String get onboardingTitle =>
      _t('Welcome', es: 'Bienvenido', ru: 'Добро пожаловать');

  String get typeBill => _t('Bill', es: 'Factura', ru: 'Счёт');
  String get typeRx =>
      _t('Prescription', es: 'Receta', ru: 'Рецепт');
  String get typeOther =>
      _t('Document', es: 'Documento', ru: 'Документ');

  // —— Multi-device & smart home ——
  String get devices =>
      _t('Devices', es: 'Dispositivos', ru: 'Устройства');
  String get smartHome =>
      _t('Smart home', es: 'Hogar inteligente', ru: 'Умный дом');
  String get language =>
      _t('Language', es: 'Idioma', ru: 'Язык');
  String get pairDevice =>
      _t('Pair device', es: 'Vincular dispositivo', ru: 'Сопрячь устройство');
  String get householdCode =>
      _t('Household code', es: 'Código del hogar', ru: 'Код семьи');
  String get thisDevice =>
      _t('This device', es: 'Este dispositivo', ru: 'Это устройство');
  String get linkedDevices =>
      _t('Linked devices', es: 'Dispositivos vinculados', ru: 'Связанные устройства');
  String get roleSenior =>
      _t('Senior', es: 'Adulto mayor', ru: 'Подопечный');
  String get roleCaregiver =>
      _t('Caregiver', es: 'Cuidador', ru: 'Ухаживающий');
  String get roleTablet =>
      _t('Home tablet', es: 'Tableta del hogar', ru: 'Планшет дома');
  String get generateCode => _t(
        'Create household code',
        es: 'Crear código del hogar',
        ru: 'Создать код семьи',
      );
  String get enterCode => _t(
        'Enter code from another device',
        es: 'Ingrese el código de otro dispositivo',
        ru: 'Введите код с другого устройства',
      );
  String get connect =>
      _t('Connect', es: 'Conectar', ru: 'Подключить');
  String get disconnect =>
      _t('Unlink', es: 'Desvincular', ru: 'Отвязать');
  String get providers =>
      _t('Providers', es: 'Proveedores', ru: 'Провайдеры');
  String get lights => _t('Lights', es: 'Luces', ru: 'Свет');
  String get thermostat =>
      _t('Thermostat', es: 'Termostato', ru: 'Термостат');
  String get locks => _t('Locks', es: 'Cerraduras', ru: 'Замки');
  String get plugs => _t('Plugs', es: 'Enchufes', ru: 'Розетки');
  String get turnOn => _t('On', es: 'Encender', ru: 'Вкл');
  String get turnOff => _t('Off', es: 'Apagar', ru: 'Выкл');
  String get demoMode => _t(
        'Demo mode (no cloud account)',
        es: 'Modo demo (sin cuenta en la nube)',
        ru: 'Демо (без облачного аккаунта)',
      );
  String get usMarketHint => _t(
        'For families: senior voice help, SOS to loved ones, medicine reminders.',
        es: 'Para familias: voz, SOS a seres queridos, recordatorios de medicinas.',
        ru: 'Для семьи: голос, SOS близким, напоминания о лекарствах.',
      );
}
