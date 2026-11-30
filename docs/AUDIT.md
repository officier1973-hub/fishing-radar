# Полный аудит и технический паспорт проекта: Fishing Radar (FishRadar)

**Дата актуализации:** 30 ноября 2026  
**Версия приложения:** `0.3.0+3` (MVP+, Android)  
**Текущий этап:** Реализованы и собраны в релизный APK:
* **Инфра / CI:** `flutter analyze` + `flutter test` (`test/models_test.dart`) + автосборка `FishRadar.apk` на JDK 21, актуализирован `README.md`.
* **Блок 1:** Чистые карты (Карта / Спутник / Гибрид), водные знаки и судовой ход (`WaterwayService` + слой знаков), кольца, линейка, фоновый GPS-трек, навигация на точку/берег, 30-дневный авто-кеш и `.mbtiles` (основа/слой).
* **Блок 2:** UGC-точки с фото и офлайн-очередью (`path_provider` + очистка старых фото в Storage), «Круги доверия» с кодами дружбы, региональные чаты Realtime.
* **Блок 3:** Погода Open-Meteo (давление мм рт. ст., тренд 6ч), индекс клёва (0–100 + 24ч), нерестовый календарь (7 регионов).
* **Блок 4 (в репозитории):** Личный дневник выездов, статистика, шаблоны снастей и привязка треков (`diary_entry.dart`, `diary_service.dart`, `diary_page.dart`).
* **Блок 6 (частично):** Полный экспорт и импорт **GPX 1.1** (`GpxService`) для треков лодки и точек клёва — протестировано на телефоне.

---

## 1. Концепция и цели (Vision)

* **Название:** Fishing Radar (на рабочем столе Android — `FishRadar`, `applicationId`: `ru.fishingradar.fishing_radar`).
* **Тип:** Гиперлокальное мобильное приложение для рыбаков (UGC-точки глубин, уловов, треки, GPX-обмен, прогноз клёва, дневник выездов и комьюнити).
* **Проблема:** Поиск перспективных точек и учёт глубин требуют дорогого оборудования или платных карт, на воде пропадает связь, а делиться секретными точками страшно из-за «выбивания» мест.
* **Решение:** Картографическое приложение с чистой картой (без искусственных кругов глубин, линий свалов и фейковой тепловой карты): точечные маркеры с цветной шкалой глубин (`<3м`, `3–7м`, `7–12м`, `>12м`), подложки карты/спутника/гибрида, подключаемые водные знаки и фарватер, офлайн-режим (30-дневный авто-кеш + `.mbtiles`), запись фоновых GPS-треков, экспорт/импорт `.gpx`, «Круги доверия» с кодами дружбы, фото-отчёты с офлайн-очередью, чаты водоёмов в реальном времени, прогноз погоды с индексом клёва, календарь нерестовых запретов и личный дневник со снастями.
* **Целевая аудитория:** Спиннингисты (с лодки и с берега), карпятники, зимние рыбаки.
* **Конкуренты:** Dap Drift (платный), Клёвая рыбалка (соцсеть).
* **УТП:** Бесплатность, фокус на реальных промерах, `.mbtiles` и `.gpx`, защита секретных мест с гибким доступом для друзей, автономная работа на воде без интернета.

---

## 2. Рабочий процесс и критичные правила CI/CD (ОБЯЗАТЕЛЬНО К ПРОЧТЕНИЮ!)

Любой разработчик или ИИ, продолжающий этот проект, **обязан соблюдать следующие правила**:

1. **Разработка только в браузере на Mac:** весь код редактируется через веб-интерфейс GitHub (`github.com`) или веб-редактор `github.dev` (клавиша `.` в репозитории).
2. **Нет локального SDK:** у владельца нет локально установленных Flutter SDK, Android Studio, терминала сборки и `adb`. **Запрещено предлагать локальные команды** (`flutter pub get`, `flutter run`, `flutter analyze`, `git push` и т.п.).
3. **Единственный контур проверки и сборки — GitHub Actions (`.github/workflows/android.yml`):** при каждом коммите в `main`/`master` CI запускает:
   * `flutter pub get`
   * `flutter analyze --no-fatal-infos`
   * `flutter test`
   * `flutter build apk --release --dart-define=SUPABASE_URL=... --dart-define=SUPABASE_KEY=...` → артефакт `FishRadar.apk`.
