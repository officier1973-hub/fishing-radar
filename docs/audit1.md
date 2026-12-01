# Технический паспорт и полный аудит проекта FishRadar (Fishing Radar)

**Актуально на:** 01.12.2026  
**Название пакета / приложения:** `fishing_radar` / `FishRadar` (`Fishing Radar`)  
**Версия:** `0.3.0+3`  
**Android Application ID:** `ru.fishingradar.fishing_radar`  
**Стек:** Flutter (канал `stable`, Dart `3.10+`, Material 3) + Supabase (PostgreSQL, PostgREST, RPC, Auth, Realtime, Storage)

---

## 1. Как устроена разработка (ОБЯЗАТЕЛЬНО для любого нового чата)

Этот раздел задаёт жёсткие правила взаимодействия с владельцем проекта:

1. **Среда владельца проекта:**
   - Работа ведётся на **Mac исключительно в браузере** через `github.dev` / `github.com`.
   - У пользователя **НЕТ** локально установленных Flutter SDK, Android Studio, терминала, эмулятора и `adb`.
   - **Запрещено** предлагать локальные команды (`flutter pub get`, `flutter run`, `flutter test`, `dart analyze`, `adb install`).
   - Проверка кода и сборка происходят **только через GitHub Actions**, а ручное тестирование — установкой собранного **release APK** на Android-телефон.

2. **Формат выдачи кода (критично для `github.dev`):**
   - Выдавать **строго 1–2 полных файла за одно сообщение** (следующую партию — после подтверждения «готово» от пользователя).
   - Нельзя давать фрагменты/диффы с `...` — пользователь заменяет файл целиком по схеме `Cmd+A` → `Backspace` → Copy → `Cmd+V`.
   - Для каждого файла обязательно указывать:
     1. Точный путь от корня репозитория (например, `lib/pages/map_page.dart`).
     2. Примерное количество строк.
     3. **Точную последнюю строку файла** (браузер при вставке больших файлов >900 строк в `github.dev` иногда обрезает хвост — пользователь сверяет последнюю строку перед коммитом).

3. **Правило чтения файлов перед правкой:**
   - **Никогда** не переписывать файл по памяти, если его полного актуального кода нет в текущем чате. Сначала запросить нужные файлы у пользователя.

4. **Правило текстов интерфейса и документации:**
   - **Никогда не упоминать `OSM` и `OpenSeaMap`** ни в текстах UI приложения, ни в `README.md`.
   - Допустимые названия в UI: «Карта», «Спутник», «Гибрид», «Водные знаки и фарватер», «Рельеф берегов».

5. **Обязательное правило обновления стартовых экранов возможностей:**
   - При каждом добавлении, удалении или заметном изменении пользовательского функционала **обязательно обновлять** `lib/pages/features_tour_page.dart` (`FeaturesTourPage.slides` и дату `FeatureTourService.catalogUpdatedDate`).

6. **Правило миграций базы данных (`supabase/schema.sql`):**
   - Изменение файла `supabase/schema.sql` в Git само по себе не меняет облачную БД.
   - При любом изменении таблиц, политик или функций (особенно при изменении возвращаемых колонок `RETURNS TABLE` в `get_spots_nearby`) обязательно выдать готовый идемпотентный SQL-патч (`ALTER TABLE ... ADD COLUMN IF NOT EXISTS ...`, `DROP FUNCTION IF EXISTS ...; CREATE OR REPLACE FUNCTION ...`) для ручного запуска в **Supabase SQL Editor**.

---

## 2. Все ключевые ссылки проекта и сервисов

### 2.1. Инфраструктура разработки и сборки
- **Репозиторий и Web IDE:**
  - GitHub: `https://github.com/officier1973/fishing-radar` *(или репозиторий `officier1973-hub-fishing-radar` в вашем аккаунте GitHub)*
  - Веб-редактор: откройте репозиторий и нажмите `.` на клавиатуре (или замените `github.com` на `github.dev` в адресной строке)
  - Сборки APK (CI/CD): вкладка **Actions** в репозитории (`.github/workflows/android.yml`)
