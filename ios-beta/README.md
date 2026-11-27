# FastDrop β — нативная iOS-версия (Swift + Metal)

Порт Flutter-приложения на SwiftUI. Весь код на Swift, визуал на Metal:

| Что | Где |
|---|---|
| Фон с зелёными волнами (MTKView, свой рендер-пайплайн) | `Render/MetalBackground.swift`, `Render/Shaders.metal` (`bgVertex`/`bgFragment`) |
| «Жидкое стекло»: тень, кромка, блик, перелив | `glassRim` (SwiftUI `colorEffect`) |
| Круги ожидания на главной карточке | `pulseRings` |
| Полоса прогресса со свечением и бегущим бликом | `glassProgress` |
| Сеть, протокол, очередь, история | `Network/*`, `App/AppModel.swift` |

Протокол полностью совместим с Flutter/Android, Linux и Windows 7 версиями:
TCP `14680` (заголовок `имя|размер\n` → ответ `0\n` → байты), UDP `14681` (`FASTDROP_READY|ОС|имя`).

## Сборка на GitHub

1. Положите папку `ios-beta/` и файл `.github/workflows/ios-beta.yml` в корень репозитория.
2. Push в `main` (или Actions → *iOS Beta* → Run workflow).
3. IPA появится в артефактах job-а: `FastDrop-beta-unsigned.ipa`.
4. Релиз с IPA: `git tag ios-beta-1 && git push --tags`.

IPA **без подписи** — ставьте через Sideloadly / AltStore / TrollStore (подпись ставится при установке).
Bundle ID: `com.kiabi.fastdrop.beta`.

## Локально

```
brew install xcodegen
cd ios-beta && xcodegen generate && open FastDropApp.xcodeproj
```
Минимум iOS 17 (шейдеры SwiftUI `colorEffect`/`visualEffect`).

## Отличия от Flutter-версии

- Выбор папки сохранения — через системный выбор папки (security-scoped bookmark), а не ввод пути.
- Перетаскивание файлов — нативный `onDrop` вместо UIDropInteraction + MethodChannel.
- Просмотр принятого файла — Quick Look.
- Во время передачи экран не гаснет.
