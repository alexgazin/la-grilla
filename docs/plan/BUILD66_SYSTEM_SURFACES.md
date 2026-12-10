# Сборка 66 · K: онбординг, системные поверхности, экспорт

Источник: [«Гайдлайны музыкальных приложений, декабрь 2026»](../../reports/Гайдлайны%20музыкальных%20приложений%20декабрь%202026.md), разделы «Онбординг и пустые состояния», «Системные поверхности» и план P1/P2. Группа K, 10 декабря 2026.

## 1. Что сделано

| Пункт отчёта | Было | Стало |
|---|---|---|
| Первый звук за секунды | Первый запуск открывал лист «С чего начнём?» (`GettingStartedView`) поверх молчащего демо | Первый запуск (`FirstRunPolicy`) открывает уже играющую «Поп в четыре аккорда» (I–V–vi–IV в C). Над сеткой карточка `FirstRunCard`: четыре заготовки, Play/Stop и «Другие способы начать» (тот же лист 60). Автостарт не включается, если играет музыка другого приложения или работает VoiceOver |
| Шаблоны | «Стартовый грув», «Трек за минуту», биты по жанрам в `NewProjectView` | Плюс четыре заготовки песни (`SongStarters`): поп, лоу‑фай, 12‑тактовый блюз, баллада. Все локальные и редактируемые |
| Пустые состояния учат действием | В пустой части есть кнопки «Первый аккорд», «Бит», Claude и т. д. | Плюс строка из трёх прогрессий в тональности песни (`StarterProgressionRow`). Одно касание записывает по аккорду на такт (одна отмена) и сразу играет |
| TipKit | Свои одноразовые подсказки жестов (`CoachTipBanner`, U24) | `Tips.configure` один раз в `LaGrillaApp.init`. Четыре момента (`StudioTips.swift`): первый аккорд, луп, Claude, экспорт. Подсказки идут по одной и не чаще раза в час. Подсказки U24 ждут, пока видна подсказка момента |
| Микрофон при первой записи | Уже спрашивался только при записи | Перед системным запросом один экран с единственной кнопкой «Продолжить» (`MicrophonePrimer.swift`), без «Разрешить» и без «Не сейчас». Все точки записи спрашивают через `MicrophoneAccess.request()` |
| Уведомления, речь | Уведомления: после первого «Свернуть» у стемов. Речь: локальная, нужен только микрофон | Без изменений: правило соблюдено |
| App Shortcuts | Пять ярлыков, фразы только на английском | Семь ярлыков: добавлены «Новая песня» (с выбором заготовки) и «Включи мою песню». Русские фразы в `AppShortcuts.strings` |
| «Сейчас играет» | Play/Pause/Stop, название, длительность | Плюс «следующая/предыдущая часть» (`SectionNavigation`) и название части рядом с именем приложения |
| Ретроактивная запись | Пэды: «Оставить последние 4 такта», спрятано в меню Jam | Клавиши: «Оставить сыгранное» (`NoteCaptureBuffer`, 5 минут памяти) в клавиатуре. Добавляет последний проход части одной правкой |
| Экспорт «сначала локально» | Микс WAV/AAC, стемы, MIDI, DAW, DAWproject, MusicXML, рингтон, PDF «Лист для группы» (аккорды по тактам с названиями частей), видео 9:16 | Всё уже было. Подсказка экспорта называет все форматы |

## 2. Почему нет новых таргетов (контрол, Live Activity, «Поделиться»)

Генератор (`scripts/generate_project.py`) умеет добавить таргет расширения: так он уже собирает `SoundPackDownloader` под `GRILLA_ASSET_PACKS=YES`. Мешает не генератор, а выпуск и подпись:

1. `scripts/release/audit_release.py:109` требует, чтобы в архиве не было ни `PlugIns`, ни `Extensions`, пока `GRILLA_ASSET_PACKS` выключен. Это проверка выпуска, которую ведёт владелец.
2. Тестовая IPA собирается без подписи, и тестировщики переподписывают её своими бесплатными Apple ID. Каждый `.appex` занимает отдельный App ID, а у бесплатной команды их не больше 10 за 7 дней. Если переподпись расширения не удастся, тестировщик не установит приложение целиком.
3. Расширению «Поделиться» нужна App Group, чтобы передать файл приложению. Личные (бесплатные) команды не поддерживают App Groups. Платного аккаунта у владельца пока нет.
4. CI (`.github/workflows/ios.yml`) собирает только `build-for-testing` по умолчанию. Таргет за флагом CI бы не собирал, и ошибка компиляции в нём жила бы незамеченной.

Решение: все системные поверхности без нового таргета сделаны (раздел 1). Для расширений ниже точный план, который включается одним флагом, когда появится платный аккаунт.

## 3. Временный путь (работает уже сейчас, без таргетов)