- **Supabase Dashboard (БД, Auth, SQL Editor, Storage):**
  - Панель управления: `https://supabase.com/dashboard`
  - Разделы: **SQL Editor** (применение `supabase/schema.sql`), **Table Editor** (`fishing_spots`, `angler_profiles`, `trusted_friends`, `region_messages`), **Storage** (бакет `spot-photos`), **Authentication → Providers** (Email + Anonymous)
  - Секреты сборки в GitHub (`Settings → Secrets and variables → Actions`): `SUPABASE_URL`, `SUPABASE_KEY`

### 2.2. Внешние картографические и погодные эндпоинты (используются без API-ключей)
- **Базовые тайлы «Карта»:**
  - Основной: `https://tile.openstreetmap.org/{z}/{x}/{y}.png` *(в `OfflineMapService.standardUrlTemplate`)*
  - Резерв: `https://tile.openstreetmap.de/{z}/{x}/{y}.png`
- **Спутник и гибрид (ArcGIS REST):**
  - Спутник: `https://services.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}`
  - Дороги (Гибрид): `https://services.arcgisonline.com/ArcGIS/rest/services/Reference/World_Transportation/MapServer/tile/{z}/{y}/{x}`
  - Подписи (Гибрид): `https://services.arcgisonline.com/ArcGIS/rest/services/Reference/World_Boundaries_and_Places/MapServer/tile/{z}/{y}/{x}`
- **Водные знаки и фарватер:**
  - Тайлы знаков (зум 9–17): `https://tiles.openseamap.org/seamark/{z}/{x}/{y}.png`
  - Шлюзы, плотины, береговые слипы, судовой ход (ручной запрос по кнопке + кеш 7 дней): Overpass API (`https://overpass-api.de/api/interpreter` и зеркала в `WaterwayService`)
- **Погода и давление (без ключа):**
  - Open-Meteo: `https://api.open-meteo.com/v1/forecast`

### 2.3. Проверенные публичные URL для тестирования слоёв (XYZ / TMS)
1. **Рельеф берегов (встроен в каталог слоёв):**  
   `https://{s}.tile.opentopomap.org/{z}/{x}/{y}.png`
2. **Отмывка рельефа (Esri Shaded Relief):**  
   `https://server.arcgisonline.com/ArcGIS/rest/services/World_Shaded_Relief/MapServer/tile/{z}/{y}/{x}`
3. **Морская / водная основа (Esri Ocean Base):**  
   `https://server.arcgisonline.com/ArcGIS/rest/services/World_Ocean_Base/MapServer/tile/{z}/{y}/{x}`
4. **Тёмная контрастная основа (Carto Dark):**  
   `https://{s}.basemaps.cartocdn.com/dark_all/{z}/{x}/{y}.png`

---

## 3. Конвейер сборки (CI/CD) и технические ограничения

- **Workflow:** `.github/workflows/android.yml`
  - Runner: `ubuntu-24.04`, Java: Temurin **21**, Flutter: `stable` (`3.50.x`)
  - На каждом запуске папка `android/` удаляется и пересоздаётся (`flutter create`), поэтому правки внутри `android/` вручную делать бессмысленно.
  - Проверки в пайплайне:
    1. `flutter analyze --no-fatal-infos`
    2. `flutter test`
    3. `flutter build apk --release --dart-define=SUPABASE_URL=... --dart-define=SUPABASE_KEY=...`
