# La Grilla support / Поддержка

[Create an issue / Создать обращение](https://github.com/alexgazin/la-grilla/issues)

Include the app version/build, iPhone model, iOS version, audio route and steps to reproduce. Attach a small example only if it contains no private recordings. Portable projects include their original voice assets. Never post credentials, signing keys or personal recordings in a public issue.

Укажите версию приложения, модель iPhone, версию iOS, аудиовыход и шаги воспроизведения проблемы. Прикладывайте пример только без личных записей. Переносимые проекты содержат исходные записи голоса. Не публикуйте ключи, пароли и личные записи в открытых обращениях.

- **No sound:** check track mute/solo, master level, selected output and the iPhone's volume. Retry the audio engine if an error is visible. Bluetooth audio can add latency; wired/USB monitoring is preferable for recording.
- **Нет звука:** проверьте mute/solo, мастер, выбранный выход и громкость iPhone. При ошибке нажмите повторный запуск аудио. Bluetooth-аудио добавляет задержку; для записи предпочтительны проводные/USB-наушники.
- **Voice recording or voice commands unavailable:** check the iOS microphone permission. Voice commands are recognised on the device by a speech model that downloads on first use (Settings › Voice); the audio is never sent.
- **Недоступны запись голоса или голосовые команды:** проверьте разрешение iOS на микрофон. Голосовые команды распознаются на устройстве моделью, которая загружается при первом использовании (Настройки › Голос); звук никуда не отправляется.
- **Claude is not connected:** the App Store version uses the La Grilla server; otherwise add your Claude API key, or a server address and access code, in Settings › Claude, and allow the kind of data a feature asks for. "Today's Claude limit is reached" means the server's daily limit; it resets the next day. Exact commands (tempo, key, chords, transpose) and the offline composer work without Claude.
- **Claude не подключён:** версия из App Store работает через сервер La Grilla; иначе добавьте свой ключ Claude API или адрес и код доступа сервера в Настройках › Claude и разрешите вид данных, который просит функция. «Дневной лимит Claude исчерпан» — лимит сервера, он обнуляется на следующий день. Точные команды (темп, тональность, аккорды, транспонирование) и офлайн-композитор работают и без Claude.
- **Voice draft needs review:** live project edits can change the melody's context. Use Review against current project to preserve the recording and manual corrections, review its placement, then apply. Restore a deleted or shortened target section, or record a new take.
- **Нужно проверить голосовой черновик:** живая правка проекта меняет контекст мелодии. Нажмите «Проверить с текущим проектом», проверьте положение нот и примените результат; исходная запись и ручные исправления сохраняются. Если секция удалена или стала слишком короткой, восстановите её или запишите новый напев.
- **A save failed:** keep the app open, free storage, then use Retry or Save copy. An invalid project can be recovered from its backup as a separate copy in Projects.
- **Ошибка сохранения:** оставьте приложение открытым, освободите место и нажмите «Повторить» или «Сохранить копию». Повреждённый проект можно восстановить отдельной копией из резервного файла в разделе «Проекты».
- **MIDI notes stick:** use Panic, reconnect the device and refresh endpoints. Check the input channel and selected destination. External instruments control their own sound and effects.
- **Зависли MIDI-ноты:** нажмите Panic, переподключите устройство и обновите список. Проверьте входной канал и выбранный выход. Звук и эффекты внешнего инструмента настраиваются в нём.
- **Report a song, a person or a Claude answer:** use Report in the app (under a remix's credit, in a room participant's menu, or Settings › Shared songs and rooms › Report a problem). It opens an issue titled "Report: …" with the reason filled in; add only what you saw, nothing private. Block people in the same places; blocked names are listed in Settings › Shared songs and rooms. We read reports every day and answer in the issue.
- **Пожаловаться на песню, человека или ответ Claude:** нажмите «Пожаловаться» в приложении (под автором ремикса, в меню участника комнаты или в Настройках › Чужие песни и комнаты › Сообщить о проблеме). Откроется обращение с заголовком «Report: …» и причиной; добавьте только то, что видели, без личных данных. Там же можно заблокировать человека; список — в Настройках › Чужие песни и комнаты. Мы читаем жалобы каждый день и отвечаем в обращении.

[Privacy EN](../privacy/en.md) · [Конфиденциальность](../privacy/ru.md)