- **Пункт управления:** «Добавить элемент управления» → «Быстрые команды» → «Записать идею». Это App Shortcut из `LaGrillaShortcuts`, он открывает голосовую запись.
- **Кнопка действия и экран блокировки:** тот же App Shortcut. «Новая песня» и «Включи мою песню» работают так же.
- **Siri и Spotlight:** фразы на EN и RU, например «Запиши идею в La Grilla» или «Начни песню «Блюз в 12 тактов» в La Grilla».
- **Поделиться:** «Открыть в La Grilla» из листа «Поделиться» для аудио и видео уже работает через `CFBundleDocumentTypes` и `onOpenURL` (61 · T, «Любая песня»; App/Info.plist, `LaGrillaApp`).

## 4. План расширений (флаг `GRILLA_SYSTEM_SURFACES=YES`)

### 4.1 Таргет `LaGrillaWidgets` (WidgetKit + ActivityKit + AppIntents)

- `Extensions/LaGrillaWidgets/LaGrillaWidgetsBundle.swift`: `@main struct LaGrillaWidgets: WidgetBundle { RecordIdeaControl(); RecordingLiveActivity() }`.
- **Контрол «Записать идею»:**
  - `ControlWidget` с `StaticControlConfiguration(kind: "com.alexgazin.LaGrilla.record-idea")` и `ControlWidgetButton(action: RecordIdeaIntent())`, подпись «Записать идею», символ `mic`.
  - `App/LaGrillaIntents.swift` входит в оба таргета. У `RecordIdeaIntent` `openAppWhenRun = true`, поэтому `perform` выполняется в процессе приложения и App Group не нужна.
- **Live Activity записи:**
  - `App/RecordingActivity.swift` входит в оба таргета: `struct RecordingActivityAttributes: ActivityAttributes { struct ContentState: Codable, Hashable { var startedAt: Date; var paused: Bool }; var songName: String }`.
  - Приложение вызывает `Activity.request(attributes:content:pushType: nil)` при старте записи в `AudioTakeController.start` и `VoiceCaptureController.start`, если `ActivityAuthorizationInfo().areActivitiesEnabled`. Пауза обновляет активность, окончание вызывает `end(nil, dismissalPolicy: .immediate)`.
  - Виджет: `ActivityConfiguration(for: RecordingActivityAttributes.self)` с `Text(timerInterval:)` на экране блокировки. В Dynamic Island: `compactLeading` — `mic.fill`, `compactTrailing` — таймер, `minimal` — `mic.fill`. Учтены раскладки ограниченной ширины (октябрь 2026).
  - Кнопка «Стоп» вызывает `Button(intent: StopRecordingIntent())`, где `StopRecordingIntent: LiveActivityIntent` выполняется в приложении и вызывает `Session.finishTake()`.
- **Info.plist приложения:** `NSSupportsLiveActivities = YES`.

### 4.2 Таргет `LaGrillaShare` (только с платным аккаунтом)

- `NSExtensionPointIdentifier = com.apple.share-services`. `NSExtensionActivationRule`: аудио, `public.midi-audio`, MusicXML и проект `.grillapack`.
- Файл кладётся в `group.com.alexgazin.LaGrilla/Inbox`. Приложение забирает его при запуске тем же путём импорта, что и `onOpenURL`.
- Entitlements: `com.apple.security.application-groups` для приложения и для расширения.

### 4.3 Генератор

По образцу блока `ASSET_PACKS` в `scripts/generate_project.py`:

- `PBXNativeTarget` с `productType = com.apple.product-type.app-extension` и свой `Info.plist` с `NSExtension`.
- `PBXCopyFilesBuildPhase` «Embed Foundation Extensions» (`dstSubfolderSpec = 13`), `PBXTargetDependency` и `PBXContainerItemProxy`.
- Общие исходники (`LaGrillaIntents.swift`, `RecordingActivity.swift`) получают build file в обоих таргетах.
- Bundle id: `com.alexgazin.LaGrilla.Widgets` и `com.alexgazin.LaGrilla.Share`.

### 4.4 Проверки

- `audit_release.py`: при флаге разрешить ровно `PlugIns/LaGrillaWidgets.appex` (и `LaGrillaShare.appex`), проверить префикс bundle id и наличие `NSSupportsLiveActivities`. Без флага правило остаётся прежним.
- CI: вторая задача `build-for-testing` с `GRILLA_SYSTEM_SURFACES=YES`, чтобы код расширений компилировался в каждом PR.
- Тесты:
  - доменный тест кодирования `ContentState`;
  - UI‑тест старта активности через фикстуру `--recording-activity` (сам экран блокировки XCTest не видит);
  - контрол проверяется вручную на устройстве (Пункт управления недоступен XCTest).

## 5. Проверка сборки 66 · K

- Домен: `Build66FirstRunTests`, 22 теста (25 случаев: один тест параметризован по четырём заготовкам).
- UI: `UITests/Build66OnboardingUITests.swift`, 8 тестов. Каждый включает свой флаг: `--first-run`, `--starter-progressions`, `--tipkit`, `--mic-primer`.
- Без этих флагов UI‑тесты стартуют как раньше. Тесты 60 (`--show-welcome`) не менялись.