4. **Формат выдачи кода и защита от обрезания в браузере:**
   * Обновления выдаются **строго по 1–2 полных файла за сообщение** с точными путями (`lib/...`) и пошаговой инструкцией (`Cmd+A` → `Backspace` → **Копировать** → `Cmd+V`).
   * **Критично:** при вставке больших файлов (`lib/pages/map_page.dart` ~1450 строк, `lib/services/gpx_service.dart` ~515 строк) в `github.dev` браузер иногда **обрезает буфер на середине** (например, на 351-й или 822-й строке). Всегда указывать точную **последнюю строку** и примерное число строк файла для проверки перед коммитом. При повторном обрезании в `github.dev` вставлять через классический редактор `github.com` (*Edit this file*).
   * Если нужно изменить существующий файл, актуального кода которого нет в текущем чате — **сначала запросить его актуальный код у владельца**, чтобы не затереть недавние правки.
5. **Правило текстов интерфейса:** в UI приложения и публичном `README.md` **не упоминать названия `OSM` и `OpenSeaMap`** — использовать формулировки «Карта», «Спутник», «Гибрид», «Водные знаки и фарватер».
6. **Папка `android/` в репозитории не участвует в сборке:**
   * В начале `.github/workflows/android.yml` выполняется `rm -rf android /tmp/scaffold` и заново генерируется чистый Android-проект через `flutter create --platforms=android --org ru.fishingradar --project-name fishing_radar /tmp/scaffold`.
   * Все разрешения (`INTERNET`, `ACCESS_FINE_LOCATION`, `ACCESS_COARSE_LOCATION`, `FOREGROUND_SERVICE`, `FOREGROUND_SERVICE_LOCATION`, `WAKE_LOCK`, `POST_NOTIFICATIONS`, `CAMERA`), имя `FishRadar`, `EnableImpeller=false` и генерация иконок прописываются **только в `.github/workflows/android.yml`**.
   * Старые файлы внутри `android/` в репозитории игнорируются CI (пустой `android/local.properties` рекомендуется удалить, если ещё остался).
7. **Обязательна Java 21 в CI (не понижать до 17!):**
   * Flutter `3.50.0` (`stable` на `ubuntu-24.04`) использует AGP `9.3.x`, анализатор которого (`lintVitalAnalyzeRelease`, в частности `:image_picker_android`) вызывает `java.util.List.removeLast()` из JDK 21. На JDK 17 сборка падает с `NoSuchMethodError`. В `android.yml` должна стоять **`java-version: '21'`** (`temurin`).
8. **Зеркала Gradle в CI (не удалять и не менять порядок!):**
   * На раннерах `ubuntu-24.04` загрузка Kotlin-артефактов внутри `project ':gradle'` падает на редиректах `plugins.gradle.org` → `repo.maven.apache.org` (403/429).
   * В `android.yml` настроен `~/.gradle/init.d/maven-central-mirror.gradle`.
   * **Критичный порядок в `settingsEvaluated`:** сначала Google (`maven-central.storage-download.googleapis.com`), затем JetBrains (`cache-redirector.jetbrains.com/maven-central`), затем `gradlePluginPortal()` и JetBrains Plugin Portal (`cache-redirector.jetbrains.com/plugins.gradle.org/m2`), и **строго последним** `mavenCentralBehindMirror` (`repo.maven.apache.org`).
9. **Генерация иконок и экрана запуска из SVG:**
   * Векторный исходник лежит в `assets/icon/fish_radar_icon.svg` (Вариант 1 «Ночной эхолот»: фон `#041E2B`, бирюзовые кольца `#00E5FF`, золотая рыба `#FFB703`).
   * В CI `rsvg-convert` (`librsvg2-bin`) генерирует `mipmap-*/ic_launcher.png`, адаптивный `ic_launcher_foreground.png` (убирая `<rect id="bg".../>`), `colors.xml` и `launch_background.xml`.
