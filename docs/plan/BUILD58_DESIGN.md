> Дизайн сборки 58 (реализм звучания), 2 декабря 2026. Вход для плана менеджера вместе с [исследованием архитектора](BUILD58_SOUND_RESEARCH.md) и [отчётом аналитика](BUILD58_ANALYST.md).

# Сборка 58: UX реалистичного звука

Я прочитал BUILD58_SOUND_RESEARCH.md, DESIGN.md, DESIGN_SYSTEM_RU.md, Theme.swift и текущие экраны звука. Файлы не менял.

Дизайн опирается на готовые компоненты: `holdToPreview`, `ABCompare`, `LuzNotice`, `CapsuleLabel`, `LoadingSkeleton`, `IconButton(isOn:)`. Расчёт под ширину 375 pt с полями 16 pt.

**Три правила**
1. **Совместимость.** `nil` значит «классика, звук не меняется ни в одном сэмпле». Старая песня показывает «По сетке» и «Студия: выкл.» и звучит как раньше. Каждое касание отменяется одной отменой.
2. **Всё на iPhone.** Исполнение, микс и хэндпан считаются на iPhone, слышны сразу и ничего не стоят. Живая игра не меняется: исполнение действует только при воспроизведении и экспорте, поэтому экспорт звучит так же, как прослушивание. Claude только выбирает значения в планах, которые уже существуют.
3. **Цвет.** Мята означает действие и фокус. Бейджи нейтральные (`CapsuleLabel`, muted). Ошибки коралловые и всегда идут с символом и текстом.

## 1. Исполнение (Подложка)

**Где.** `BackingSheet`, строка сразу под «Версией» (энергией). Она относится к выбранной части. Значение для всей песни задаётся на странице «Песня» и в Настройках.
- `SectionBacking.feel == nil` значит «как у песни».
- `Project.feel == nil` значит «По сетке».

**Раскладка сверху вниз:**
1. части;
2. Версия;
3. **Исполнение**: 4 сегмента по 72 pt и кнопка A/B 44 pt;
4. подпись, если часть отличается от песни;
5. страницы.

| Значение | RU | EN | VoiceOver value (RU / EN) |
|---|---|---|---|
| none | По сетке | On the grid | «Точно по сетке, как раньше» / "Exactly on the grid, as before" |
| light | Слегка | Light | «Чуть гуляют время и сила» / "Slight timing and velocity drift" |
| natural | Живо | Natural | «Снейр чуть позади, аккорды раскатываются» / "Snare a touch behind, chords roll" |
| loose | Свободно | Loose | «Шире разброс, ленивый бой» / "Wider drift, lazy strum" |

Подпись «Как написано» уже занята энергией (`SectionEnergy.normal`), поэтому вариант «без исполнения» называется «По сетке».

**Прослушивание**
- **Касание** выбирает вариант и зацикливает часть, как при выборе баса.
- **Удержание сегмента** 0,35 с играет 4 такта с этим исполнением, отпускание останавливает. Для этого `StudioSegments` получает `onHold`.
- **A/B** разворачивает `ABCompare` на месте строки: «A · По сетке» / «B · Живо» ("A · On the grid" / "B · Natural"). Обе стороны играют с одного такта. Стоп сворачивает сравнение.

**Подписи**
- Своё значение у части: «Своё для «Припева» · Как у песни» / "Own feel for “Chorus” · Use the song's". «Как у песни» — ссылка высотой 44 pt.
- Подсказка по ритму, без сети: «Для лоу-фая обычно «Свободно»» [Взять] / "Lo-fi usually plays Loose" [Use].
- Страница «Песня»: меню «Исполнение песни: Живо» / "Song feel: Natural". Подвал меню: «Все части возьмут это исполнение» / "Every part takes this feel".
- В `PartCard` появляется капсула с символом `hand.raised`, но только у частей со своим значением.

**Состояния**
- Пустая часть: «Здесь пока нечего играть. Исполнение сработает, когда появятся аккорды или бит.» / "Nothing plays here yet. The feel applies once there are chords or a beat."
- Во время записи строка заблокирована, как `TrackSoundButton`.
- Загрузки и ошибок нет: расчёт мгновенный.

