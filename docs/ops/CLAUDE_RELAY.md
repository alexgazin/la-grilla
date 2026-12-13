# Claude для тестировщиков: ретранслятор на Railway

Сейчас приложение тестируют несколько музыкантов на ключе владельца. Ключ не попадает ни в IPA, ни в репозиторий, ни на телефоны тестировщиков. Он лежит в переменной сервиса на Railway. Приложение ходит к Claude через этот сервер по коду доступа. Тестовая IPA несёт свой код, поэтому Claude работает сразу после установки: без ключа и без ссылки. Как делать это для продакшена (пункт 20), владелец решит позже.

## Что развёрнуто

| Что | Значение |
|---|---|
| Проект Railway | `la-grilla`, окружение `production` |
| Сервис | `claude`, собран из `server/claude-proxy` (Dockerfile, Node 22) |
| Адрес | `https://claude-production-55eea526.up.railway.app` |
| Том | `/data`, хранит счётчики `usage.json`, чтобы дневные лимиты переживали перезапуск |
| Проверка | `GET /health` → `{"ok":true,"key":true}` |

Код тот же, что был написан для Cloudflare Worker (`src/index.js`, `src/policy.js`); `src/node.js` запускает его как обычный Node-сервер. Сервер проверяет:
- код доступа;
- модель из белого списка;
- `max_tokens` не больше 16 000;
- только текст плюс одно фото в последнем сообщении;
- длину запроса;
- дневной лимит на код.

Тела запросов не логируются и не сохраняются.

## Переменные сервиса

Значения есть только в Railway.

| Переменная | Что |
|---|---|
| `ANTHROPIC_API_KEY` | ключ владельца |
| `ACCESS_CODES` | коды через запятую: `код` или `код:лимит_в_день`. Здесь код IPA (с лимитом `:150`) и личные коды тестировщиков вида `t1-xxxxxxxx` |
| `ALLOWED_MODELS` | `claude-opus-5-5,claude-sonnet-5-5,claude-haiku-5-5` |
| `DAILY_LIMIT` / `DAILY_IMAGE_LIMIT` | 60 запросов и 20 фото в день на код, если у кода нет своего лимита |
| `GLOBAL_DAILY_LIMIT` | потолок запросов в день на все коды вместе (по умолчанию 1000) |
| `USAGE_FILE` | `/data/usage.json` |
| `PORT` | `8080` |

## Как подключить музыканта

### Главный путь: код встроен в IPA

Тестировщику достаточно поставить IPA. В сборке два ключа `App/Info.plist`:
- `GrillaClaudeServerURL` — адрес сервера;
- `GrillaClaudeAccessCode` — код доступа тестовой сборки. Значение есть только в `Info.plist` и в `ACCESS_CODES` на Railway; в документы его не пишем.

Как приложение выбирает подключение (`ClaudeSettings.resolved` в `AudioRuntime/ClaudeConnection.swift`):
1. Свой ключ («Мой ключ Claude» с ключом в Связке ключей) или свой код (введён руками или пришёл по ссылке) главнее.
2. Иначе запросы идут на встроенный сервер со встроенным кодом в заголовке `x-lagrilla-code`. Встроенный код уходит только на встроенный сервер.
3. Если ничего не сохранено, Настройки › Claude открываются на «Сервере La Grilla».

В Настройках › Claude видно «Claude подключён · встроенный доступ» (со своим кодом или по ссылке — «Claude подключён · код доступа»; в 66 слово «тест» убрано из интерфейса по правилу 2.2). Поле кода остаётся пустым: встроенный код приложение не показывает. Музыкант может переключиться на свой ключ; как только ключ сохранён, запросы идут с ним.

Согласие на отправку запросов приложение по-прежнему спрашивает при первом обращении к Claude, одним касанием.

UI-тесты (`--uitesting`) встроенный код не видят, кроме запуска с `--builtin-claude`, поэтому тесты «Claude не подключён» не меняются.

### Необязательно: личный код по ссылке

Нужен, если тестировщику нужен свой лимит или отдельный код, который можно отозвать, не трогая остальных.

1. Отправить ему ссылку `https://claude-production-55eea526.up.railway.app/join?code=<код>`. Мессенджеры делают https-ссылки кликабельными.
2. Страница открывает `lagrilla://claude?code=<код>`. Приложение включает «Сервер La Grilla» с этим кодом и показывает «Claude включён для теста». Личный код главнее встроенного.
3. Если ссылка не открылась: Настройки › Claude › «Сервер La Grilla», ввести код вручную.

## Как отозвать или добавить код

Поменять `ACCESS_CODES` в переменных сервиса. Railway перезапустит сервис, и старый код сразу получит 401.

Код IPA отзывается так же: убрать его из `ACCESS_CODES`. Установленные IPA с этим кодом сразу перестанут получать ответы Claude («Ключ или код доступа не принят»), а шаблоны и команды на iPhone продолжат работать. Для новой IPA завести новый код, вписать его в `GrillaClaudeAccessCode` и в `ACCESS_CODES` с лимитом `:150`.

## Деньги

По замерам один запрос стоит $0,001–0,06 (`docs/ai/CLAUDE_COMPOSER.md`). Лимит 60 запросов в день на личный код ограничивает худший случай примерно $3,6 в день на тестировщика. Код IPA общий для всех, кто поставил сборку: его лимит 150 запросов в день, то есть не больше примерно $9 в день. `GLOBAL_DAILY_LIMIT` ограничивает все коды вместе. Обычно выходит в десятки раз меньше.

## Проверено 2 декабря 2026

- `/health` отвечает, ключ на месте.
- Чужой код получает 401.
- Реальный запрос к `claude-haiku-5-5` через код тестировщика вернул ответ.
- `/join` отдаёт ссылку в приложение и не пропускает HTML в коде.
- Тесты сервера: `npm test`, 10 из 10.

## 70 · Studio version (fal.ai)

The same `claude` service relays the "Studio version" button to ACE-Step 1.5 on fal.ai. The fal key lives only in the `FAL_KEY` service variable; the app reaches it with the same access code (`x-lagrilla-code`).

| Route | What it does |
|---|---|
| `POST /fal/upload` | Returns a signed fal CDN slot (`upload_url`, `file_url`); the app PUTs the rendered song (m4a) there |
| `POST /fal/studio` | Starts `fal-ai/ace-step-1.5/cover`: `source_audio_url` (fal CDN only), `prompt`, `bpm`, `key_scale`, `cover_strength` 0.2–1, `seed` |
| `POST /fal/loop` | Starts a 10–30 s instrumental loop (`fal-ai/ace-step-1.5`) |
| `GET /fal/result/<id>` | `pending` (with queue position), `done` with `audio_url`, or `failed` |

| Variable | What |
|---|---|
| `FAL_KEY` | fal.ai key of the owner |
| `FAL_DAILY_LIMIT` | starts per code per day (30) |
| `FAL_GLOBAL_DAILY_LIMIT` | starts per day for all codes together (100) |

Cost: $0.0003 per output second, about $0.03–0.05 per 2–3-minute song. Out of balance: 402, the app says "The studio balance is used up". `/health` shows `"studio": true` when the key is set.

The first job after a quiet spell can wait in fal's queue for several minutes (seen: about 10); later ones take 8–16 s. The app keeps polling for up to 15 minutes and shows the queue position.
