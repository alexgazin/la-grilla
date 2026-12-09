> Отчёт аналитика для сборки 59, 2 декабря 2026. Темы: большая библиотека звуков, голос → MIDI без беты и как конкуренты делают музыку с ИИ. Вход для плана менеджера. Обновлён после уточнения владельца: нужны **полные** библиотеки, а докачку делаем там, где без неё не обойтись.

# Сборка 59: полные библиотеки звуков, голос → MIDI без беты и чем ИИ-конкуренты делают музыку

**На чём основано.** О себе: [README](../../README.md) (сборки 46–58), [рынок](../market/COMPETITORS_2026-12.md), [аналитик 58](BUILD58_ANALYST.md), [исследование звука 58](BUILD58_SOUND_RESEARCH.md), [Claude](../ai/CLAUDE_COMPOSER.md), [замер голоса](../VOICE_HUMAN_BASELINE.md), код (`GrillaKernel.cpp`, `VoiceAnalyzer.swift`, `Resources/FactoryInstruments/manifest.json`). О рынке и лицензиях: веб-поиск 2 декабря 2026, файлы `LICENSE` в репозиториях, размеры файлов по HTTP-заголовкам. Ссылки стоят в тексте.

**Граница честности.**
- У приложения нет ни одного пользователя. Ни одна сборка не прошла приёмку на физическом iPhone.
- Лицензии я проверял по тексту `LICENSE` на конкретном коммите. Юридического заключения нет.
- Длительность звука в VSCO, VCSL, Meta, Virtuosity, Swirly и шести библиотеках Karoryfer измерена по заголовкам файлов. Остальные размеры — оценка, она помечена.
- Метрики голоса ниже — цели. Сейчас они не достигнуты.

## 0. Коротко: ответы на три вопроса

1. **Библиотека.** Предлагаю два яруса.
   - **Ядро в IPA:** около 70 записанных инструментов в лёгкой версии и 8 наборов ударных, примерно +60 МБ. IPA вырастет с ~13 до ~75 МБ.
   - **Полные паки по запросу:** 19 паков, всего ~2,2 ГБ. Внутри каждая нота, все слои силы, все round-robin, релизы и артикуляции.
   - Источники только CC0: Meta Open Sound, VSCO 2 CE, VCSL, Karoryfer, Virtuosity Drums, FreePats.
   - Докачка: Apple-hosted Managed Background Assets (с iOS 26, 200 ГБ входят в членство). Запасной путь — свой хостинг на Cloudflare R2.
   - Дыры в CC0: хор, Rhodes, стил-пан, челеста, эрху и уд. Их закрываем синтезом или своими записями.
2. **Голос → MIDI.** Снять бету можно за одну сборку среднего размера.
   - Модель Spotify Basic Pitch (Apache-2.0, веса ~200 КБ) даёт ноты, онсеты и бенды. Её переносим на C++, без CoreML.
   - Вокруг неё нужны: разбор повторов одной высоты, дубли до 5 минут, тональность и темп, битбокс → барабаны.
   - Критерий «готово»: F1 нот ≥ 0,70 при допуске 50 мс на чужом корпусе. Сейчас 0,55–0,60.
3. **Конкуренты.** Самые заметные (Udio, ElevenLabs, Lyria, ACE-Step) генерируют готовое аудио. Logic, GarageBand, Hookpad, AIVA и BandLab пишут ноты, как мы. Подробности в §1.3.

## 1. Как делают музыку с ИИ, кроме Suno (декабрь 2026)

### 1.1 Пять способов

| Способ | Что выдаёт ИИ | Ноты правятся? | Где работает | Кто так делает |
|---|---|---|---|---|
| **Готовое аудио** (end-to-end) | WAV целиком, часто с вокалом | Нет. Правка — перегенерацией куска | Облако; открытые модели — на GPU | Udio, ElevenLabs Music, Lyria 3, Stable Audio, ACE-Step, YuE |
| **Ноты + сэмплы или модель исполнения** | MIDI или партитура, звучит через библиотеку | Да | На устройстве или в облаке | Logic Session Players, GarageBand Drummer, Hookpad Aria, AIVA, BandLab SongStarter, **La Grilla** |
| **Сборка из человеческих лупов** | Аранжировка готовых записей | Частично: меняются лупы, не ноты | Облако | Soundraw, Mubert, Splice Create, лупы BandLab |
| **Нейро-рендер инструмента или голоса** | Аудио из MIDI или из голоса | Да, на входе MIDI | Десктоп и облако | ACE Studio, Synthesizer V, DDSP |
| **Анализ** | Стемы, MIDI, аккорды, мастер | Результат — правимый MIDI | Облако и устройство | Moises, Samplab, n-Track, Fadr, Dubler 2 |