- **Известные особенности зависимостей и анализатора:**
  - `file_picker: ^13.4.0`: вызывать только статические методы `FilePicker.pickFile()` (без `FileType.custom` и `allowedExtensions`) и `FilePicker.saveFile(...)` (без кастомного `mimeType`).
  - `OfflineMapService`: карта заголовков `headers` в `TileProvider` должна быть изменяемой (`<String, String>{...}`), а не `const`.
  - `WaterwayService`: явно выставлять `req.contentLength = bodyBytes.length` при POST-запросе в Overpass.
  - `flutter analyze`: на Flutter `3.47+` выдаёт `info`-сообщения `package:flutter/material.dart is deprecated` — это нормально, `--no-fatal-infos` их пропускает.
  - **Транзиентный сбой CDN `sqlite3`:** при сборке `assembleRelease` хук нативных ассетов `sqlite3-3.9.2` (`libsqlite3.arm.android.so`) иногда возвращает `Unexpected response code: 618 jwt:expired`. Ошибка не в коде проекта — решается кнопкой **Re-run failed jobs** в GitHub Actions.

---

## 4. Карта файлов и контракты (чтобы не тратить время на чтение всей базы)

### 4.1. Точка входа и обучение
- `lib/main.dart`:
  - Устанавливает `ErrorWidget.builder` на фоне `#041E2B`.
  - Неблокирующий вызов `unawaited(ApiService.initSupabase())` после `runApp`.
  - `_StartupGate` проверяет `FeatureTourService.shouldShowOnStartup()` и открывает либо `FeaturesTourPage(isStartupFlow: true)`, либо `MapPage()`.
- `lib/pages/features_tour_page.dart`:
  - `FeatureTourService`: `prefsDisabledKey = 'features_tour_disabled_v1'`, методы `isStartupDisabled()`, `setStartupDisabled(bool)`, `shouldShowOnStartup()`.
  - `FeaturesTourPage.slides`: 5 экранов (Карты/офлайн; Точки/инфраструктура/круги доверия; Треки/курс/GPX; Погода/клёв/запреты; Дневник/снасти/чат).
  - На экране есть чекбокс **«Больше не показывать при запуске»**. Повторный просмотр доступен из кнопки `?` в `AppBar` карты и из меню слоёв.

### 4.2. Модели (`lib/models/`)
- `lib/models/fishing_spot.dart`:
  - `enum SpotCategory`: `fishingSpot('spot', 'Клёв', 'Точка клёва')`, `slipway('slipway', 'Слип', 'Слип / спуск лодки')`, `hazard('hazard', 'Мель', 'Опасная мель / топляк')`, `forbidden('forbidden', 'Запрет', 'Запретная зона')`. Свойство `isInfrastructure`.
  - `FishingSpot`: `id`, `category`, `latitude`, `longitude`, `publicLatitude`, `publicLongitude`, `depthMeters`, `bottomType`, `fishSpecies` (для инфраструктуры — название/ориентир), `fishWeightKg`, `comment`, `isPrivateCircle`, `isTrustedFriend`, `photoUrl`, `localPhotoPath`, `userId`, `authorName`, `isSynced`, `createdAt`.
  - `displayPointFor(currentUserId)`: владельцу и доверенному другу даёт точные координаты, чужим (при `isPrivateCircle`) — `publicLatitude`/`publicLongitude`.
- `lib/models/boat_track.dart`: `BoatTrack` (трек GPS, дистанция, длительность, средняя/максимальная скорость, `List<LatLng> points`).
- `lib/models/chat_message.dart`: `ChatMessage` (`id`, `region`, `userId`, `authorName`, `text`, `createdAt`).
- `lib/models/diary_entry.dart`: `DiaryEntry` и `TackleTemplate` (шаблоны снастей).

### 4.3. Страницы (`lib/pages/`) и виджеты (`lib/widgets/`)
- `lib/pages/map_page.dart`:
  - Главная карта (`FlutterMap`): базовые слои, `.mbtiles` подложка/верхний слой, URL-слои с прозрачностью `0.1..1.0`, живая мини-панель прозрачности «Слой XX%».
  - Водные знаки (зум 9–17) + ручная кнопка **«Шлюзы / слипы здесь»** (без автозапросов при каждом сдвиге карты).
  - Маркеры точек: цвет по глубине для клёва; отдельные цветные значки для `Слип`, `Мель`, `Запрет` + красная предупреждающая зона 100 м для запретных зон; оранжевые зоны 250 м для приватных точек клёва.
  - Инструменты на воде: GPS-позиция и компас поворота, запись трека лодки, кнопка возврата «К старту (на берег)», ведение курса с азимутом, линейка расстояний, кольца 25–500 м.
  - Фильтрация: `visibleCategories`, `onlyMySpots`, `DepthFilter` (применяется к точкам клёва), `fishFilter` (применяется к точкам клёва).
  - Долгое нажатие на карту: «Добавить точку клёва здесь», «Отметить слип / мель / запретную зону», «Проложить курс сюда», «Погода, клёв и запреты здесь».