**Claude.** В `BackingPlan.Part` добавляется поле `feel`. В превью композитора и «Сменить стиль» строка части выглядит так: «Куплет: Лоу-фай · Корень · Бой · Свободно, бой лениво».

Пресеты по жанру без сети:
- По сетке: techno, chiptune.
- Слегка: trap, drill, house, garage, dnb, phonk, synthwave, bass, electro.
- Живо: pop, rnb, rock, funk, reggaeton, afro, boomBap, westCoast, jersey.
- Свободно: lofi, jazz, acoustic, world.

В «Вашем стиле» появляется категория «Исполнение» / "Feel". В сводку для Claude попадает, например: «обычно «Свободно», бой лениво».

## 2. Бой на фактуре

**Где.** «Подложка › Фактура», строка «Бой».

**Картинка 96×28**
- Удар вниз: косая лесенка из 6 точек снизу вверх.
- Удар вверх: 3–4 точки сверху вниз.
- Наклон показывает скорость руки при текущем темпе, яркость точки — силу.
- Над ударами стрелки ↓ ↑ кеглем 11 pt.

**Рука.** У выбранного «Боя» раскрывается ряд «Рука»: «Чётко / Обычно / Лениво» ("Tight / Normal / Lazy"). Рядом моноширинным шрифтом: «≈ 32 мс на 6 струн».

**VoiceOver:** «Бой: вниз, вниз, вверх, вверх, вниз, вверх. Рука обычная, около 32 мс.»

**Состояния.** При «По сетке» сила ровная, наклон остаётся. Невыбранный бой рисуется серым.

## 3. Инструмент: студия или синтез

**`TrackSoundPicker`.** Под именем звука стоят бейджи. Палитры «Классика / Тёплый / Яркий» остаются. Если песня играет прежним роялем, показывается `LuzNotice(.info)`: «Есть студийная запись: 3 слоя силы, долгий хвост.» [Послушать] [Обновить] / "A studio recording is available: 3 velocity layers, a long tail." [Listen] [Update]. Удержание на «Послушать» даёт A/B.

**`SoundBankView`**
- Разделы: «Записанные» / "Recorded", «Модели на iPhone» / "Modeled on this iPhone", «Синтез» / "Synth".
- Подвал «Записанных»: «Тихая нота звучит мягче, а не только тише.» / "Soft notes sound softer, not just quieter."
- Строка слева направо: обложка 52 pt, имя, бейджи, прослушивание 44 pt, звезда. Бейджи: «Запись · 3 слоя · 4 МБ», «Модель · 0 МБ», «Синтез · 0 МБ».

**Загрузка.** Советую положить пианино v2 и нейлон v2 прямо в IPA (не больше +6 МБ). Если пакеты всё же уйдут в On-Demand Resources, кнопка прослушивания меняется так:

| Состояние | Кнопка 44 pt | Бейдж (RU / EN) |
|---|---|---|
| нет на iPhone | `arrow.down.circle` | «Скачать · 4 МБ» / "Download · 4 MB" |
| скачивается | кольцо прогресса, касание отменяет | «46 %» |
| готово | `speaker.wave.2` | «Готово» / "Ready" |
| ошибка | `exclamationmark.arrow.circlepath`, коралл | «Не скачалось · Повторить» / "Failed · Retry" |

**Без сети**
- Нескачанные строки неактивны. Сверху: «Нет интернета. Встроенные записи и синтез работают.» / "Offline. Built-in recordings and synths still work."
- Песня, которой не хватает пакета, играет прежним роялем: «Рояля v2 нет на этом iPhone — играет прежний. Скачать 4 МБ» / "Piano v2 isn't on this iPhone; the previous one plays. Download 4 MB". То же предупреждение показывается в Экспорте.

**Подготовка и ошибка**
- Пока инструмент готовится: «Готовлю инструмент…» (строка уже есть).
- Запись не открылась: «Запись не открылась. Играет прежний звук.» / "The recording didn't open. The previous sound plays."

## 4. Сведение как в студии