**Тренд 2026 года — гибриды.**
- [YuE2](https://github.com/multimodal-art-projection/YuE) (сентябрь 2026) сначала пишет правимую партитуру «мелодия + аккорды», потом рендерит её в аудио с вокалом.
- [Moises AI Studio](https://help.moises.ai/hc/en-us/articles/21745204066076-Moises-AI-Studio-Your-All-in-One-AI-Music-Creation-Platform) генерирует партию как аудио, а потом переводит её в MIDI.
- Индустрия идёт к схеме «символьный план → рендер». Мы уже на ней. Разница в том, что рендер у нас сэмплерный, а не нейросетевой.

### 1.2 Продукты

**Готовое аудио**

| Продукт | Что выдаёт | Где | Данные для обучения | Цена |
|---|---|---|---|---|
| Udio | Песни с вокалом. Скачивание [отключено](https://www.digitalmusicnews.com/2025/10/31/udio-downloads-disabled-umg-deal/), курс на [«закрытый сад»](https://www.digitalmusicnews.com/2026/07/17/udio-buydrm-deal-walled-garden/) | Облако | Мировые соглашения и лицензии: [UMG](https://www.prnewswire.com/news-releases/universal-music-group-and-udio-announce-udios-first-strategic-agreements-for-new-licensed-ai-music-creation-platform-302599129.html) (окт. 2025), [WMG](https://www.musicweek.com/labels/read/warner-music-group-signs-ai-licensing-agreement-with-udio/093097) (нояб. 2025), Merlin (янв. 2026), [Kobalt](https://www.musicbusinessworldwide.com/after-universal-warner-and-merlin-deals-now-udio-inks-licensing-agreement-with-kobalt) (апр. 2026). Запуска новой платформы я не нашёл | подписка обещана, цены нет |
| ElevenLabs Music / ElevenMusic | Песни с вокалом, правка по частям; [приложение для iOS](https://techcrunch.com/2026/04/02/elevenlabs-releases-a-new-ai-powered-music-generation-app/) с апреля 2026 | Облако | Лицензии [Merlin и Kobalt](https://musicbusinessworldwide.com/eleven-music-new-ai-rival-to-suno-launches-with-merlin-kobalt-licensing-deals-in-the-bag), артисты включаются сами | коммерческое использование от ~$6 в месяц ([агрегатор](https://invideo.io/blog/ai-music-copyright-comparison/)) |
| Google Lyria 3 и 3 Pro | Клип 30 с в Gemini, до ~3 мин в API; водяной знак SynthID ([Google](https://blog.google/innovation-and-ai/products/gemini-app/lyria-3/), [для разработчиков](https://blog.google/innovation-and-ai/technology/developers-tools/lyria-3-developers/)) | Облако | Не раскрыто | Clip бесплатно в Gemini, API в превью |
| Lyria RealTime / [Magenta RT 2](https://huggingface.co/google/magenta-realtime-2) | Бесконечный поток аудио по подсказкам | RT — облако; MRT2 (2,4 млрд и 230 млн параметров) — локально, ориентир Mac | MRT2: ~71 тыс. часов стоковой музыки. Веса CC BY 4.0, код Apache-2.0 | RT — экспериментальный API |
| Stable Audio Open Small | До 11 с, 44,1 кГц стерео; есть int8 под Arm CPU ([HF](https://huggingface.co/stabilityai/stable-audio-open-small), [анонс](https://stability.ai/news/stability-ai-and-arm-release-stable-audio-open-small-enabling-real-world-deployment-for-on-device-audio-control)) | Телефон | Freesound и FMA под CC0, CC BY и CC Sampling+. Сильнее в эффектах, чем в музыке; вокал не умеет | [Community License](https://stability.ai/license): бесплатно при выручке до $1 млн |
| ACE-Step 1.5 | Песни с вокалом, правка кусков, каверы ([arXiv](https://arxiv.org/abs/2602.00744), [GitHub](https://github.com/ace-step/ACE-Step-1.5)) | GPU от 4 ГБ; XL — от 12 ГБ | «Лицензированные и royalty-free» — только со вторых рук | MIT, бесплатно |
| YuE2 | Партитура в ABC → песня с вокалом, каверы, правка через агента ([GitHub](https://github.com/multimodal-art-projection/YuE)) | GPU 24 ГБ | Не раскрыто | Код Apache-2.0, **веса CC BY-NC 4.0**; коммерция по договору |

**Ноты + звук**

| Продукт | Что выдаёт | Ноты правятся | Где | Данные | Цена |
|---|---|---|---|---|---|
| Logic Session Players (барабаны, бас, клавиши, синт) | Регионы исполнения | После «Convert to MIDI» ([Apple](https://support.apple.com/guide/logicpro-ipad/lpip23a32573/ipados)) | iPad с M-чипом, Mac | «Обучены вместе с лучшими бас-гитаристами с помощью ИИ и сэмплинга» ([Apple](https://apple.com/newsroom/2024/05/logic-pro-takes-music-making-to-the-next-level-with-new-ai-features)) | [$12,99 в месяц](https://www.macrumors.com/2026/01/28/final-cut-pro-and-logic-pro-updated/) |
| GarageBand Drummer | Регионы барабанщика ([Macworld](https://www.macworld.com/article/227220/new-garageband-2-1-for-ios-update-include-live-loops-and-drummer-features.html)) | В приложении; [MIDI не выгрузить](https://discussions.apple.com/thread/252228227) | iPhone | Записи сессионных музыкантов Apple | бесплатно |
| Hookpad Aria | Аккорды и мелодия по контексту | Да, MIDI в платной версии | Веб | Дообучена на базе TheoryTab: 50–80 тыс. разборов песен ([Hooktheory](https://www.hooktheory.com/blog/generative-ai-songwriting/)) | [$14,99 в месяц](https://www.hooktheory.com/pricing) поверх Hookpad $7,99 |
| AIVA | Композиция в MIDI плюс рендер своими библиотеками | Да | Облако и десктоп | Не раскрыто в найденных источниках | €11–49 в месяц; права на трек только в Pro ([агрегатор](https://costbench.com/software/ai-music-generators/aiva/)) |
| BandLab SongStarter | Аккорды, мелодия, бит и бас как MIDI ([Gearnews](https://gearnews.com/introducing-bandlab-songstarter-a-source-for-that-creative-spark)) | Да | Облако, iOS | Не раскрыто | бесплатно |
| Ableton Live 12, генераторы MIDI | Ритм, мелодия, аккорды | Да | Десктоп | **Не ML**: формулы ([Sound On Sound](https://www.soundonsound.com/techniques/ableton-live-12-midi-generators)) | в составе Live |

**Лупы, нейро-рендер, анализ**

| Продукт | Что делает ИИ | Где | Данные | Цена |
|---|---|---|---|---|
| Soundraw | Собирает трек из сэмплов собственных продюсеров ([Soundraw](https://soundraw.io/blog/post/soundraw-revealed-how-our-ai-generates-music)) | Облако | Только своя музыка | $9,99–16,99 в месяц |
| Mubert | Генерирует поток из 3 млн+ человеческих сэмплов 10 тыс. авторов, авторам платят роялти ([Mubert](https://mubert.com/llms.txt)) | Облако, API | Купленные и присланные сэмплы | — |
| Splice Create, Mic | Подбирает «стопки» до 8 сэмплов из 1,9 млн, своё аудио не генерирует ([MusicRadar](https://www.musicradar.com/news/splice-create-stacks)); Mic подбирает под записанный голос ([MBW](https://www.musicbusinessworldwide.com/music-making-platform-splice-adds-mic-feature-to-mobile-app/)) | Облако, iOS | Каталог Splice | подписка Splice |
| ACE Studio 2 | ИИ-голоса (80–140) и ИИ-инструменты из MIDI: скрипка, альт, виолончель, сакс, труба, дудук ([SOS](https://www.soundonsound.com/reviews/ace-studio-2), [ACE](https://acestudio.ai/ai-instruments/)) | Десктоп, инструменты рендерятся в облаке | «Royalty-free, вокалистам платят» — заявление компании | $398–528 навсегда ([Rekkerd](https://rekkerd.org/ace-studio-2-0-all-in-one-ai-music-studio-released/)) |
| Synthesizer V Studio 2 Pro | Пение из нот и текста | Десктоп, локально | Голосовые базы с певцами | $179–259 ([NI](https://www.native-instruments.com/en/products/synthesizer-v-studio-2-pro)) |
| DDSP, DDSP-VST | Голос → скрипка или флейта с вашей интонацией ([Magenta](https://magenta.tensorflow.org/ddsp-vst)) | Mac и Windows, в реальном времени | Можно обучить свою модель на нескольких минутах звука | бесплатно, код Apache-2.0 |
| Moises (+ AI Studio, Studio с сент. 2026) | Стемы по 30+ категориям, аккорды, MIDI; AI Studio генерирует партии под ваш трек ([Moises](https://moises.ai/newsroom/product-announcements/moises-launches-studio-collaborative-workspace)) | Веб, iOS | Модели разделения «переобучены на лицензированных данных» ([Moises](https://moises.ai/blog/latest/improvements-latest-releases)) | от $5,99 |
| Samplab 2 | Полифонический audio→MIDI, стемы ([BPB](https://bedroomproducersblog.com/2023/02/08/samplab-2/)) | Десктоп | — | 0 / $7,99–9,99 |
| n-Track | ИИ audio→MIDI, MixSplit ([App Store](https://apps.apple.com/us/app/n-track-studio-daw-make-music/id1130289718)) | iOS | — | от $1,49 в месяц |
| Fadr | Стемы бесплатно, Plus $10 ([обзор](https://www.itechguides.com/products/fadr/)) | Веб | — | 0 / $10 |
| Dubler 2 | Голос → MIDI вживую, битбокс-триггеры 10–12 мс; «для битов лучше, чем для высоты» ([MusicTech](https://musictech.net/reviews/software-instruments/vochlea-dubler-2-review/)) | Десктоп | Калибровка под пользователя | $219–249 |

### 1.3 «Так же как мы?»

Честный ответ: только наполовину. Udio, ElevenLabs, Lyria и ACE-Step генерируют готовую звуковую волну. Ноты в ней не существуют, правка — это перегенерация. Logic, GarageBand, Hookpad, AIVA и BandLab работают как мы: ИИ пишет ноты, звучит библиотека. Наше отличие — ИИ один, Claude, и он пишет план из тех же списков, что и ручная правка. Generative-аудио модели тоже уходят к плану: YuE2 сначала пишет партитуру.

| Где выигрываем | Почему |
|---|---|
| Правка | Каждая нота, аккорд и бит правятся пальцем. Одна отмена |
| Экспорт | MIDI, MusicXML, DAWproject. У GarageBand нет даже MIDI |
| Приватность и офлайн | Звук не уходит никуда, ядро и офлайн-версии задач работают без сети |
| Цена | $0,001–0,06 за запрос Claude ([замер](../ai/CLAUDE_COMPOSER.md)). Не нужна GPU-ферма |
| Права | CC0-сэмплы плюс ваши ноты — чистое авторство. Нет судов, как у Udio |
| Обучение | Гармония, ступени, тренер ритма. Генератор аудио этому не учит |

| Где проигрываем | Чем закрывать |
|---|---|
| Сырой реализм: аудио-модель сразу даёт сведённый, «сыгранный» трек | Выразительный рендер (§5, направление 3), студийный микс 58 |
| Размер библиотеки: 3 записанных инструмента против тысяч | §2: 70 в IPA и полные паки |
| Вокал | Не делаем сейчас: нужны лицензированные голоса и сотни мегабайт |
| «Песня за минуту без усилий» | «Трек за минуту» и Claude-подложка; но длинный готовый трек с голосом мы не дадим |

## 2. Библиотека: только CC0 и общественное достояние

### 2.1 Источники, проверенные по `LICENSE`

| Источник | Лицензия | Что внутри | Исходник | Измерено | Слои, RR, частота | Риски |
|---|---|---|---|---|---|---|
| [Meta Open Sound](https://github.com/facebookincubator/Meta-open-sound) (`514c926`, 12.11.2026) | CC0 1.0 для инструментов | Пианино 88 клавиш (352 файла), нейлон (348), сталь (375) | WAV 48/24 моно, ~1,1 ГБ | 51,3 + 31,6 + 48,7 = **131,6 мин** | пианино 4 слоя, нейлон 3 (2 медиатор + палец), сталь 3; RR нет | **Других CC0-инструментов в коллекции нет.** Oculus Audio Pack там же под **CC BY 4.0**, не брать |
| [VSCO 2 CE](https://github.com/sgossner/VSCO-2-CE) (`4403009`, 2020) | CC0 1.0 ([Versilian](https://versilian-studios.com/vsco-community/)) | Секции скрипок, альтов, виолончелей; соло скрипка и контрабас; арфа; труба, валторна, 2 тромбона, туба; флейта, пикколо, гобой, кларнет, фагот; орган, 2 пианино; литавры, малеты, перкуссия | 3 166 WAV, **3,18 ГБ** | **250 мин** стерео | 1–3 слоя, у части RR 2; 44,1 кГц, 16/24 бит. Артикуляции: sus, vib, stac, pizz, trem, spic, сурдины | Записи 2010-х, местами шум; **нет саксофона, хора и соло-виолончели** |
| [VCSL](https://github.com/sgossner/VCSL) (`c1ea7bc`, 14.01.2026) | CC0 1.0 ([Versilian](https://versilian-studios.com/vcsl/)) | Рояли Steinway B и Kawai, 2 апрайта, 5 клавесинов, органы, тенор-сакс, блокфлейты, окарины, губные гармошки, арфы, дан чань, калимбы и мбиры, маримба, вибрафон, ксилофон, колокола, литавры, ручная перкуссия, FM-звуки TX81Z | 4 249 WAV, **6,15 ГБ** | **464 мин** | 2–3 слоя; RR до 7 у перкуссии; релизы у роялей и клавесинов; 44,1/48 кГц | Есть «Legacy»-дубли; орган совпадает с VSCO |
| Karoryfer через [sfzinstruments](https://sfzinstruments.github.io/) | CC0 1.0 в каждом репозитории | [Weresax](https://github.com/sfzinstruments/karoryfer.weresax) (альт), [Bear Sax](https://github.com/sfzinstruments/karoryfer.bear-sax) (баритон), [War Tuba](https://github.com/sfzinstruments/karoryfer.war-tuba), [Meatbass](https://github.com/sfzinstruments/karoryfer.meatbass) (контрабас), [Emilyguitar](https://github.com/sfzinstruments/karoryfer.emilyguitar) (электро), [Shinyguitar](https://github.com/sfzinstruments/karoryfer.shinyguitar) (архтоп). Плюс [Growlybass, Swagbass, Fashionbass, Pastabass](https://sfzinstruments.github.io/basses), [Black_And_Green](https://sfzinstruments.github.io/guitars), [Bigcat Cello](https://sfzinstruments.github.io/strings) | шесть измеренных — 1,36 ГБ WAV | **175 мин** моно | Meatbass: пиццикато 4 слоя × 4 RR, смычок 3–5 слоёв × 2 RR; Emilyguitar: 4 слоя × 3 RR плюс релизы; 44,1 кГц | Свободные (бесплатные) библиотеки Karoryfer под CC0, платные — нет. Проверять каждую |
| [Virtuosity Drums](https://github.com/sfzinstruments/virtuosity_drums) | CC0 1.0 | Джазовый кит, палочки; около 20 вариантов удара по малому (с подструнником и без) | 4 856 FLAC, 1,47 ГБ | 6 микрофонов × **29,8 мин** стерео + перкуссия 67,6 мин | 48/24 | Чтобы уложиться в размер, микрофоны нужно свести в стерео |
| [Swirly Drums](https://github.com/sfzinstruments/karoryfer.swirly-drums) | CC0 1.0 | Щётки, кахон, дарбука, джембе | 4 792 WAV, 1,82 ГБ | близкие ~64 мин моно; сведения wet **68 мин** и wetter 72 мин стерео | 16 бит | — |
| [Big Rusty, Gogodze Phu I/II, Frankensnare](https://sfzinstruments.github.io/drums) | CC0 1.0 (по каталогу) | Рок-кит, лоу-фай, бобобо и кахон, малые | 2,3 ГБ / 133 МБ / 900 МБ | не мерил | — | Лицензию сверить по `LICENSE` |
| [FreePats](https://freepats.zenvoid.org/) | CC0 1.0 на каждой странице | [Hang](https://freepats.zenvoid.org/ChromaticPercussion/hang.html) (записан, только его ноты), [аккордеон Hohner](https://freepats.zenvoid.org/Organ/accordion.html), [электрогитара DI, чистая и дисторшн](https://freepats.zenvoid.org/ElectricGuitar/clean-electric-guitar.html), [бас Yamaha RBX](https://freepats.zenvoid.org/ElectricGuitar/clean-electric-bass.html) (палец и медиатор), [орган](https://freepats.zenvoid.org/Organ/electric-organ.html) (рендер setBfree), [кларнет](https://freepats.zenvoid.org/Reed/clarinet.html), [калимба](https://freepats.zenvoid.org/Ethnic/kalimba.html), [укулеле](https://freepats.zenvoid.org/GuitarFamily/ukulele.html) (авг. 2026) | от 3 МиБ до 640 МиБ | — | Hang: рандомизированные слои | Их [акустическая установка](https://freepats.zenvoid.org/Percussion/acoustic-drum-kit.html) под **CC BY 4.0**, не брать |
| [University of Iowa MIS](https://theremin.music.uiowa.edu/MIS.html) | **не CC0**: «свободно, для любых проектов, без ограничений» | Сопрано- и альт-сакс, бас-кларнет, альт-флейта, вся медь и струнные | — | — | pp/mf/ff, хроматически | Нет формального отказа от прав. Брать только с письменным подтверждением университета |

### 2.2 Не брать

- **CC BY**, потому что сэмпл попадает в WAV пользователя: Oculus Audio Pack, DrumGizmo, Muldjord, Naked Drums, Headroom Piano, MTG Solo Sax, барабаны FreePats.
- **NC и SA**: Salamander (CC BY / CC BY-SA), Rickenbacker 4001, jRhodes3c, Sonatina (CC Sampling Plus).
- **Без формального отказа от прав**: SM Drums (в каталоге «Public Domain», в [прессе](https://audiotechnology.com/news/a-free-sampled-drum-kit-that-will-blow-your-mind) «Creative Commons royalty-free»), Splendid Grand (сэмплы Akai, [источник](https://forums.musicplayer.com/topic/139692-splendid-grand-soundfont/) — только форум), Philharmonia (запрет продавать сэмплы «как есть», [сайт](https://philharmonia.co.uk/audio-sound-samples/)), Pianobook ([только на их сайте](https://www.pianobook.co.uk/?p=4987)), Virtual Playing Orchestra.
- **Ситар** из [Discord GM](https://github.com/sfzinstruments/Discord-SFZ-GM-Bank) помечен «CC0, Dr. Narayan Bhagawan Raikar», но файл сделан «для тестов». Брать только после письма автору.
- **[Etherealwinds Harp II CE](https://versilian-studios.com/etherealwinds-harp/)** в каталоге значится CC0, а у автора сказано «можно коммерчески». Сверить `LICENSE` в архиве. Без него хватает арф VCSL.

### 2.3 Чего нет в CC0

| Нужно | Что нашёл | Решение |
|---|---|---|
| Хор «аах» и «уух» | CC0-мультисэмпла нет | Формантный пэд синтезом сейчас; позже своя запись 4–8 голосов с передачей прав |
| Электропиано Rhodes | [jRhodes3d](https://github.com/sfzinstruments/jlearman.jRhodes3d): с 22.11.2026 сэмплы под **CC BY 4.0 для распространения в приложении**, а для музыки, сделанной с ним, — **CC0** | Экспорт пользователя остаётся чистым, но в «О программе» нужна строка автора. **Решает владелец**; иначе остаётся FM |
| Стил-пан, челеста, музыкальная шкатулка, клавинет | Нет | Модальный синтез, как хэндпан в 58 |
| Слэп- и фретлесс-бас | Нет | FM-слэп уже есть; фретлесс — глиссандо по пальцевому |
| Эрху, уд, кото, шамисэн | Нет. Ближе всех дан чань из VCSL | Не выпускать подделку; позже записать |
| Сопрано-сакс | Только Iowa (не CC0) | Письмо в Iowa или запись |
| Хэндпан во всех строях | Hang FreePats — один инструмент | Записи как опорные ноты плюс модель 58 для остальных |

### 2.4 Два яруса

**Ярус 1. Ядро в IPA.** Лёгкие версии, как в 58: моно 32 кГц, AAC 128 кбит/с (около 0,75 МБ на минуту звука). Обычно 2–3 слоя, 1–2 RR, зоны через 2–4 полутона, хвосты 1,5–4 с, у длинных нот петли.

| Группа | Шт. | Инструменты (источник) | МБ |
|---|---|---|---|
| Клавишные | 9 | Steinway B (VCSL), пианино Meta (есть), honky-tonk (FreePats), Rhodes ⚠ (jRhodes3d), орган drawbar (FreePats), церковный орган, клавесин, губная гармошка (VCSL), аккордеон (FreePats) | 8,8 |
| Гитары | 8 | сталь (есть), нейлон v2 (Meta), электро чистая (Emilyguitar), глушёная (та же + огибающая), овердрайв (DI FreePats + усилитель на iPhone), архтоп (Shinyguitar), укулеле (FreePats), банджо (ganjo) | 5,7 |
| Басы | 5 | пальцы (Growlybass), медиатор (FreePats), контрабас пиццикато и смычком (Meatbass), Jazz (Fashionbass) | 4,1 |
| Струнные | 11 | секции скрипок, альтов, виолончелей, контрабас; ансамбль (слой секций); пиццикато, тремоло, спиккато; скрипка соло арко и пиццикато (VSCO); виолончель соло (Bigcat) | 6,7 |
| Медь | 7 | труба легато и стаккато, с сурдиной, тромбон, валторна, медная секция (VSCO), туба (War Tuba) | 3,3 |
| Деревянные | 10 | флейта, пикколо, кларнет, гобой, фагот (VSCO); альт (Weresax), тенор (VCSL), баритон (Bear Sax); блокфлейта, окарина (VCSL) | 6,4 |
| Малеты | 8 | маримба, вибрафон, ксилофон, глокеншпиль, трубчатые колокола, литавры, hand chimes, балафон (VCSL) | 4,8 |
| Арфы и щипковые | 4 | концертная арфа, фолк-арфа, псалтерий, страмстик (VCSL) | 1,5 |
| Мир | 6 | калимба, мбира, Hang, дан чань, диджериду (VCSL, FreePats); ситар ⚠ | 3,1 |
| **Всего инструментов** | **68** | 2 уже есть, 4 — слои или огибающие тех же сэмплов | **44,5** |
| Наборы ударных | 8 | студийный (Virtuosity), щётки (Swirly), рок (Big Rusty), лоу-фай (Gogodze II), кахон-кит, ручная перкуссия (VCSL), оркестровая (VSCO + VCSL), африканская (Gogodze I + Swirly) | 9,9 |
| Текстуры | 10 | бокалы, океан-драм, смычковый вибрафон, непальские колокола (VCSL, VSCO), дождь и винил (Freesound CC0, по файлам) | 4,0 |

- **Итого ядро:** около **58 МБ**, IPA станет **~75 МБ**. До порога сотовой сети в 200 МБ ([MacRumors](https://www.macrumors.com/how-to/download-large-apps-over-cellular-iphone-ipad/)) остаётся запас.
- Вместе с синтезом 55–58 (хэндпан, FM, аналог, драм-машины) получается **85+ играемых звуков**.
- Ядро — не урезанный каталог, а «первая скорость»: песня, собранная на ядре, потом автоматически звучит полной версией из пака.

**Ярус 2. Полные паки по запросу.** Каждая нота, все слои силы, все RR, релизы и артикуляции. Микрофоны у ударных сведены в стерео, отдельный многомикрофонный пак можно сделать позже. Формат: стерео AAC 256 кбит/с (1,92 МБ/мин), моно AAC 128 кбит/с (0,96 МБ/мин). Это одинаковый битрейт на канал, почти прозрачно.

| Пак | Содержимое | МБ | Измерено |
|---|---|---|---|
| P01 Steinway B | VCSL: с педалью и без, релизы | 162 | 100 % |
| P02 Пианино | Kawai, апрайты Knight и Yamaha (VCSL), Meta 4 слоя | 213 | 100 % |
| P03 Клавесины и органы | 5 клавесинов, 2 органа, TX81Z, 3 гармошки, орган и аккордеон FreePats | 144 | 98 % |
| P04 Акустические гитары | Meta: нейлон и сталь целиком | 77 | 100 % |
| P05 Электрогитары | Emilyguitar, Shinyguitar, DI FreePats, Black_And_Green | 209 | 34 % |
| P06 Басы | Meatbass, контрабас VSCO, Growlybass, Swagbass, RBX | 103 | 62 % |
| P07 Струнные | Секции VSCO, скрипка соло, арфа VSCO, Bigcat Cello | 129 | 69 % |
| P08 Медь | VSCO: валторна, 2 тромбона, труба, туба; War Tuba | 122 | 100 % |
| P09 Деревянные и саксофоны | VSCO-деревянные, Weresax, Bear Sax, тенор и саксэлло VCSL, блокфлейты и окарины | 146 | 100 % |
| P10 Малеты и колокола | VCSL плюс малеты VSCO | 65 | 100 % |
| P11 Арфы и мир | Арфы, страмстик, псалтерий, дан чань, калимбы и мбиры, диджериду, Hang, укулеле, ganjo, Horse Pulse | 111 | 68 % |
| P12 Литавры и оркестровые барабаны | VCSL литавры 1+2, литавры VSCO, большие, малые, томы | 101 | 100 % |
| P13 Тарелки, гонги, металл | VCSL плюс VSCO 1 Percussion | 143 | 100 % |
| P14 Ручная перкуссия | Конги, бонго, дарбука, кахон, шейкеры, бубны и др.; Gogodze I | 32 | 54 % |
| P15 Кит Virtuosity | Все удары, стерео-сведение 6 микрофонов, перкуссия | 73 | 100 % |
| P16 Кит Swirly | Сведение wet, все удары и щётки | 131 | 100 % |
| P17 Кит Big Rusty | Сведение (оценка) | 150 | 0 % |
| P18 Кит Gogodze Phu II | Оценка | 25 | 0 % |
| P19 Текстуры и FX | VCSL, VSCO Misc, Freesound CC0 | 43 | 53 % |
| **Всего** | **19 паков, каждый ≤ 215 МБ** | **≈ 2 180** | 79 % |

- **Без потерь** тот же набор занял бы примерно 7–8 ГБ: только VSCO и VCSL — 9,3 ГБ WAV, FLAC сжимает 24-битный звук примерно до 55–65 %. На динамике iPhone и в Bluetooth-наушниках, которые сами передают сжатый звук, разницы не ожидаю, поэтому выбираю AAC 256.
- Пак не больше ~250 МБ, чтобы обрыв загрузки стоил недорого (см. §3.1, отчёт о сбоях).
- Rhodes (~10 МБ) — отдельный пак P20, если владелец примет строку автора.

### 2.5 Что нужно в движке для полных паков (усилие L)

- **Стерео.** Сейчас банк — `int16` моно, шина дорожки моно (`GrillaKernel.cpp`, исследование 58).
- **Стриминг с диска.** Полный Steinway — 84 мин стерео, это ~0,9 ГБ PCM. В память такое не грузится, а предел банка 8 млн кадров (`V2MaxFrames`), ~3 мин при 44,1 кГц. Нужно хранить в памяти начала нот и дочитывать остальное с диска в фоновом потоке, как DFD у Kontakt.
- **Релизы и артикуляции.** Релиз-сэмплы роялей и клавесинов; sus, stac, pizz и trem выбираются по длине ноты, по силе или по плану Claude.
- **Лимиты LGS2.** 384 зоны, 8 слоёв, 16 RR — Steinway (351 файл) на грани.
- **Память.** Цель — не больше 300 МБ сэмплов в памяти на проект; на iPhone 11 4 ГБ ОЗУ. Это ориентир, а не замер.
- Пока стриминга нет, пак можно грузить частично: нужные слои и зоны с обрезанными хвостами, до ~60 МБ на инструмент.

### 2.6 Размеры у конкурентов (iTunes Lookup, 2 декабря 2026)

| Приложение | Загрузка | Библиотека |
|---|---|---|
| GarageBand | 1 860 МБ | Плюс паки Sound Library по запросу, размер виден, удаление в Manage Packs ([Apple](https://support.apple.com/guide/garageband-iphone/chse8f4d9c3b/ios)) |
| Logic Pro (iPad) 4.0 | 2 154 МБ | Полная библиотека 31 ГБ; при первом запуске предлагает «основные звуки» ([Apple](https://support.apple.com/guide/logicpro-ipad/lpipdb1c880e/ipados)) |
| FL Studio Mobile 5 | 436 МБ | «Тысячи бесплатных звуков» ([Synthtopia](https://synthtopia.com/content/2026/10/28/fl-studio-mobile-5-adds-thousands-of-free-sounds-for-mobile-producers)), магазин с Uninstall/Reinstall ([Image-Line](https://www.image-line.com/fl-studio-learning/fl-studio-mobile-online-manual/html/plugins/FL%20Studio%20Mobile_HomePanel_Shop.htm)) |
| BandLab | 293 МБ | Лупы и звуки из облака по одному |
| n-Track | 268 МБ | — |
| Groovepad | 234 МБ | Паки лупов по подписке |
| Koala Sampler | 65 МБ | Ставка на свои сэмплы, паки за покупки ([App Store](https://apps.apple.com/us/app/koala-sampler-beat-maker/id1449584007)) |
| Caustic 3 | 55 МБ | Синтез; не обновлялся с 2017 года |
| **La Grilla 59 (план)** | **~75 МБ** | ядро 68 + 8 наборов офлайн; ~2,2 ГБ паков, всё CC0 |

## 3. Докачка: чем и как

### 3.1 Apple-hosted Managed Background Assets

- **Что это.** С iOS 26 система сама качает, обновляет и сжимает паки ([документация](https://developer.apple.com/documentation/backgroundassets)). У нас минимум iOS 26, поэтому подходит.
- **Политики** ([создание паков](https://developer.apple.com/documentation/backgroundassets/creating-managed-asset-packs)):
  - `essential` — пак качается вместе с установкой и входит в прогресс в App Store;
  - `prefetch` — начинается при установке и докачивается в фоне;
  - `onDemand` — только по запросу приложения.
- **Лимиты** ([App Store Connect](https://developer.apple.com/help/app-store-connect/reference/app-uploads/apple-hosted-asset-pack-size-limits)):
  - до **200 ГБ** и **200 паков** на приложение;
  - в объём идёт максимальная версия каждого пака; при 80 % приходит письмо;
  - одинаковые файлы в двух паках считаются дважды ([форум](https://developer.apple.com/forums/thread/805124));
  - размер «до …» в App Store учитывает только `essential`.
- **Цена.** 200 ГБ хостинга входят в Apple Developer Program ([WWDC25](https://developer.apple.com/videos/play/wwdc2025/325)). Платы за трафик Apple не называет.
- **Сборка и загрузка паков.**
  - `ba-package` собирает архив `.aar` с манифестом; есть в Xcode, есть [инструменты для Linux](https://developer.apple.com/help/app-store-connect/manage-asset-packs/overview-of-apple-hosted-asset-packs), то есть можно в нашем CI.
  - Загружать через Transporter, `xcrun altool --upload-asset-pack`, iTMSTransporter (есть для Linux) или App Store Connect API ([Apple](https://developer.apple.com/help/app-store-connect/manage-asset-packs/upload-apple-hosted-asset-packs)).
  - Версия пака растёт сама.
- **Локальная проверка.**
  - `ba-serve` — мок-сервер, нужен свой SSL-сертификат.
  - На iPhone: «Настройки → Разработчик → Development Overrides» ([WWDC25](https://developer.apple.com/videos/play/wwdc2025/325)).
  - Настоящий Apple-хостинг работает только в TestFlight и App Store; у установок из Xcode была ошибка 400 ([форум](https://developer.apple.com/forums/thread/805124)).
- **TestFlight** ([Apple](https://developer.apple.com/help/app-store-connect/test-a-beta-version/test-apple-hosted-asset-packs)).
  - Внутренние тестеры сразу получают последнюю обработанную версию, без ревью.
  - Для внешних каждая версия пака проходит ревью, в ревью одновременно только одна версия пака.
  - Sandbox-аккаунты не поддерживаются.
- **Код.** Нужны: расширение «Background Download», тип Apple-Hosted, Managed; общая App Group; ключи `BAAppGroupID`, `BAHasManagedAssetPacks`, `BAUsesAppleHosting` ([Apple](https://developer.apple.com/documentation/backgroundassets/downloading-apple-hosted-asset-packs)). Дальше: `AssetPackManager.shared.ensureLocalAvailability(of:)`, `statusUpdates(forAssetPackWithID:)` для прогресса, `remove(assetPackWithID:)` для удаления. Все паки видны как одна общая папка, поэтому пути файлов должны быть уникальны.
- **Обновления.** Новая версия пака уходит **всем** установкам, в том числе старым сборкам ([WWDC25](https://developer.apple.com/videos/play/wwdc2025/325)). Формат пака нужно держать совместимым назад.
- **Хранилище.** Система **не удаляет** паки сама, пока приложение установлено. Их размер виден в «Настройках → Хранилище» у приложения.
- **Сотовая сеть и режим экономии данных** в документации не описаны. Проверить на TestFlight.
- **Надёжность — главный риск.** В сентябре 2026 разработчик с 14 паками на ~955 МБ сообщил:
  - на 7 384 устройствах докачали 68 %;
  - 6 % получили неисправимые ошибки, включая «скачано, а файлов нет» и −3007 на iOS 26.4+;
  - около 25 % не закончили загрузку;
  - Apple назвала это багом, обходного пути не дала ([форум](https://developer.apple.com/forums/thread/845723)).
  - Ещё один баг: в iOS 26.0–26.3 не работает повторная отмена загрузки ([форум](https://developer.apple.com/forums/thread/814877)).

### 3.2 Свой хостинг плюс фоновая загрузка `URLSession`

- **Где хранить.** Cloudflare R2: $0,015 за ГБ в месяц, **исходящий трафик бесплатный**, 10 млн чтений в месяц бесплатно ([Cloudflare](https://developers.cloudflare.com/r2/pricing/)). 2,2 ГБ стоят около **$0,03 в месяц**. У нас уже есть Cloudflare Worker (`server/claude-proxy`).
- **Как качать.** Фоновая `URLSession` докачивает с места обрыва. Сотовую сеть и экономию данных мы контролируем сами флагами сессии.
- **Целостность.** Подписанный манифест паков с SHA-256 на каждый файл. Так мы уже делаем для заводских сэмплов.
- **Где хранить на телефоне.** В Application Support с `isExcludedFromBackup`. Caches iOS может очистить сам.
- **Приватность.** Наш сервер видит IP. Логи не хранить, иначе это надо указать в политике и, возможно, в App Privacy.
- **Ревью.** Правило 2.5.2 запрещает скачивать **код**, сэмплы им не запрещены. По 4.2.3(ii), если без загрузки приложение не работает при первом запуске, нужно показать размер и спросить ([правила](https://developer.apple.com/app-store/review/guidelines/)). У нас ядро в IPA, так что это правило не срабатывает.

### 3.3 Сравнение

| | Apple-hosted Managed BA | R2 + `URLSession` |
|---|---|---|
| Деньги | 0 в пределах 200 ГБ | ~$0,03 в месяц |
| Сервер и поддержка | Нет | Ведро, манифест, ключи |
| Качает, пока приложение закрыто | Да, через расширение | Да, через фоновую сессию |
| Только Wi-Fi, режим экономии | Не описано | Под нашим контролем |
| Ревью | Каждая версия пака для внешних тестеров и App Store | Нет |
| Проверка на Linux и в Xcode | `ba-serve` с сертификатом; настоящий хостинг только в TestFlight | Где угодно |
| Приватность | Трафик идёт в Apple | Наш сервер видит IP |
| Надёжность в 2026 | Свежие баги iOS 26.4+ (§3.1) | Зрелая технология |
| Удаление системой | Не удаляет | Не удаляет, если не в Caches |

### 3.4 Рекомендация

1. **Ядро держим в IPA, а не в `essential`-паке.** Звук есть с первого запуска, без сети и без зависимости от багов Background Assets. Размер в App Store остаётся ~75 МБ.
2. **Полные паки — Apple-hosted `onDemand`.** Это 19 паков, ~2,2 ГБ из 200 ГБ; сервер не нужен, данные не уходят к нам.
3. **Защита от багов:**
   - после `ensureLocalAvailability` проверять SHA-256 файлов по нашему манифесту;
   - при ошибке — `remove` и повторная загрузка;
   - песня с недокачанным паком играет лёгкой версией из ядра и показывает «Скачать полный звук».
4. **Слой `PackSource` в коде с двумя реализациями**: Apple и R2. Если на внутреннем TestFlight больше 3 % загрузок не доходят до проверенного SHA, переключиться на R2.
5. **Паки бесплатные.** Если позже появятся платные, их открывает только встроенная покупка (правило 3.1.1).

### 3.5 Что сделать владельцу в App Store Connect

1. Роль Account Holder, Admin или App Manager. Developer может загружать, но не отправлять паки на ревью.
2. Зарегистрировать App Group для приложения и расширения загрузки.
3. Загрузить паки через Transporter, `altool` или API из CI (iTMSTransporter работает на Linux). Дождаться письма об обработке.
4. Внутренний TestFlight работает сразу. Для внешнего сначала отправить сборку, затем каждый пак на ревью TestFlight.
5. Для App Store отправить паки вместе с версией приложения (вкладка Distribution).
6. **Никогда не архивировать пак, который используется.** Это необратимо, и ID нельзя использовать снова.
7. **Манифест приватности.** Если будем показывать или проверять свободное место перед загрузкой, добавить категорию Disk Space с причиной «проверить место перед записью файлов» ([Apple](https://developer.apple.com/documentation/bundleresources/describing-use-of-required-reason-api); код причины сверить). Сейчас в `PrivacyInfo.xcprivacy` только UserDefaults и SystemBootTime.
8. В политике конфиденциальности написать: паки звуков загружаются с серверов Apple, мы ничего не получаем.

### 3.6 Хранилище и интерфейс паков

- **Факты.**
  - iOS 26 работает начиная с iPhone 11 и SE 2 ([MacRumors](https://www.macrumors.com/2025/06/10/ios-26-compatible-iphones-list)); у них в базе 64 ГБ. У iPhone 17 в базе 256 ГБ ([9to5Mac](https://9to5mac.com/2025/09/17/iphone-storage-requirements-for-apple-intelligence-get-good-news-in-ios-26)).
  - Сколько места обычно свободно, я не нашёл. По опросу DB Labs (500 пользователей в США) 72 % видели «Хранилище почти заполнено» ([исследование](https://ios-apps-website.web.app/research/iphone-photo-habits-study-2026)). Опрос SellCell даёт «больше 4 из 10». Источники расходятся.
  - Вывод: 2 ГБ никогда не качаем сами.
- **Как у конкурентов.** GarageBand и Logic показывают размер каждого пака и общий объём, удаляют паки свайпом или в Manage Packs, отмечают «нужен для песни» восклицательным знаком. Logic при первом запуске предлагает «основные звуки». FL Studio — Uninstall и Reinstall в магазине.
- **Наш экран «Звуки».**
  - Занято всего; у каждого пака размер, «Скачать», «Удалить», «Обновить».
  - Метка «нужен для песни …».
  - Перед загрузкой — проверка места.
  - Пауза и отмена.
  - Переключатель «только Wi-Fi» есть, только если поддерживает выбранная технология.
  - Звук инструмента можно послушать до загрузки (лёгкая версия из ядра).

## 4. Голос → MIDI: закрыть блок

### 4.1 Что сейчас и почему это бета

- `VoiceAnalyzer.swift` работает так: моно YIN на 8 кГц, окно 64 мс, шаг 10 мс, не больше 30 с.
- Онсетов нет: повторы одной высоты сливаются в одну ноту. Бендов нет.
- Замер на Vocadito: F0 95,9 %, но **F1 нот 60,3 % / 55,0 %** против двух разметчиков. Разметчики между собой согласны на 72,4 % ([замер](../VOICE_HUMAN_BASELINE.md)).

### 4.2 Модели высоты и нот

| Модель | Что даёт | Лицензия | Размер | Полифония | Бенды | Формы | Вердикт |
|---|---|---|---|---|---|---|---|
| [Basic Pitch](https://github.com/spotify/basic-pitch) ([статья](https://arxiv.org/abs/2203.09893)) | Ноты, онсеты, мультипитч, контур 1/3 полутона, 22,05 кГц, шаг 11,6 мс | Apache-2.0 (Spotify, 2022) | **ONNX 230 КБ, TFLite 204 КБ, CoreML 146 КБ** (измерил в репозитории) | Да, один инструмент за раз | Да, в MIDI | TF, CoreML, TFLite, ONNX; [JS-версия](https://github.com/spotify/basic-pitch-ts) Apache-2.0 | **Основа v2** |
| [CREPE](https://github.com/marl/crepe) | F0 моно, 5 размеров от tiny до full | MIT | веса качаются отдельно | Нет | F0-контур | Keras | Запасной вариант, если шумно |
| [SPICE](https://arxiv.org/abs/1910.11664) | F0 моно, самообучение | на TF Hub ([Google](https://blog.tensorflow.org/2020/06/estimating-pitch-with-spice-and-tensorflow-hub.html)); лицензию не проверял | — | Нет | контур | TFLite | Не нужен при Basic Pitch |
| pYIN (Mauch, Dixon, 2014) | YIN плюс HMM: вероятности и сегментация нот | Алгоритм свободен; Vamp-плагин под GPL | 0 | Нет | контур | Пишем сами | **Ступень для монофонии**: точные центы и вибрато |
| [RMVPE](https://github.com/Dream-High/RMVPE) | F0 голоса в миксе | Apache-2.0 (код) | ~180 МБ | Нет | контур | PyTorch | Слишком большой |
| [FCPE](https://github.com/CNChTu/FCPE) | Быстрый F0 | MIT | чекпойнт 43 МБ | Нет | контур | PyTorch | Позже, если нужен голос поверх музыки |
| [PESTO](https://github.com/SonyCSLParis/pesto) | F0, крошечная | **LGPL** | маленькая | Нет | контур | PyTorch | Не брать: LGPL и App Store |
| [SOME](https://github.com/openvpi/SOME) | Пение → MIDI | MIT (код) | — | Нет | дробные ноты | PyTorch | Веса обучены на корпусах с NC-лицензиями, не брать |

### 4.3 Онсеты

- **Basic Pitch** имеет отдельный выход онсетов. Он и разделяет повторы одной высоты — то, что сейчас сливается.
- **Спектральный поток SuperFlux** ([Böck, Widmer, DAFx-13](https://github.com/CPJKU/SuperFlux)) срезает ложные онсеты на вибрато до 60 %. Его используем для свиста, напева и битбокса. Алгоритм простой, пишем сами на C++.
- Для пения дополнительно: провал громкости плюс смена высоты больше 0,7 полутона.
- **Не брать:** готовые онсет-модели madmom (веса **CC BY-NC-SA**, [PyPI](https://pypi.org/project/madmom/0.14/)) и aubio (**GPL**, [aubio](https://aubio.org/)).

### 4.4 Битбокс → барабаны

- **Схема:** онсет (SuperFlux или HFC), окно 100 мс, признаки (MFCC или мел-спектр), классы «бочка, малый, закрытый хэт, открытый хэт».
- **Калибровка как у Dubler:** «спой бочку 4 раза». Дальше kNN по признакам. Это несколько килобайт C++, без модели.
- **Без калибровки** нужна маленькая CNN-эмбеддинг-модель ([Delgado и др., 2022](https://arxiv.org/pdf/2204.04646)).
- **Данные:** [AVP](https://zenodo.org/records/5036529) — 9 780 ударов от 28 человек, **CC BY 4.0**. Для оценки годится. Если обучать на нём веса, в «О программе» нужна строка авторов. Лучше собрать свой CC0-корпус (§4.10).
- Сила удара берётся из громкости. Кнопка «как сыграно / по сетке» — как у дублей в сборке 55.

### 4.5 Голос → тембр («спой, услышь саксофоном»)

- **Сейчас (M):**
  - F0-контур превращаем в бенд по нотам, громкость — в выразительность (CC11);
  - вибрато сохраняется, рендер идёт сэмплами сакса или скрипки с петлями;
  - нужны бенд и выразительность на голос в ядре (путь MPE для живого MIDI уже есть).
- **Позже (L): DDSP.**
  - Код Apache-2.0 ([GitHub](https://github.com/magenta/ddsp)).
  - Модель VST: GRU на 512 и 60 гармоник, 16 кГц, 50 кадров/с — около 1–2 млн параметров, по размеру слоёв; на CPU в реальном времени тянет.
  - Лицензию готовых чекпойнтов и их данные обучения я не подтвердил. Значит, обучать свою модель на CC0-записях: длинные ноты VSCO или своя запись с передачей прав.

### 4.6 Что у конкурентов

| Продукт | Что умеет |
|---|---|
| Logic Pro (Mac) | Flex Pitch → MIDI, лучше на монофонии ([Apple](https://help.apple.com/logicpro/mac/10.4/en.lproj/lgcpe2fd1b83.html)). Про iPad не нашёл |
| GarageBand (iOS) | Audio→MIDI не нашёл |
| Melodyne 5 | Полифония в Editor и Studio, $399–699 ([Plugin Boutique](https://www.pluginboutique.com/products/6460-)); экспорт MIDI не проверял |
| Samplab 2 | Полифонический audio→MIDI, по одному каналу |
| Moises | Транскрипция записей и сгенерированных партий в MIDI, MusicXML, DAWproject |
| n-Track (iOS) | ИИ audio→MIDI, огибающие бенда на ноту |
| BandLab | Audio→MIDI не нашёл |
| Dubler 2 | В реальном времени, битбокс-триггеры 10–12 мс; MIDI почти всегда приходится править |
| Splice Mic | Подбор сэмплов под записанный голос, не MIDI |
| ScoreCloud | Не нашёл свежих данных |

### 4.7 «Без Apple AI» и CoreML

- **Claude не слышит звук.** Messages API принимает текст, изображения и PDF ([документация](https://platform.claude.com/docs/en/build-with-claude/vision)). Значит, перевод звука в ноты всегда остаётся на устройстве. Claude получает уже ноты, как в «Подложке под мою фразу».
- **CoreML — это не Apple Intelligence.** Это среда запуска модели, а Basic Pitch — измерительный инструмент, как YIN. Композитором Claude остаётся единственным. Формально конфликта нет, но решает владелец.
- **Рекомендую порт на C++ без CoreML:**
  - CQT с гармоническим стеком на FFT: vDSP на iOS, pocketfft или KissFFT на Linux;
  - несколько 2D-свёрток и сигмоид, веса во встроенном массиве ~200 КБ;
  - тесты в Linux CI: эталонные выходы Python `basic-pitch` с допуском;
  - самое сложное — совпасть по CQT с TF-реализацией. Усилие M, 1–2 недели.

### 4.8 Что значит «готово, не бета»

1. **Монофония:** пение, напев и свист с онсетами, повторами одной высоты и бендами. Режимы «по ладу» и «как спето».
2. **Полифония:** запись гитары или пианино → аккорды и ноты (Basic Pitch).
3. **Дубль до 5 минут** вместо 30 с, обработка кусками. Частота 22,05 кГц вместо 8.
4. **Тональность и темп:** темп — автокорреляция огибающей онсетов; тональность — профили Крумхансла по гистограмме нот. Привязка к темпу песни по желанию.
5. **Битбокс → барабаны** с калибровкой.
6. **Голос → инструмент** с вашим вибрато (§4.5, первый шаг).
7. Метка «BETA · MONO» снимается, когда выполнены метрики §4.9 и приёмка на iPhone.

### 4.9 Метрики приёмки

| Что | Метрика | Цель | Сейчас |
|---|---|---|---|
| Пение, свой CC0-корпус | F1 онсет + высота, 50 мс, 50 центов ([mir_eval](https://mir-eval.readthedocs.io/stable/api/onset.html)) | ≥ 0,75 | — |
| Пение, Vocadito, отложенные 9–16, один прогон | то же | ≥ 0,70 (уровень согласия разметчиков 0,72) | 0,55–0,60 на 1–8 |
| То же со смещением конца | F1 с offset | ≥ 0,55 | 0,38–0,43 |
| Свист и напев | F1 | ≥ 0,85 / ≥ 0,75 | — |
| Повторы одной высоты (синтетика из CC0-сэмплов) | доля разделённых | ≥ 90 % | ~0 % |
| Октавные ошибки | доля кадров | ≤ 1 % | 2,2 % (270 из 12 075) |
| Вибрато | ошибка частоты и глубины | ≤ 1 Гц, ≤ 15 центов | бендов нет |
| Полифония: пианино и гитара, отрендеренные из Meta | F1 онсет + высота | ≥ 0,70 / ≥ 0,60 | нет функции |
| Битбокс | точность 4 классов с калибровкой / без | ≥ 90 % / ≥ 80 % | нет функции |
| Темп и тональность | ±2 % темпа; тональность или параллельная | ≥ 90 % / ≥ 85 % дублей | — |
| Скорость и память | 60 с дубля на iPhone 11 | ≤ 3 с, ≤ 50 МБ | — |
| Люди | 10 человек, свой iPhone, шумные комнаты | ≥ 70 % нот оставлены без правки | — |

### 4.10 Тестовый корпус под CC0

- **Люди:** 20–30 добровольцев — владелец, тестеры, хэндпанист из отзыва 56. Каждый подписывает отказ от прав (CC0).
- **Что записывать:** на встроенный микрофон iPhone и AirPods — 10 фраз пения, 5 напева, 5 свиста, 5 битбокса, 3 инструмента.
- **Разметка:** в Tony или Sonic Visualiser. 20 % файлов размечают двое, чтобы знать потолок согласия.
- **Синтетика с точной разметкой:** MIDI, отрендеренный CC0-сэмплами (Meta, VSCO, VCSL) со случайной гуманизацией и шумом комнаты.
- **Внешние корпуса только для оценки, в приложение не идут:** Vocadito (CC BY 4.0), AVP (CC BY 4.0), GuitarSet (CC BY 4.0). MAESTRO (CC BY-NC-SA) не брать.
- Корпус и отчёты лежат вне репозитория, как в протоколе Vocadito.

## 5. Куда идти: 8 направлений по рангу

| # | Направление | Усилие | Почему | Метрика |
|---|---|---|---|---|
| 1 | **Ядро-библиотека в IPA**: 68 инструментов + 8 наборов, каталог по группам; Claude выбирает тембр партии из списка | M | Закрывает «маленькую библиотеку» сразу и офлайн. Claude-план уже умеет выбирать из перечислений | IPA ≤ 90 МБ; слепой A/B: ≥ 70 % «звучит как настоящий» для 10 главных инструментов |
| 2 | **Голос → MIDI 2.0**: Basic Pitch на C++, онсеты, бенды, 5 мин, темп и тональность | M | Главная вау-сцена: «напой → подложка». Сейчас F1 0,55–0,60 | §4.9 |
| 3 | **Выразительный сэмплерный рендер**: легато и портаменто, вибрато как CC, артикуляции по длине ноты, релизы, RR | M | Струнные и духовые без этого звучат как «MIDI на Денди», даже на хороших сэмплах | слепой A/B против рендера без выразительности ≥ 70 % |
| 4 | **Полные паки** через Apple-hosted BA и движок под них: стерео, стриминг с диска | L | Полный ответ на «полные наборы библиотек» | ≥ 97 % загрузок доходят до проверенного SHA; 0 щелчков при стриминге |
| 5 | **Битбокс → барабаны** | S/M | Самый быстрый путь от идеи к биту; Dubler продаёт это за $249 | §4.9 |
| 6 | **«Спой — услышь саксофоном»** (F0 → бенды и CC11 по сэмплам); DDSP потом | M (DDSP — L) | Ответ владельцу про «реалистичный звук, а не Денди» прямо из голоса | 5 слушателей: ≥ 4 из 5 «моя интонация сохранилась» |
| 7 | **Свои записи под CC0**: хор, хэндпан в нескольких строях, стил-пан, эрху или уд, сопрано-сакс | M + деньги на музыкантов | Это дыры, которых нет ни в одной CC0-библиотеке | договоры с передачей прав, 2 слоя × 2 RR минимум |
| 8 | **Стемы на устройстве** (Demucs) | L, позже | Есть у BandLab, Moises, Koala, n-Track. Но [Demucs](https://github.com/facebookresearch/demucs) не поддерживается, веса обучены на MUSDB (исследовательский корпус) плюс 800 внутренних песен, модель ~80 МБ | — |

**Чего не делаем.**
- **Не становимся Suno.** Генерация готового аудио противоречит правимому проекту и несёт правовой риск. У Udio, ElevenLabs и Suno это решается многолетними договорами с лейблами.
- **Не тащим аудио-модели в приложение.** Stable Audio Open Small (Community License до $1 млн выручки, ~0,5 млрд параметров, сотни мегабайт, сильнее в эффектах, чем в музыке), Magenta RT 2 (CC BY 4.0, стоковая музыка) и ACE-Step не нужны. Это второй ИИ рядом с Claude и большой размер.
- **Не делаем ИИ-вокал сейчас.** Нужны лицензированные голосовые базы, как у Synthesizer V и ACE Studio.
- **Не берём сэмплы под CC BY, NC, SA, GPL и «бесплатно, но без распространения».**

## 6. Что не подтверждено

- **Размеры.** Не измерены Big Rusty, Gogodze I/II, Growlybass, Swagbass, Fashionbass, Black_And_Green, Bigcat Cello, DI FreePats. Это 21 % объёма паков, точность оценки ±30 %. Лицензии Big Rusty, Gogodze, Frankensnare, Bigcat и Growlybass я видел только в каталоге sfzinstruments, `LICENSE` не открывал.
- **Background Assets.** Поведение в сотовой сети и в режиме экономии данных нигде не описано. Плата за трафик Apple нигде не названа. Баги iOS 26.4+ известны только с форума, исправление не найдено.
- **Манифест приватности.** Код причины для Disk Space в документации Apple я не дочитал.
- **Модели голоса.** Число параметров Basic Pitch в аннотации статьи не указано; я видел только размеры файлов весов. Лицензию и данные готовых чекпойнтов DDSP не подтвердил.
- **Конкуренты.**
  - Цены AIVA и ElevenLabs взяты с агрегаторов, а не с сайтов.
  - Не нашёл запуска новой платформы Udio.
  - Не проверял экспорт MIDI в Melodyne, audio→MIDI в BandLab и Logic iPad, свежие данные ScoreCloud.
  - Новость о DAW Splice Create (DJMag, 11.11.2026) — один источник.
- **Хранилище.** Сколько свободного места бывает на iPhone, в надёжных источниках нет. Опросы противоречат друг другу.
- **Права.** Rhodes (CC BY для приложения) и ситар («для тестов») требуют решения владельца или письма автору.
- Ни один файл приложения не менялся. Создан только этот документ.