- `lib/pages/report_page.dart`:
  - Форма создания/редактирования отметки. Поддерживает `initialCategory` и переключатель `SpotCategory`.
  - Динамические списки опций для `bottomType` (рельеф дна / покрытие слипа / характер мели / причина запрета), необязательная глубина для инфраструктуры, скрытие веса и снастей для инфраструктуры, фото с камеры/галереи, «Круг доверия».
- `lib/widgets/map_sheets.dart`:
  - `showLayersSheet`: онлайн-подложка, каталог URL-слоёв (`SavedOverlaySource` + «Рельеф берегов»), слайдер прозрачности, переключатели водных знаков и «Только мои точки», фильтр категорий `SpotCategory`, кольца расстояний, `DepthFilter`, фильтр по рыбе, переходы к GPX и `FeaturesTourPage`.
  - `showOfflineCacheSheet`: скачивание видимого участка карты (до `2500` тайлов, выбор слоя и max zoom `Z13–Z16`, прогресс/отмена, список/удаление по слоям), очистка авто-кеша (30 дней), импорт/скачивание `.mbtiles`.
  - `showSavedTracksSheet` и `showGpxExchangeSheet`.
- `lib/widgets/weather_sheet.dart`: почасовой прогноз, индекс клёва 0–100, региональный календарь нерестовых запретов.
- `lib/pages/auth_page.dart`: вход по email/гостю, статус синхронизации, «Круги доверия» (личный код, добавление/удаление друзей).
- `lib/pages/chat_page.dart`: чат по регионам и водоёмам.
- `lib/pages/diary_page.dart`: личный офлайн-дневник и шаблоны снастей.

### 4.4. Сервисы (`lib/services/`)
- `api_service.dart`: Supabase Auth, CRUD + офлайн-очередь точек, локальное хранение офлайн-фото (`offline_spot_photos/`), `importSpotsBatch` (учитывает `category`), чат.
- `offline_map_service.dart`: индекс скачанных участков (`offline_region_tiles/`), `resolveTileUrl` (`{z}`, `{x}`, `{y}`, `{-y}`, `{s}`), `buildTileGrid`, `countTilesInBounds`, `downloadRegionTiles`, `.mbtiles` провайдер, авто-кеш 30 дней.
- `track_service.dart`: сохранение треков, `MapLayerSettings` (`visibleCategories`, `DepthFilter`, `overlayOpacity`, `overlayTileUrl`), `SavedOverlaySource`.
- `gpx_service.dart`: экспорт/импорт GPX 1.1 с расширением `<fishradar:category>`, автоопределением категории из сторонних GPX и сохранением приватности чужих точек.
- `waterway_service.dart`: 7-дневный кеш (`loadCachedForBounds`) + ручная загрузка (`fetchForBounds(..., forceRefresh: true)`).
- `weather_service.dart`, `diary_service.dart`, `location_service.dart`.

---

## 5. База данных (Supabase) и локальное хранилище

### 5.1. Таблицы и функции Supabase (`supabase/schema.sql`)
- `public.fishing_spots`: `id (uuid)`, `category (text not null default 'spot')`, `latitude`, `longitude`, `public_latitude`, `public_longitude`, `depth_meters`, `bottom_type`, `fish_species`, `fish_weight_kg`, `comment`, `is_private_circle`, `photo_url`, `user_id`, `author_name`, `created_at`.
  - RLS: `select` открыт всем; `insert` (`auth.uid() = user_id or user_id is null`); `update`/`delete` только владельцу (`auth.uid() = user_id`).