**Где**
- В шапке Микшера декоративный значок «STEREO» заменяется кнопкой 44 pt с символом `music.note.house` (`IconButton(isOn:)`). До первого открытия на ней точка, value «новое».
- В меню мастера появляется пункт «Сведение как в студии…».
- Открывается шторка `.medium/.large`.

**Раскладка сверху вниз**
1. Переключатель «Сведение как в студии» / "Studio mix". Подпись: «Общая комната, мягкая склейка и лимитер. Ноты и уровни дорожек не меняются.» / "One room, gentle glue and a limiter. Notes and track levels stay as they are."
2. «Комната» / "Room": «Сухо / Немного / Просторно» ("Dry / A little / Spacious"). По умолчанию выбирается по жанру. Посылы, которые музыкант уже выставил в «Эффектах», не трогаем.
3. «Склейка» / "Glue": переключатель и «2:1 · −2 дБ».
4. «Лимитер −1 dBFS»: это тот же флаг `masterFX.limiter`. LED-метр «срезает 1,5 дБ» работает только во время игры.
5. «Ширина» / "Width": «Узко / Обычно / Широко». В 58 она разводит панораму по ролям. Стерео отдельных голосов придёт с C3.
6. Сравнение `ABCompare`: «A · Без студии» / «B · Студия» ("A · Without" / "B · Studio"). Под ним: «Громкость выровнена: обе −14,2 LUFS» / "Loudness matched: both −14.2 LUFS".
7. Подвал: «Одна отмена возвращает прежний звук. Экспорт звучит так же.» / "One Undo brings the previous sound back. Export sounds the same."

**Состояния**
- Новая песня: включено по Настройкам.
- Старая песня (`studioMix == nil`): выключено, плюс `LuzNotice`: «Эта песня звучит как раньше. Послушайте «Студию» и включите, если нравится.» / "This song sounds as before. Listen to Studio and turn it on if you like it."
- Идёт выравнивание громкости: `LoadingSkeleton` «Выравниваю громкость…» / "Matching loudness…".
- Выровнять не удалось: «Не удалось выровнять громкость — сравнение без выравнивания.» [Повторить].
- Пустая песня: A/B неактивно, подпись «Добавьте аккорды или бит, чтобы сравнить.» / "Add chords or a beat to compare."

## 5. Хэндпан

**Звук**
- `FactoryInstrument.handpan`: модальный синтез, 0 МБ, в разделе «Модели».
- В `ScalePickerView` под разделом «Хэндпан» появляется переключатель «Звук хэндпана на мелодии» / "Handpan sound on the melody". При первом выборе строя он включён.
- Если фактура «Рябь хэндпана» играет другим звуком: «Рябь играет звуком «Рояль». Поставить хэндпан?» [Поставить] / "The ripple plays with Piano. Use the handpan?" [Use].

**Карта `HandpanMapView`** (и в Jam, и в клавиатуре `InstrumentKeyboard`)
- **Сила по точке касания:** центр поля ≈ 112, край ≈ 44, кривая квадратичная.
- **Кольцо «сладкой точки»:** тонкая линия на 55 % радиуса поля.
- **Касание:** видна точка контакта, поле заливается мятой от 35 до 100 % по силе. Градиент заранее посчитан, без размытия. Сила хаптики тоже по силе удара.
- **Скольжение** не даёт повторного удара. Превью (`interactive: false`) не меняются.
- **Переключатель** «Сила по касанию» / "Touch strength" стоит в подвале `JamScaleSurface` рядом со «Звуками аккорда». Когда он выключен, сила 100, как в 57.
- **VoiceOver:** подсказка «Ближе к центру — громче» / "Closer to the centre is louder". Активация играет с силой 88. Действия «Тихо» / «Сильно» ("Soft" / "Strong").

## 6. Настройки

Новый раздел «Звук новых песен» / "Sound for new songs":
- «Сведение как в студии» (включено);
- «Исполнение» (Живо);
- «Сила по касанию»;
- «Звуковые пакеты · 6 МБ» [Удалить скачанные] — только если пакеты скачиваются по требованию.

