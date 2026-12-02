> Отчёт аналитика для сборки 58 (реализм звучания), 2 декабря 2026. Вход для плана менеджера вместе с [исследованием архитектора](BUILD58_SOUND_RESEARCH.md).

# Сборка 58: что для наших пользователей значит «звучит как в студии»

## 1. Как конкуренты делают реалистичный звук

| Продукт | Звук и исполнение | Размер, докачка | Цена звуков |
|---|---|---|---|
| GarageBand iOS | Drummer (виртуальные барабанщики, XY-пэд), Smart Guitar с автоигрой и боем, Live Loops | [1,7 ГБ](https://apps.apple.com/pk/app/garageband/id408709785). Паки Sound Library качаются по запросу, размер виден, удаляются в Manage Packs ([Apple](https://support.apple.com/guide/garageband-iphone/chse8f4d9c3b/ios)) | бесплатно |
| Logic Pro iPad | Studio Piano и Studio Bass на сэмплах. Session Players: барабаны, бас, клавиши, с 2026 года ещё синт. Chord ID заполняет трек аккордов | минимум 987 МБ, полная библиотека 31 ГБ ([MusicRadar](https://www.musicradar.com/music-tech/daws/experienced-producers-might-feel-uneasy-about-the-focus-being-put-so-heavily-on-ai-and-the-session-players-but-its-still-an-instant-recommendation-apple-logic-pro-for-mac-12-and-logic-pro-for-ipad-3-review)) | только Creator Studio, $12,99 в месяц ([MacRumors](https://www.macrumors.com/2026/01/28/final-cut-pro-and-logic-pro-updated/)) |
| BandLab | WAV-лупы, «100K+» по описанию | лупы по одному | бесплатно, часть паков за Membership ([App Store](https://apps.apple.com/app/bandlab-music-making-studio/id968585775)) |
| Koala Sampler | ставка на свои сэмплы | [77 МБ](https://apps.apple.com/us/app/koala-sampler-beat-maker/id1449584007) | паки $2,99–3,99 |
| FL Studio Mobile | DirectWave и паки | — | паки $0,99–3,99 ([App Store](https://apps.apple.com/app/id432850619)) |
| Cubasis 3 | MicroSonic, 120+ звуков | [1,2 ГБ](https://apps.apple.com/us/app/1207839273) | HALion Sonic Selection $19,99 |
| Moises AI Studio | генерирует гитару, бас и барабаны под ваш трек; с аккордами попадает лучше ([MusicTech](https://musictech.com/news/gear/moises-ai-studio-daw-first-impression/)) | облако | подписка |
| Suno, Udio | готовое аудио | облако | подписка |

**Что хвалят и ругают**
- **Drummer** авторы демо называют главной функцией: «больше не записываю барабаны сам» ([отзыв](https://apps.apple.com/us/app/garageband/id682658836)), «такая тонкость иначе стоит тысячи долларов» ([Cult of Mac](https://www.cultofmac.com/250662/drummer-is-the-killer-feature-of-new-garageband-on-the-mac)). Оба отзыва о Mac-версии. Smart Guitar назван лучшим из Smart Instruments ([MusicRadar, 2011](https://www.musicradar.com/news/tech/garageband-for-ipad-first-hands-on-review-397287)).
- **Session Players** «играют реалистичнее многих людей», хотя не с первого раза. Chord ID ошибается на сложных аккордах. Рецензент просит добавить гитариста (MusicRadar выше). Session Players работают только на iPad с чипом M ([CDM](https://cdm.link/logic-pro-11-review/)).
- **Suno v6** вызвал волну отмен подписок. Пользователи пишут, что звук «глухой, мутный, вокал утоплен» ([MusicRadar](https://www.musicradar.com/music-tech/im-cancelling-my-subscription-suno-users-slam-its-v6-update-as-muffled-generic-soulless-garbage)).
- **Udio** после мирового соглашения с UMG отключил скачивание ([AP](https://www.aol.com/articles/ai-music-udio-shuts-off-161204504.html)).
- Вывод по Suno и Udio: реалистичные инструменты не спасают тусклый микс, а генерация готового аудио несёт правовой риск.
- **Хэндпан-приложения** ругают за задержку, фальшивые ноты и щелчок в атаке ([Handpan](https://apps.apple.com/gb/app/handpan/id1181177442), [Hang Drum](https://apps.apple.com/us/app/hang-drum/id1439303516)). На число сэмплов не жалуются.

## 2. Что значит «профессионально»: по убыванию влияния

1. **Исполнение.** Одинаковая сила удара и жёсткая сетка — главный признак «MIDI» ([LANDR](https://blog.landr.com/how-to-make-midi-instruments-sound-real/)). Квантованный аккорд звучит «роботично», небольшой разброс его нот — естественно ([Sound On Sound](https://www.soundonsound.com/techniques/better-midi-pianos-audio-examples)). Drummer и Session Players продают именно исполнение.
2. **Настоящий тембр ведущего инструмента.** Нужны слои силы и тембр, который зависит от силы удара (LANDR). Для нас это гитара, пианино и хэндпан, и нота должна дозвучивать до конца.
3. **Пространство.** Общий ревер склеивает партии из разных источников (LANDR). У нас посыл на ревер по умолчанию 0.
4. **Микс звучит законченно.** Важны баланс и чистый низ ([iZotope](https://www.izotope.com/en/learn/amateur-to-professional-mix)). Без мастеринга домашняя запись звучит дёшево ([Reverb](https://reverb.com/news/home-sweet-home-recording-10-tips-to-make-your-tracks-shine)). Это подтверждает и история с Suno v6.
5. **Громкость.**
   - В A/B громкий вариант кажется лучше ([Microsoft](https://learn.microsoft.com/en-us/archive/blogs/audiofool/louder-sounds-better)).
   - Но в тесте [Sound On Sound](https://www.soundonsound.com/techniques/loud-music-better) с 80 слушателями разница не вышла за статистическую погрешность.
   - Поэтому нужен лимитер без клипа, а все A/B — с выровненной громкостью, как в сравнении «с / без» из сборки 53.
6. **Стереоширина.** Эскизы обычно слушают на динамике iPhone. Там стерео почти не слышно, а бас доходит только гармониками ([missing fundamental](https://en.wikipedia.org/wiki/Missing_fundamental)). В AirPods ширина важна, но это второй приоритет.

## 3. Бесплатные источники сэмплов

| Инструмент | Подходит | Не брать |
|---|---|---|
| Пианино | VCSL Keys (CC0, исходник 680 МБ), Scarypiano (CC0), Splendid Grand (Public Domain, 77 МБ, происхождение проверить) ([список](https://sfzinstruments.github.io/pianos)) | Salamander (CC BY 3.0) |
| EP | CC0 не нашёл, поэтому синтез | jRhodes3d: сэмплы CC BY-NC |
| Нейлон | FreePats Spanish classical (CC0, 4,5 МиБ FLAC) как запасной вариант к Meta ([FreePats](https://freepats.zenvoid.org/Guitar/acoustic-guitar.html)) | — |
| Сталь | Только Meta, по проверке архитектора. CC0-гитары Karoryfer — электрические и архтоп ([список](https://sfzinstruments.github.io/guitars)) | FreePats FSS (GPL-3 с исключением) ([FreePats](https://freepats.zenvoid.org/Guitar/steel-acoustic-guitar.html)) |
| Электробас | Karoryfer Growlybass (CC0, 160 МБ), Swagbass (CC0, 138 МБ) ([список](https://sfzinstruments.github.io/basses)) | Rickenbacker (NC-SA) |
| Контрабас | CC0-записей не нашёл | — |
| Установка и щётки | Karoryfer Gogodze Phu Vol II (CC0, 133 МБ), Swirly Drums со щётками (CC0, 1,6 ГБ), SM Drums (Public Domain) ([список](https://sfzinstruments.github.io/drums)) | DrumGizmo, Muldjord (CC BY 4.0) |
| Кахон, шейкер | VCSL (CC0) ([Versilian](https://versilian-studios.com/vcsl/)) | — |
| Хэндпан | CC0-мультисэмпла не нашёл, есть только коммерческие ([Circle of Tones](https://www.loopmasters.com/products/13409), $47). Лучший путь — записать хэндпаниста из отзыва к сборке 56, с передачей прав | смешанные паки Freesound |

**Ловушки лицензий**
- **CC BY.** Титры в приложении сделать легко. Главный риск в другом: сэмпл попадает в WAV пользователя. По общепринятой трактовке тогда и автор трека должен указать автора сэмпла ([форум Freesound](https://freesound.org/forum/legal-help-and-attribution-questions/38292)). Для звуков, которые попадают в экспорт, — только CC0 или PD, либо письменный отказ автора от атрибуции.
- **NC** не подходит: приложение коммерческое, и пользователи зарабатывают на своих треках.
- **SA и GPL** тоже не брать. У GPL известный конфликт с условиями App Store.
- **SFZ со смешанными лицензиями.** У jRhodes3d «всё CC0, кроме сэмплов». В GM-наборе sfzinstruments лицензия записана в заголовке каждого .sfz. Проверять нужно лицензию самих сэмплов, а не репозитория.
- **Размеры после сжатия.**
  - Моно 48 кГц / 24 бит: около 8,6 МБ в минуту. FLAC или ALAC: примерно вдвое меньше. AAC 128 кбит/с: около 1 МБ в минуту.
  - Из исходника на 130–680 МБ отобранный поднабор (3 слоя × 2 RR) занимает 1–4 МБ в AAC.
  - У AAC есть начальная задержка кодера (priming), её нужно срезать при декодировании.

## 4. Докачка или всё внутри приложения

- **Сейчас** загрузка весит 8,19 МБ (`docs/release/CURRENT.md`). По умолчанию iOS спрашивает разрешение на загрузку по сотовой сети, только если приложение больше 200 МБ ([MacRumors](https://www.macrumors.com/how-to/download-large-apps-over-cellular-iphone-ipad/)). Плюс 10–20 МБ далеко от этого порога.
- **Размер и установки.** По данным Google, каждые +6 МБ стоят около 1 % установок ([Google Play](https://medium.com/googleplaydev/shrinking-apks-growing-installs-5d3fcba23ce2)). В независимом опыте сокращение на 42 МБ почти ничего не дало ([Medium](https://medium.com/@martinmazanec/shrinked-app-size-by-42mb-was-it-worth-it-ac34f76b14c7)).
- **On-Demand Resources.** На WWDC25 Apple назвала ODR устаревшей технологией ([WWDC25](https://developer.apple.com/videos/play/wwdc2025/325)). По стороннему разбору, в iOS 27 он помечен deprecated, но работает, дата удаления не названа ([разбор](https://blakecrosley.com/fr/blog/on-demand-resources-deprecated-background-assets)).
- **Managed Background Assets** с хостингом у Apple (паки essential, prefetch и onDemand, до 200 ГБ) работают только с iOS 26 ([App Store Connect](https://developer.apple.com/help/app-store-connect/manage-asset-packs/overview-of-apple-hosted-asset-packs)). У нас минимум iOS 18, поэтому доступны только свой хостинг или устаревший ODR.
- **Что терпят пользователи.** Докачку принимают, когда сами её запускают и видят размер, как в GarageBand. Эскизному приложению важнее, чтобы звук был сразу после установки.
- **Решение.** В сборке 58 всё класть в приложение, загрузка до 25 МБ. Паки для докачки отложить до перехода на iOS 26 или до запуска платного магазина звуков. Рыночная цена пака $2,99–4,99.

## 5. Рекомендация: пять улучшений для сборки 58

1. **Живой грув и бой** (A4–A7, A9, пресеты по жанру и от Claude). *Метрика:* в слепом A/B с выровненной громкостью ≥ 70 % выборов за сборку 58 против 57 на пяти эталонах.
2. **Ноты дозвучивают и дышат** (A1, A2, A8, A11). *Метрика:* ни у одного из пяти слушателей нет замечаний «обрыв» или «щелчок»; медиана по шкале «как живой музыкант» выше на 1 балл.
3. **Хэндпан звучит как хэндпан** (модальный синтез и сила касания, A12). *Метрика:* три хэндпаниста вслепую ставят ≥ 4 из 5 по шкале «похоже на настоящий»; ни одной фальшивой ноты (±5 центов).
4. **Комната и готовый мастер по умолчанию** для новых песен (A10). *Метрика:* при равной громкости ≥ 70 % выборов «звучит законченно»; true peak ≤ −1 dBTP во всех экспортах.
5. **Записанные инструменты со слоями силы.** Предлагаю пианино v2 и стальную акустику вместо нейлона v2. Сталь — главный инструмент авторов песен, а успех Smart Guitar и просьбы добавить гитариста в Logic подтверждают спрос. *Метрика:* ≥ 75 % предпочтений против текущих сэмплов; загрузка ≤ 25 МБ.

**На потом:**
- магазин паков и Background Assets;
- записанная акустическая установка (все найденные открытые наборы под CC BY);
- записанные IR и стереошины;
- сатурация с оверсэмплингом;
- гитарные артикуляции на физической модели;
- генерация аудио, как в Suno и Udio: правовой риск, и она противоречит принципу редактируемого проекта.

**Метрика всей сборки:** доля сессий, закончившихся экспортом или «Поделиться», в сравнении со сборкой 57.

**Что не подтверждено:**
- Устаревание ODR в iOS 27 известно только из стороннего разбора, в release notes Apple я его не проверял.
- Размеры паков GarageBand нигде не опубликованы.
- Источник Meta для стальной гитары я не проверял, это данные архитектора.
- Ни один файл не менялся.