10. **Защита от белого экрана на Android:**
    * В `AndroidManifest.xml` (через `android.yml`) выставлен `EnableImpeller = false`.
    * В `lib/main.dart` вызов `runApp()` выполняется синхронно, `ApiService.initSupabase()` идёт в фоне с таймаутом 5 сек, а `ErrorWidget.builder` показывает текст ошибки на тёмном фоне.
11. **Критичные технические правила в Dart-коде:**
    * **`OfflineMapService.createTileProvider()`:** карта `headers` должна быть изменяемой (`<String, String>{...}`, без `const`), иначе `flutter_map` падает с `Cannot modify unmodifiable map`.
    * **`OfflineMapService.downloadMbtilesFromUrl()`:** использовать локальную не-nullable ссылку `final writeSink = partFile.openWrite()`.
    * **API `file_picker: ^13.4.0` (ВАЖНО, в 13.x сломаны старые вызовы!):**
      * Выбор одного файла: `final picked = await FilePicker.pickFile();` (статический метод, возвращает `PlatformFile?`, а не `FilePickerResult?`, `FilePicker.platform` удалён).
      * **Не передавать** `type: FileType.custom` / `allowedExtensions: ['gpx']` или `['mbtiles']` — на Android системный SAF блокирует выбор нестандартных расширений; формат проверяется в Dart после чтения.
      * Сохранение файла: `await FilePicker.saveFile(dialogTitle: ..., fileName: ..., bytes: Uint8List)` (возвращает `Uri?`; `fileName` и `bytes` обязательны; не передавать нестандартный `mimeType`, чтобы Android не дописывал `.xml` к `.gpx`).
    * **`GpxService.sanitizeFileName`:** заменять `RegExp(r'[\\/:*?"<>|\s_]+')` на `'_'` в один проход, чтобы пробел после двоеточия не давал двойное `__`.
    * **`WaterwayService` (Overpass API):** в `HttpClient` обязательно выставлять `req.contentLength = bodyBytes.length;` (без этого `Transfer-Encoding: chunked` рвётся прокси-серверами) и не запускать параллельные запросы (очередь `_inFlightNetwork`).

---

## 3. Стек технологий

* **Flutter / Dart SDK:** Flutter `stable` (`3.50.0` в CI), Dart `>=3.10.0 <4.0.0`, Material 3 (`seedColor: #006D77`).
* **CI Java / Android:** Temurin JDK 21, AGP 9.3.x, `ubuntu-24.04`.
* **Карты и офлайн-тайлы:** `flutter_map: ^8.3.2`, `flutter_map_mbtiles: ^1.1.0`, `mbtiles: ^0.5.1`, `latlong2: ^0.10.1`.
* **Геолокация:** `geolocator: ^14.1.1` (включая `AndroidSettings` + `ForegroundNotificationConfig` для фонового трекинга).
* **Фото и файлы:** `image_picker: ^1.1.2`, `file_picker: ^13.4.0`, `path_provider: ^2.1.5`.
* **Бэкенд:** `supabase_flutter: ^2.18.3` (Auth, PostgREST, RPC, Realtime Channels, Storage; ключи `SUPABASE_URL`, `SUPABASE_KEY` через `--dart-define`).
* **Погода и водные пути:** встроенный `dart:io` `HttpClient` (Open-Meteo для погоды, Overpass API для векторного фарватера, с опциональным `--dart-define=OVERPASS_URL`).
* **Локальное хранилище, утилиты и тесты:** `shared_preferences: ^2.3.5`, `intl: ^0.20.2`, `flutter_lints: ^5.0.0`, `flutter_test`.

*(Замечание по Flutter 3.47+: `flutter analyze` выводит `info` о депрекации `package:flutter/material.dart` в пользу `package:material_ui/material_ui.dart` — сборке не мешает благодаря `--no-fatal-infos`.)*