Подвал: «Старые песни звучат как раньше: новое включается в их Микшере и Подложке.» / "Older songs keep their sound: turn the new options on in their Mixer and Backing."

## 7. Доступность

- **Цели не меньше 44 pt:** сегменты, A/B (48 pt), кнопка загрузки, «Рука», кнопка студии. Поля хэндпана уже не меньше 44 pt.
- **Кегль не меньше 11 pt** (caption2): бейджи, стрелки боя, показания.
- **Не только цвет:** выбор показан шайбой и `.isSelected`; студия — заливкой символа и value «Вкл./Выкл.»; ошибка — символом и текстом.
- **Крупный шрифт:** в размерах доступности сегменты исполнения и комнаты становятся `Picker` в `luzForm`.
- **Reduce Motion:** у хэндпана нет вспышки, остаётся только заливка.
- **Примеры меток:** «Исполнение, Живо, выбрано»; «Скачать Рояль, 4 МБ», value «46 процентов»; «Сведение как в студии, вкл.».

## 8. Графика

Префикс из сборки 57: matte graphite #0E0F12, ivory hairlines, one lime #D8F780 accent, no text.
- `instrument-handpan` (1024²): *Top-down hairline handpan, eight oval tone fields around a ding, one field's centre glowing lime with two faint ripples.*
- `studio-mix` (1536×1024, показ 120 pt): *Four thin ivory lanes flowing into one rounded room outline, a single lime ceiling line just under the top edge.*
- `whatsnew-58`: *A grid of ivory dots where one row sways off the grid in a gentle human wave, led by one lime dot.*

## 9. Идентификаторы

- **Подложка:** `backing.feel.0…3`, `backing.feel.compare`, `backing.feel.a`, `backing.feel.b`, `backing.feel.stop`, `backing.feel.reset`, `backing.feel.suggest`, `backing.song-feel`, `backing.card.N.feel`, `backing.strum.figure`, `backing.strum.hand.0…2`, `backing.texture.handpan-sound`.
- **Звук:** `sound.badge`, `sound.upgrade`, `sound.missing-pack`, `sound-bank.recorded.<id>`, `sound-bank.modeled.<id>`, `sound-bank.synth.<id>`, `sound-bank.download.<id>`, `sound-bank.retry.<id>`, `sound-bank.offline`.
- **Микшер:** `mixer.studio`, `studio-mix.toggle`, `studio-mix.room.0…2`, `studio-mix.glue`, `studio-mix.limiter`, `studio-mix.width.0…2`, `studio-mix.a`, `studio-mix.b`, `studio-mix.stop`, `studio-mix.level`, `studio-mix.offer`.
- **Хэндпан:** `jam.scale.touch-strength`, `scale.handpan-sound`. Существующие `handpan.ding` и `handpan.tone.N` остаются.
- **Настройки:** `settings.sound.studio-mix`, `settings.sound.feel`, `settings.sound.touch`, `settings.sound.packs`. «Ваш стиль»: `style.feel`.

## 10. Что резать первым

1. Загрузку по требованию: положить пакеты в IPA.
2. «Ширину»: отложить до C3.
3. LED-метр лимитера.
4. Кнопку A/B у исполнения: оставить удержание.
5. Ряд «Рука» у боя: оставить картинку и значение «Обычно».
6. Меню «Исполнение песни»: оставить только Настройки.
7. Арт `studio-mix` и `whatsnew-58`.

**Не резать:** `nil` как классику, сегменты исполнения, переключатель студии со сравнением при равной громкости, звук хэндпана и силу по касанию.

Файлы, на которые опирается дизайн: /home/user/la-grilla/Features/BackingViews.swift, /home/user/la-grilla/Features/TrackSoundPicker.swift, /home/user/la-grilla/Features/SoundBankView.swift, /home/user/la-grilla/Features/MixerView.swift, /home/user/la-grilla/Features/Build57Views.swift, /home/user/la-grilla/Features/JamScaleSurface.swift, /home/user/la-grilla/Features/Editors.swift, /home/user/la-grilla/Features/ClaudeComposerView.swift, /home/user/la-grilla/App/DesignSystem.swift.
