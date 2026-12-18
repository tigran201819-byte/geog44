# Geode ZeroJIT — 120 Гц (GD 2.2091 + Geode v6.1.0+ + LiveContainer + iOS 27 Beta 2)

Полностью собственный установщик **Geode для iOS БЕЗ JIT**, собранный с нуля на Xcode (`macos-15`), со встроенной поддержкой **120 Гц (ProMotion)** на **iPhone 13 Pro Max** и **iOS 27 Beta 2**.

## Чем отличается от сторонних лаунчеров
- **0% кода JIT / StikDebug / `TuliphookJIT.js`**: работает только в чистом **JIT-Less** режиме.
- **Всегда актуальный Geode**: скачивает последний официальный `Geode.ios.dylib` (`v6.1.0+` под `GD 2.2091`) напрямую с `https://api.geode-sdk.org/v1/loader/versions/latest` с проверкой SHA-256.
- **Статический патчер на базе TulipHook**: сам добавляет `__CUSTOM` / `__STORAGE` сегменты в `GeometryJump`, записывает ARM64-трамплины и хуки модов `.geode`, после чего собирает готовый `GeometryDash-2.2091-Geode-120Hz.ipa` прямо на iPhone.
- **Стабильные 120 Гц**:
  - `ANGLEGLKit` + `libEGL` + `libGLESv2` (Metal-бэкенд вместо 60-герцового OpenGL ES);
  - `CAHighFPS.dylib` с `CAMetalLayer.maximumDrawableCount = 3` (Triple Buffering), форсированием `120` FPS в `CADisplayLink`/`CADynamicFrameRateSource` и безопасной паузой в фоне;
  - `Info.plist` с `CADisableMinimumFrameDurationOnPhone`, `CADisableMinimumFrameDuration` и `GCSupportsGameMode = true`.

---

## Как пользоваться на iPhone (LiveContainer + iOS 27 Beta 2)

1. Установи `GeodeZeroJIT-120Hz-iOS27.ipa` в **LiveContainer (Nightly)**.
2. Открой **GeodeZeroJIT**:
   - Нажми **1. Выбрать Geometry Dash 2.2091 (.ipa)** (или укажи прямую ссылку на расшифрованный `.ipa` версии `2.2091`).
   - Нажми **2. Скачать официальный Geode (api.geode-sdk.org)**.
   - При желании добавь моды `.geode` кнопкой **3**.
   - Убедись, что тумблер **120 Гц ProMotion** включён, и нажми **4. Собрать 120 Гц IPA (Без JIT)**.
3. Когда сборка закончится, в меню «Поделиться» отправь готовый `GeometryDash-2.2091-Geode-120Hz.ipa` прямо в **LiveContainer**.
4. В **LiveContainer** для установленного `Geometry Dash`:
   - Зажми иконку → **Settings** → **обязательно ВЫКЛЮЧИ `Spoof SDK Version`** *(критично на iOS 27 Beta 2, иначе вылет на старте)*.
   - Убедись, что в LiveContainer импортирован сертификат SideStore (**Import Certificate from SideStore**).
   - В настройках iPhone отключи **Ограничение частоты кадров** и **Режим энергосбережения**.
5. Запускай `Geometry Dash` из LiveContainer — Geode и **120 Гц** работают сразу **без JIT**!