---

## 4. Полная структура проекта и назначение файлов

```text
officier1973-hub-fishing-radar/
├── .github/
│   └── workflows/
│       └── android.yml                 # CI/CD: JDK 21, зеркала Gradle, права, иконки из SVG, analyze, test, FishRadar.apk
├── android/                            # Наследие шаблона (удаляется и пересоздаётся в CI; local.properties удалить если остался)
├── assets/
│   └── icon/
│       └── fish_radar_icon.svg         # Векторный исходник иконки приложения и цвета фона
├── docs/
│   └── AUDIT.md                        # Этот документ (технический паспорт и аудит)
├── supabase/
│   └── schema.sql                      # SQL-схема: точки, профили/друзья, get_spots_nearby, чат, бакет фото + DELETE RLS
├── test/
│   └── models_test.dart                # Unit-тесты: FishingSpot, Круг доверия, BoatTrack, ChatMessage, TrustedPeer, WeatherService, GpxService
├── lib/
│   ├── main.dart                       # Точка входа, ErrorWidget, тема, неблокирующий initSupabase
│   ├── models/
│   │   ├── fishing_spot.dart           # Модель точки клёва (точные/публичные координаты, isTrustedFriend, фото, синк)
│   │   ├── boat_track.dart             # Модель сохранённого GPS-трека лодки (duration, avgSpeedKmh, points)
│   │   ├── chat_message.dart           # Модель сообщения регионального чата
│   │   └── diary_entry.dart            # Модели журнала выездов и шаблонов снастей (Блок 4)
│   ├── pages/
│   │   ├── map_page.dart               # Главный экран: карта/спутник/гибрид, .mbtiles, фарватер, кольца, линейка, треки, навигация, GPX, погода
│   │   ├── report_page.dart            # Создание/редактирование точки клёва + фото + вставка снастей
│   │   ├── auth_page.dart              # Вход/регистрация, гостевой вход, «Круг доверия» (код + друзья)
│   │   ├── chat_page.dart              # Чаты по водоёмам (Realtime + переподключение)
│   │   └── diary_page.dart             # Личный дневник выездов, статистика и шаблоны снастей (Блок 4)
│   ├── services/
│   │   ├── api_service.dart            # Auth, Storage (upload+delete), CRUD, importSpotsBatch (GPX), офлайн-фото, друзья, чат
│   │   ├── location_service.dart       # Права GPS, текущая позиция, фоновый трекинг Android
│   │   ├── track_service.dart          # Локальное хранение треков (saveTracksBatch для GPX) и настроек слоёв/.mbtiles
│   │   ├── gpx_service.dart            # Чистый Dart GPX 1.1: buildGpx (приватность 250 м), parseGpx (<wpt>/<trk>/<rte>), FilePicker
│   │   ├── offline_map_service.dart    # 30-дневный кеш тайлов + импорт/скачивание/Supabase-список и провайдеры .mbtiles
│   │   ├── weather_service.dart        # Open-Meteo (кеш, мм рт. ст., тренд 6ч), индекс клёва 0–100, нерестовый календарь
│   │   ├── waterway_service.dart       # Вектор фарватера/знаков/слипов (очередь, TTL-кеш 7 дней, Overpass + OVERPASS_URL)
│   │   └── diary_service.dart          # Локальное хранение выездов, шаблонов снастей и статистики (Блок 4)
│   └── widgets/
│       ├── map_sheets.dart             # Панели слоёв/фильтров, .mbtiles, треков (экспорт 1 трека в GPX) и showGpxExchangeSheet
│       └── weather_sheet.dart          # Нижняя панель: вкладки «Погода и клёв» (24ч) и «Нерест и запреты»
├── pubspec.yaml                        # Версия 0.3.0+3, зависимости и настройки пакета
└── README.md                           # Публичное описание проекта для GitHub (актуально под 0.3.0+3 + GPX + Дневник)
