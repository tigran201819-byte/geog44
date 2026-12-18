# Geode JIT-Less 120 Гц (GD 2.2091 App Store + LiveContainer + iOS 27 Beta 2 + iPhone 13 Pro Max)

Сборка **только в режиме JIT-Less** (без JIT, без StikDebug и без `TuliphookJIT.js`) под последнюю версию **Geometry Dash 2.2091 из App Store** и **Geode v6.1.0+** для **LiveContainer** на **iOS 27 Beta 2**.

## Что исправлено
1. **Сразу настроен на JIT-Less (`JITLESS = YES`)** и убрана схема `stikjit` — не нужен компьютер, StikDebug и JIT-скрипты.
2. **Официальная проверка App Store (`Verify Geometry Dash` → `Download`)**: автоматически скачивает GD `2.2091` и последний `Geode.ios.dylib` (`v6.1.0+`) после подтверждения купленной игры в App Store.
3. **Полноценные 120 Гц в JIT-Less (фикс Issue #234)**:
   - `ANGLEGLKit.framework`, `libEGL.framework`, `libGLESv2.framework` продублированы из `GDFrameworks/` в `Frameworks/`.
   - `Geode120HzFix.dylib` сразу открывает пункт **«Enable 120hz (Experimental)»**, сохраняет патч `OpenGLES -> ANGLEGLKit` при каждом перепатче модов в JIT-Less и обновляет `PATCH_CHECKSUM`.
   - `CAHighFPS.dylib` форсирует `120` FPS, включает **Triple Buffering** (`CAMetalLayer.maximumDrawableCount = 3`) и безопасно ставит рендер на паузу в фоне (стабильно на iOS 27 Beta 2).
   - В `Info.plist` добавлены `CADisableMinimumFrameDurationOnPhone`, `CADisableMinimumFrameDuration` и `GCSupportsGameMode = true`.

---

## Установка в LiveContainer на iOS 27 Beta 2

1. Убедись, что на iPhone установлен **Geometry Dash 2.2091 из App Store** и **LiveContainer + SideStore (Nightly)**.
2. Импортируй `Geode-JITLess-120Hz-GD2.2091-iOS27.ipa` в **LiveContainer** (**Private App**, не Shared!).
3. Зажми иконку **Geode** в LiveContainer → **Settings**:
   - **Spoof SDK Version** → **ВЫКЛ** *(обязательно на iOS 27 Beta 2, иначе вылет на запуске!)*
   - **Fix File Picker** → **ВКЛ**
   - **Fix Local Notification** → **ВКЛ**
   - **Use LiveContainer's Bundle ID** → **ВКЛ**
   - **Don't Inject TweakLoader** → **ВКЛ**
   - **Don't Load TweakLoader** → **ВКЛ**
4. В **LiveContainer → Settings**:
   - Нажми **Import Certificate from SideStore**.
   - Прокрути вниз, нажми **5 раз на номер версии LiveContainer** → нажми **Export Cert**.
5. Открой **Geode**:
   - Нажми **Verify Geometry Dash** (подтвердит игру из App Store) → вернись в Geode и нажми **Download**.
   - Открой настройки Geode → убедись, что **Enable JIT-Less** включён → нажми **Test JIT-Less Mode**.
   - Включи **Enable 120hz (Experimental)** → нажми **Launch**!

## Стабильные 120 Гц на iPhone 13 Pro Max
- В настройках iPhone отключи **Универсальный доступ → Движение → Ограничение частоты кадров** и **Режим энергосбережения**.
- Прогресс со своего основного аккаунта переносится через **Settings → Account → Save / Load** внутри игры.