- `public.angler_profiles`: `user_id`, `display_name`, `trust_code` (уникальный код `FRXXXXXX`).
- `public.trusted_friends`: `id`, `owner_id`, `friend_id`, `friend_name`, `created_at`.
- `public.region_messages`: `id`, `region`, `user_id`, `author_name`, `message_text`, `created_at` (подключена к `supabase_realtime`).
- **RPC-функции:**
  - `get_spots_nearby(user_lat, user_lon, radius_meters default 50000)` — возвращает до 300 точек с `category` и автоматическим смещением координат приватных точек.
  - `get_or_create_my_trust_code(p_display_name)`
  - `add_trusted_friend_by_code(p_code)`
  - `get_my_trust_circle()`
  - `remove_trusted_friend(p_friend_id)`
- **Storage:** публичный бакет `spot-photos` (удаление файлов доступно владельцу папки `auth.uid()`).

### 5.2. Ключи `SharedPreferences` и локальные папки
- `cached_fishing_spots_v2` — локальный кеш и очередь несинхронизированных точек.
- `cached_region_chat_v1_<region>` — офлайн-фолбэк чата.
- `saved_boat_tracks_v1` — сохранённые треки лодки.
- `map_layer_settings_v3` — настройки подложек, фильтров (`visible_categories`, `depth_filter`, `fish_filter`), прозрачности и URL-слоя.
- `custom_overlay_sources_v1` — пользовательский каталог URL-слоёв (XYZ/TMS).
- `features_tour_disabled_v1` — флаг отключения стартовых экранов возможностей.
- Файловые директории в `ApplicationDocumentsDirectory`:
  - `offline_spot_photos/` — фото оффлайн-точек до отправки в Supabase.
  - `offline_region_tiles/<layerId>/<z>/<x>/<y>.png` — предзагруженные офлайн-участки.

---

## 6. Текущий статус, аудит рисков и техдолг

### Что сделано и проверено на телефоне
- Блок 1–5 (карта, точки, фото, Круги доверия, треки, линейка, курс, погода/индекс клёва/нерест, дневник/снасти, чат, `.mbtiles`, GPX 1.1).
- Блок 6 (ползунок прозрачности 10–100%, `DepthFilter`, ручная загрузка шлюзов/слипов + кеш, скачивание видимого участка карты на телефон, каталог URL-слоёв + «Рельеф берегов», юнит-тесты).

### Новое обновление (добавлено в текущем цикле, на проверке CI и телефона)
1. **Категории инфраструктуры (`SpotCategory`):** «Слип / спуск лодки», «Опасная мель / топляк», «Запретная зона» (модель, схема БД, сервис API, GPX, форма отчёта, фильтры, значки на карте и зона запрета 100 м).
2. **Стартовые экраны возможностей (`FeaturesTourPage`):** 5 слайдов перед стартом с отключением автопоказа и повторным открытием через `?` в шапке карты или меню слоёв.
3. **Юнит-тесты:** расширен `test/models_test.dart` (проверяет `SpotCategory`, `visibleCategories`, GPX инфраструктуры и `FeatureTourService`).
4. **Обязательное действие в Supabase:** выполнить патч добавления колонки `category` и обновления `get_spots_nearby` в SQL Editor (если ещё не выполнен).

### Выявленные ограничения / технический долг (для будущих доработок)
- **Лимит выборки точек в `get_spots_nearby` (`limit 300`, 50 км):** при росте базы точек в популярных водоёмах стоит перейти на загрузку по `visibleBounds` + кластеризацию маркеров при отдалении карты.
- **Фиксированный радиус запретной зоны (100 м):** для реальных нерестовых участков и акваторий ГЭС в будущем полезно добавить выбор радиуса или рисование полигона.
- **Нет фонового/облачного бэкапа дневника и треков:** `DiaryService` и `TrackService` пока живут только в локальном хранилище устройства (частично решено экспортом GPX).
- **Нет поиска места/водоёма по названию или координатам:** переход по карте пока только вручную или по GPS.
- **Отсутствие retry в CI на загрузке `sqlite3`:** при редкой ошибке `618 jwt:expired` приходится вручную перезапускать job в GitHub Actions.

---

## 7. Чек-лист проверки на Android-телефоне (для текущей сборки)

1. **GitHub Actions:** зелёный прогон (`flutter analyze --no-fatal-infos`, `flutter test`, `assembleRelease`).
2. **Стартовый обзор возможностей:**
   - При первом запуске перед картой открываются 5 экранов возможностей.
   - При отметке «Больше не показывать при запуске» и перезапуске сразу открывается карта.
   - Кнопка **`?`** в шапке карты и пункт «Возможности приложения» в слоях открывают экраны повторно и позволяют вернуть автопоказ.
3. **Категории инфраструктуры («Слип / Мель / Запретная зона»):**
   - Долгое нажатие на карте → «Отметить слип / мель / запретную зону» открывает форму с выбранной категорией и адаптивными полями (без обязательной рыбы/веса).
   - Создание каждой из 3 категорий сохраняется в Supabase (остаётся после перезапуска и обновления карты) и рисуется своим цветом/иконкой (`Слип`, `Мель`, `Запрет` + красная зона 100 м).
   - В окне «Слои карты и фильтры» чипы категорий корректно скрывают/показывают отметки.
   - Экспорт и импорт GPX сохраняют категорию `<fishradar:category>`.

---

## 8. Дорожная карта (что делать дальше)

1. **Настраиваемый радиус / полигоны запретных зон** и указание сроков действия запрета в карточке.
2. **Кластеризация маркеров** на мелком зуме + загрузка точек по видимому окну карты (`visibleBounds`).
3. **Поиск по названию водоёма / населённого пункта / координатам** на карте.
4. **Подтверждение актуальности инфраструктуры сообществом** (работает ли слип, убран ли топляк).
5. **Облачная синхронизация дневника и треков** (по желанию авторизованного пользователя).

---

## 9. Готовый стартовый промпт для нового чата

Скопируйте текст ниже в первое сообщение нового чата (и приложите файлы только по мере необходимости):

```text
Продолжаем разработку Flutter/Android-приложения FishRadar (репозиторий officier1973-hub-fishing-radar, backend Supabase).

Обязательные условия нашей работы:
1. Я работаю на Mac в браузере через github.dev и проверяю сборку только в GitHub Actions (flutter analyze --no-fatal-infos, flutter test, release APK) + тестирую APK на Android-телефоне. Локального Flutter SDK, терминала и adb у меня нет — локальные команды не предлагай.
2. Выдавай изменения строго по 1–2 полных файла за сообщение (для Cmd+A -> Backspace -> Cmd+V), с точным путём, примерным числом строк и точной последней строкой (т.к. github.dev иногда обрезает длинные вставки).
3. Перед изменением любого файла, полного актуального кода которого нет в контексте чата, сначала запроси его у меня.
4. В текстах интерфейса приложения и README.md запрещено упоминать OSM и OpenSeaMap.
5. При любом изменении или добавлении пользовательского функционала обязательно обновляй слайды в lib/pages/features_tour_page.dart (FeaturesTourPage.slides и дату).
6. При изменении supabase/schema.sql обязательно давай готовый идемпотентный SQL-патч для Supabase SQL Editor.
7. Технические ограничения: file_picker ^13.4.0 (статический FilePicker.pickFile(), без FileType.custom/allowedExtensions и без кастомного mimeType в saveFile), изменяемая map заголовков в OfflineMapService, явный contentLength в WaterwayService, папка android/ перегенерируется в CI.

Техпаспорт и аудит проекта (docs/AUDIT.md):
[ВСТАВИТЬ СЮДА СОДЕРЖИМОЕ docs/AUDIT.md]

Следующая задача: [ОПИСАТЬ ЗАДАЧУ]
```
