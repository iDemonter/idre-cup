# Компоненты: Figma ↔ код

Файл Figma: [Idre Cup](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy). Страницы: «Основа» (токены), «Компоненты», «Экраны — сейчас», «Экраны — предложения», «Архив».

Правила:

- Имя компонента в Figma = имя SwiftUI-вьюхи. Если вьюхи пока нет, а есть функция внутри экрана (`rowCard()`, `tag()`), в столбце «Код» указана функция; при следующей правке этого места её выносят в отдельную вьюху с именем из Figma.
- Цвета, шрифты, отступы и радиусы в коде берутся только из `app/Shared/Design/Tokens.swift` (`Palette`, `Typo`, `Spacing`, `Radius`). Он генерируется из `design/tokens.json`: `node design/generate-tokens.js`.
- Новый компонент сначала рисуется на странице «Компоненты», потом появляется в коде и в этой таблице.
- Code Connect не подключён: на тарифе Figma Pro он недоступен (нужен Organization или Enterprise). Связь держится на этой таблице и на описаниях компонентов в Figma, где указан файл кода.

Статус: **есть** — отдельная вьюха уже есть; **вынести** — сейчас код внутри экрана; **новое** — пока только в Figma (из «Экраны — предложения»); **макет** — только для макетов, в код не идёт.

## Базовые

| Компонент Figma | Варианты | Код | Статус | Узел |
|---|---|---|---|---|
| StatusBar | — | системный | макет | [24:6](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=24-6) |
| HomeIndicator | — | системный | макет | [24:12](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=24-12) |
| AvatarView | Kind: Значок / Фото / Свой / Инициал (строгий стиль) / Картинка / Своя картинка × Size: 24 / 32 / 44 / 72 / Маркер; у трёх последних — ещё размеры из кода 38 / 42 / 46 / 52 / 112 / 120 | `app/IdreCup/RatingScreen.swift` · `AvatarView`; значки и буква — `PersonIcon.swift` | есть (размеры в коде 40–52 → свести к 24/32/44/72) | [24:45](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=24-45) |
| TagView | Стиль: Акцент / Мягкий / Ошибка / Нейтральный | `DuelsScreen.swift` · `tag()` | вынести | [24:55](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=24-55) |
| PisteBadge | Сложность × Размер 26 / 40 × Выбран | `MapScreen.swift` · `PisteBadge` (+ `TerrainView.swift`) | есть | [24:89](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=24-89) |
| LiftBadge | Тип: Гондола / Кресельный / Бугель / Якорный / Лента | `LiftIcon.swift` · `LiftIcon.badge`, `MapScreen.swift` · `LiftBadge` | есть | [24:120](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=24-120) |

## Управление

| Компонент Figma | Варианты | Код | Статус | Узел |
|---|---|---|---|---|
| IdreButton | Стиль: Основная / Вторичная / Удаление × Состояние: Обычная / Нажата / Неактивна × Размер: Большая / Обычная | `ProfileRows.swift` · `IdreButton` (вход, профиль, группа), вид и состояния — `IdreButtonStyle.swift` (им же нарисованы вызов в `DuelsScreen.swift` и `EveningScreen.swift` · `actionButton()`); прежние места — `HomeScreen.swift` · `bigButton()`, `DuelsScreen.swift` · `actionLabel()` | есть; прежние места перевести на `IdreButton` | [25:60](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=25-60) |
| RecordButton | Состояние: Старт / Запись / Пауза / Демо | `HomeScreen.swift` · `bigButton()` («Старт», «Демо»), `IdreButton` (дома и «Продолжить запись»); «Запись» и «Пауза» — `RecordBar.swift` | вынести | [25:84](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=25-84) |
| SegmentedPicker | Выбрано: 1 / 2 / 3 / 4; свойства «Сегмент 3 виден», «Сегмент 4 виден» | системный `Picker(.segmented)` (`RatingScreen.swift` · `Mode`: Сегодня / Неделя / Короны / Сезон, `NewDuelSheet`, `NewGroupScreen`) | есть | [121:710](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=121-710) |
| TabItem | Активна: Да / Нет | `HomeSectionBar.swift` · `tab()` | есть | [25:119](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=25-119) |
| SectionBar | Стиль: Сплошной (сейчас) / Стекло (предложение 1) | заменён на `HomeSectionBar` (раздел 18) | прежний | [25:172](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=25-172) |
| ScreenHeader | Справа: Аватар / Кнопка / Закрыть / Нет; свойство «Выбор» — стрелка у названия (карта: выбор курорта) | `header` в `RatingScreen`, `DuelsScreen`, `MapScreen`, `HomeScreen`, `EveningScreen`, `ProfileScreen` | вынести | [25:197](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=25-197) |
| NoticeBanner | Тип: Подсказка / Предупреждение / Ошибка / Нет связи / Демо | `note()`, `warning()` в `RatingScreen`, `DuelsScreen`; `HomeScreen` · `demoBanner`, `deniedNote`; «Нет связи» — `StateViews.swift` · `NoticeBanner` (в `RootView`); «Предупреждение» в профиле и группе — `ProfileRows.swift` · `WarningBanner`; «Подсказка» в «Моих сезонах» — `SeasonParts.swift` · `HintBanner` | вынести; «Нет связи», `WarningBanner` и `HintBanner` — есть | [25:214](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=25-214) |
| MapChip | Стиль: Обычный / Выбран / Жильё (с 26.12.2026 — домик вместо звезды) | `MapParts.swift` · `MapChip` | есть | [25:225](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=25-225) |
| IconButton | Вид: Закрыть / Ещё / Поделиться | карточки на карте — `MapParts.swift` · `CardCloseButton`; «Закрыть» в листах профиля — `ProfileRows.swift` · `SheetNavBar` | вынести | [25:233](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=25-233) |
| FieldView | Состояние: Пусто / Заполнено / Фокус | `ProfileRows.swift` · `FieldView` (свойство `isHighlighted` — обводка акцентом) | есть | [25:241](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=25-241) |

## Карточки

| Компонент Figma | Варианты | Код | Статус | Узел |
|---|---|---|---|---|
| LeaderboardRow | Вид: Обычная / Своя; свойства «Сноска видна», «Стрелка видна» | `LeaderboardRow.swift` · `LeaderboardRow` (рейтинг дня, недели и сезона, зачёт на экране группы, итог прошедшего кубка) | есть | [121:737](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=121-737) |
| CrownRow | Вид: Обычная / Своя | — (заменён CrownRowView, 22.12.2026) | убран | [28:136](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=28-136) |
| CrownRowView | Вид: Моя / Отобрать / Чужая | `CrownsBoard.swift` · `CrownRowView`; экран целиком — `CrownsBoard` | есть | [254:1023](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=254-1023) |
| CrownMark | — | `CrownsBoard.swift` · `CrownMark` (карта Apple), `TerrainView.swift` · `showFreeCrowns()` (модель) | есть | [254:1026](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=254-1026) |
| FreeCrownsBar | свойство «Название» | `CrownsBoard.swift` · `FreeCrownsBar`; в панели карты — вариант MapBottomPanel «Свободные короны» [254:14933](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=254-14933) | есть | [254:1035](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=254-1035) |
| EventCard | Состояние: Идёт / Итог | `EventsCard.swift` · `running()`, `finished()` | есть (`EventsCard`) | [121:781](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=121-781) |
| EventEntry | Выполнил: Нет / Да | `EventsCard.swift` · строка участника в `running()` | вынести | [121:746](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=121-746) |
| DuelCard | Состояние: Вызов / Идёт / Итог | `DuelsScreen.swift` · `incomingCard()`, `runningCard()`, `pastRow()` | вынести | [123:749](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=123-749) |
| StatTile | Вид: Награда / Показатель | «Показатель» — `SeasonParts.swift` · `StatTile` (история по трассе); прежние места — `EveningScreen.swift` · `tile()`, `HomeScreen.swift` · `volumeItem()` | есть; прежние места перевести на `StatTile` | [28:224](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=28-224) |
| SpeedCard | Данные: Есть / Нет | — (заменён DayHero, 17.11.2026) | убран | [28:240](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=28-240) |
| VolumeCard | — | — (заменён DayHero, 17.11.2026) | убран | [28:242](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=28-242) |
| SegmentRow | Тип: Спуск / Подъём | `SegmentRow.swift` (в `HomeScreen` и `PastDayScreen`) | есть | [106:628](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=106-628); прежний вид — [28:274](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=28-274) |
| SegmentListCard | — | `HomeScreen.swift` · `segmentList` | вынести | [106:629](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=106-629); прежний вид — [37:409](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=37-409) |
| RecordingStatusPill | Состояние: Выключена / Идёт / Пауза | — (заменён RecordBar, 16.12.2026) | убран | [37:460](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=37-460) |
| RecordingCard | — | — (заменён DayFacts, 16.12.2026) | убран | [37:461](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=37-461) |
| PisteCard | Трасса: статус под названием, крестик 44 pt; карточка места — вариант «Место» в прежнем наборе | `MapScreen.swift` · `pisteCard()`, `placeCard()` | вынести | [106:541](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=106-541); прежний набор — [28:295](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=28-295) |
| EmptyState | — | `StateViews.swift` · `EmptyState` (пока в «Дуэлях») | есть | [28:297](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=28-297) |

## Вечер и игры

| Компонент Figma | Варианты | Код | Статус | Узел |
|---|---|---|---|---|
| CeremonyLine | — | `EveningScreen.swift` · `line()` | вынести | [30:88](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=30-88) |
| CeremonySection | — | `EveningScreen.swift` · `section()` | вынести | [30:94](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=30-94) |
| ReplayButton | — | `ReplayButton.swift` (в `EveningScreen` и `PastDayScreen`) | есть | [30:121](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=30-121) |
| GameCard | Состояние: Старт / Итоги | `EveningScreen.swift` · `gameCard`, `results()` | вынести | [30:157](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=30-157) |
| GameRow | — | `PartyParts.swift` · `PartyResultRow` | есть | [125:747](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=125-747) |
| QuizCard | — (до начала; идущая — QuizLive) | `EveningScreen.swift` · `quizCard` | вынести | [125:938](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=125-938) |
| TVLink | — | `EveningScreen.swift` · ссылка «На телевизоре» в `quizCard` | вынести | [125:908](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=125-908) |
| QuizOption | Буква: A–D × Выбран | `EveningScreen.swift` · `quizOption()` | вынести | [30:183](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=30-183) |
| QuizLive | — | `EveningScreen.swift` · `quizLive()` | вынести | [30:184](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=30-184) |
| ReactionView | Состояние: Готов / Жди / Жми / Результат / Фальстарт | `EveningScreen.swift` · `ReactionView` | есть | [30:242](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=30-242) |
| ReplayPanel | — | `ReplayView.swift` · `panel` | вынести | [30:244](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=30-244) |

## Профиль, дуэли, карта

| Компонент Figma | Варианты | Код | Статус | Узел |
|---|---|---|---|---|
| MeCard | — | `ProfileScreen.swift` · `meCard()`; шаг «имя и аватар» — `SignInScreen.swift` · `card` | вынести | [31:120](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=31-120) |
| CupCard | — | `LegacyGroupScreen.swift` · `cupCard()` (сервер без групп); на сервере с группами её заменяет `GroupCard` | вынести | [31:132](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=31-132) |
| PersonRow | Вид: Я / Участник | `GroupScreen.swift` · `peopleCard()`, `LegacyGroupScreen.swift` · `peopleCard` | вынести | [31:161](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=31-161) |
| PeopleCard | — | `GroupScreen.swift` · `peopleCard()`, `LegacyGroupScreen.swift` · `peopleCard` | вынести | [31:162](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=31-162) |
| ToggleRow | Включено: Да / Нет | системный `Toggle` в `adminCard()` | есть | [31:219](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=31-219) |
| AdminCard | — | `LegacyGroupScreen.swift` · `adminCard()` (только сервер без групп) | вынести | [31:220](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=31-220) |
| OpponentCell | Выбран: Нет / Да | `GroupParts.swift` · `OpponentCell` (состав в «Новом кубке»); `DuelsScreen.swift` · `NewDuelSheet.opponentButton()` — ещё своя вёрстка | есть; дуэли перевести на `OpponentCell` | [31:245](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=31-245) |
| PickerRow | — | `DuelsScreen.swift` · `trailPicker` | вынести | [31:246](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=31-246) |
| MapLegend | — | — (заменён MapLegendSheet, 16.12.2026) | убран | [31:250](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=31-250) |
| MapBottomPanel | Вид: Зоны / Карточка трассы / Ставим жильё / Жильё; плавающая стеклянная панель над таб-баром | `MapParts.swift` · `mapPanel()`; содержимое — `MapScreen.swift` · `bottomPanel`, `HomePlacing.swift` · `HomePlacingPanel` | есть | [106:613](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=106-613); прежний вид — [37:408](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=37-408) |
| MapControlButton | Стиль: Сплошной / Стекло × Вид: Где я / Вид | `MapParts.swift` · `MapControlButton`, «Где я» с подсказкой — `MapMeButton` | есть | [31:296](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=31-296) |
| HomeBadge | — | — (звёздочка жилья; с 26.12.2026 жильё — домик, FamilyPlaceBadge) | убран | [31:297](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=31-297) |
| SummitMarker | — | `MapScreen.swift` · `SummitMarker`, `TerrainView.swift` | есть | [31:299](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=31-299) |
| SheetBackground | — | системный `.sheet` | макет | [37:464](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=37-464) |

## Вход, профиль, группа

Шаг 1 предложения 16 (20.12.2026): вход через Apple, профиль отдельно от кубка, работа без группы. Макеты — раздел [«16 · Профиль, группа, кубок»](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=154-6392) страницы «Экраны — предложения», компоненты — на [листе «профиль, группа, кубок»](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=151-977). Поведение — в `docs/spec-additions-profiles-2026-12.md`. Пока «группа» в коде — это кубок.

| Компонент Figma | Варианты | Код | Статус | Узел |
|---|---|---|---|---|
| SignInWithAppleButton | Стиль: Белая / Чёрная | `SignInScreen.swift` · `AppleSignInButton` — системная `ASAuthorizationAppleIDButton`; приложение всегда тёмное, поэтому белая. Подпись ставит система на языке телефона | есть (системная) | [151:985](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=151-985) |
| NavRow | свойства «Символ», «Название», «Подпись», «Значение», «Шеврон» | `ProfileRows.swift` · `NavRow` | есть | [151:986](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=151-986) |
| GroupRow | Выбрана: Да / Нет | `ProfileRows.swift` · `GroupRow` (в `ProfileScreen`: нажатие переключает группу) | есть | [151:1008](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=151-1008) |
| DeviceRow | Вид: Этот / Другой | `ProfileRows.swift` · `DeviceRow` (в `DevicesScreen`) | есть | [151:1025](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=151-1025) |
| JoinGroupCard | — | `JoinGroupCard.swift` (в `RatingScreen`, пока у профиля нет группы) | есть | [151:1083](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=151-1083) |
| StatChartTile | Вид: Столбики А / Столбики Б / Точки / Число | `StatChartTile.swift` · `chart`: `.bars` (перепад и спуски по дням, последний день выделен), `.dots` (дни на склоне), `.note` и `.none` (число с подписью и без) | есть | [143:1013](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=143-1013) |

Экраны шага 1 и их макеты (тёмная тема):

| Экран | Код | Макет |
|---|---|---|
| Вход · первый запуск | `SignInScreen.swift` · `SignInWelcomeStep` | [154:6410](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=154-6410) |
| Имя и аватар | `SignInScreen.swift` · `SignInNameStep` | [154:6449](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=154-6449) |
| Рейтинг · без группы | `RatingScreen.swift` · `soloBoard` | [154:6480](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=154-6480) |
| Профиль | `ProfileScreen.swift` | [146:3661](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=146-3661), см. «Ачивки и профиль» |
| Вход и устройства | `DevicesScreen.swift` | [155:6599](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=155-6599) |
| Удалить профиль | `DeleteProfileScreen.swift` | [155:6660](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=155-6660) |
| Новая группа · вход по коду, имя занято | `NewGroupScreen.swift` | [157:6881](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=157-6881) |
| Группа на сервере без групп (прежние карточки кубка, участников и настроек) | `LegacyGroupScreen.swift` | отдельного макета нет; на сервере с группами — «Группа» из шага 3 ниже |

Шапка листов профиля (`ProfileRows.swift` · `SheetNavBar`: «назад» слева, «закрыть» справа) и заголовок раздела (`SectionTitle`) собраны из готовых стилей и своих компонентов в Figma не имеют.

Отличия от макетов, которые ждут решения или следующих шагов:

- «Мои сезоны» (строка в профиле, ссылка и плитки на вкладке рейтинга, строка в списке удаляемого) сделаны шагом 2: см. раздел «Мои сезоны» ниже.
- Код возврата: в макетах его нет (в заметке к разделу он помечен как нерешённый). В коде — кнопка «Войти по коду» на экране входа (раздел 20, макет 296:11743) и ссылка на получение своего кода в «Входе и устройствах», пока Apple ID не привязан: иначе человек без Apple ID не перейдёт на новый телефон.
- Привязка Apple ID для тех, кто вошёл прежней сборкой: строка «Привязать Apple ID» в профиле и кнопка в «Входе и устройствах» собраны из `NavRow` и `IdreButton`, отдельного макета нет.
- Подписи `GroupRow` и предупреждение «имя занято» на сервере без групп: числа участников в невыбранных группах и названия группы он не отдаёт. На сервере с группами (шаг 3) в строке — число участников и кубок, в предупреждении — название группы.

## Группа и кубок как событие

Шаг 3 предложения 16 (21.12.2026): группа живёт годами, кубок — событие в ней. Макеты — тот же раздел [«16 · Профиль, группа, кубок»](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=154-6392), запросы — `server/API.md`, раздел «Группы и кубки». Модели — `Groups.swift`, запросы — `GroupsSession.swift`; выдуманная группа для снимков и состояний — `GroupsDemo.swift` (`-groupsDemo admin|watching|between|idle|undated|empty|full|offline|loading`). Сервер без групп отвечает на новые запросы 404: тогда приложение работает как раньше (`session.usesGroups == false`, `LegacyGroupScreen`).

| Компонент Figma | Варианты | Код | Статус | Узел |
|---|---|---|---|---|
| GroupCard | Карандаш: да / нет | `GroupParts.swift` · `GroupCard` (название, состав, код приглашения, «Поделиться»; карандаш у админа меняет название) | есть | [151:1095](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=151-1095) |
| CupHistoryRow | Вид: Идёт / Прошёл | `GroupParts.swift` · `CupHistoryRow` (метка «ДЕНЬ 2 ИЗ 7» или «БЕЗ ДАТ», победитель с короной) | есть | [151:1082](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=151-1082) |
| LeaderboardRow | Вид: Обычная / Своя | `LeaderboardRow.swift` · `LeaderboardRow` (тройка зачёта сезона на экране группы, места с 4-го в прошедшем кубке) | есть | [121:737](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=121-737) |
| OpponentCell | Выбран: Нет / Да | `GroupParts.swift` · `OpponentCell` («Кто едет» в `NewCupScreen`) | есть | [31:245](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=31-245) |
| StatTile | Вид: Награда | `GroupParts.swift` · `AwardTile` (майки прошедшего кубка: чей зачёт, кто, результат). Имя в коде другое: `StatTile` уже занят видом «Показатель» с другим набором полей | есть | [28:224](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=28-224) |
| SeasonCrownRow | Своя: Да / Нет | `LeaderboardRow.swift` · `SeasonCrownRow` (короны кубка и сезона) | есть | [50:735](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=50-735) |
| TopThree | — | `Podium.swift` · `TopThree` (итог прошедшего кубка) | есть | [85:544](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=85-544) |
| PeopleCard, PersonRow | Вид: Я / Участник | `GroupScreen.swift` · `peopleCard()` | вынести | [31:162](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=31-162) |
| EmptyState | — | `GroupParts.swift` · `NoCupCard` («Кубка сейчас нет» на вкладках «Рейтинг», «Дуэли», «Вечер»), `GroupScreen.swift` · `GroupFailureView` (группа или кубок не загрузились) | есть | [28:297](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=28-297) |

Экраны шага 3 и их макеты (тёмная тема):

| Экран | Код | Макет |
|---|---|---|
| Новая группа | `NewGroupScreen.swift` · `createForm` | [157:6842](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=157-6842) |
| Вход по коду · имя занято | `NewGroupScreen.swift` · `joinForm` | [157:6881](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=157-6881) |
| Группа | `GroupScreen.swift` | [157:6935](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=157-6935) |
| Новый кубок, правка и просмотр идущего или будущего | `NewCupScreen.swift` | [157:7139](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=157-7139) |
| Прошедший кубок | `PastCupScreen.swift` | [157:7227](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=157-7227) |
| Зачёт сезона группы целиком | `GroupScreen.swift` · `GroupSeasonScreen` (`LeaderboardRow.swift` · `SeasonBoard`) | отдельного макета нет: тот же список, что на вкладке «Сезон» |

Управление кубками и группой (22.12.2026), тот же раздел; правила — `docs/spec-additions-removal-2026-12.md`:

| Экран | Код | Макет (тёмная / светлая) |
|---|---|---|
| Группа, в которой старый кубок без дат | `GroupScreen.swift` | [252:14089](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=252-14089) / [252:14662](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=252-14662) |
| Группа, в которой только вы: внизу одна «Удалить группу» | `GroupScreen.swift` | [252:14484](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=252-14484) / [252:14860](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=252-14860) |
| Кубок без дат: даты «не заданы», состава нет, пока их не выбрали | `NewCupScreen.swift` | [252:14226](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=252-14226) / [252:14696](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=252-14696) |
| Удалить кубок, нужно ввести название | `RemovalScreen.swift` | [252:14284](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=252-14284) / [252:14722](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=252-14722) |
| Удалить группу, нужно ввести название | `RemovalScreen.swift` | [252:14354](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=252-14354) / [252:14769](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=252-14769) |
| Удалить кубок без ввода: будущий или только мой | `RemovalScreen.swift` | [252:14418](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=252-14418) / [252:14816](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=252-14816) |

`RemovalScreen` — лист поверх экрана группы или кубка, собран из `SheetNavBar`, `WarningBanner` (NoticeBanner), `FieldView`, `IdreButton`; строки «что пропадёт» и «что останется» — как в «Удалить профиль». `RemovalLink` — красная текстовая кнопка внизу экрана: «Выйти из группы», «Удалить группу», «Удалить кубок». Для снимков: `-removal cup|group` открывает лист, `-removalName` вписывает название.

Без отдельных макетов, собрано из готовых компонентов — стоит дорисовать в Figma:

- Вкладки «Рейтинг», «Дуэли» и «Вечер», когда кубка нет: `NoCupCard` (EmptyState) и ниже зачёт сезона (`SeasonBoard`). Когда человек в группе, но не в составе идущего кубка: `HintBanner` сверху, кнопки вызова на дуэль нет.
- Состояния экрана группы: заполненная группа — `HintBanner` под карточкой группы; группа без кубков — строка текста вместо списка; «нет связи» и загрузка — `GroupFailureView` и `SkeletonList`.
- Экран кубка для того, кто не админ: та же форма без кнопок, с `HintBanner`. В идущем кубке у админа — `HintBanner` «состав можно только дополнять».
- Прошедший кубок, итог которого ещё не сохранён: `EmptyState`.

Отличия от макетов:

- «Прошедший кубок»: в макете «Приз — ужин за счёт остальных — достался Максу», в коде «Приз: ужин за счёт остальных. Победитель — Макс.» — склонять имена приложение не умеет.
- «Новый кубок»: даты выбираются двумя системными `DatePicker`, которые раскрываются под строкой «Даты»; курорт — меню из `cupResorts` (пока он один, строка без шеврона). В макете раскрытого выбора нет.
- «Группа»: кнопка «Новый кубок» и подпись под ней видны только админу; у остальных её нет. Действия с участником — системное меню на «⋯»: имя в группе, передать админа, убрать из группы; подтверждения — системные диалоги.
- В правке идущего кубка у админа осталась строка «Запустить событие сейчас» (`NavRow` с меню): раньше она жила в настройках кубка, в макетах шага 3 её нет.
- Не перенесено на сервер с группами (в макетах шага 3 этого нет): «пробный кубок» (счёт вне Idre, `geofence`), свои даты сезона, новый код приглашения, код возврата для участника от админа. На сервере без групп всё это по-прежнему в `LegacyGroupScreen`.


## Ачивки и профиль

22.12.2026: предложение 15 в коде. Правила — [docs/spec-additions-achievements-2026-12.md](../docs/spec-additions-achievements-2026-12.md), запрос — `server/API.md`, раздел «Ачивки». Модель и подписи — `Achievements.swift`, выдуманные данные для снимков — `AchievementsDemo.swift` (тот же ключ `-seasonsDemo`, что у архива).

| Компонент Figma | Варианты | Код | Статус | Узел |
|---|---|---|---|---|
| AchievementBadge | Состояние: Получена / Закрыта (вида «Скрытая» в коде нет: скрытых ачивок нет) | `AchievementParts.swift` · `AchievementBadge` | есть | [143:878](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=143-878) |
| AchievementCell | свойства «Название», «Подпись» | `AchievementParts.swift` · `AchievementCell` | есть | [143:879](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=143-879) |
| AchievementRow | Состояние: В процессе / Описание | `AchievementParts.swift` · `AchievementRow` (ближайшие медали в профиле) | есть | [143:968](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=143-968) |
| AchievementShelf | свойство «Счётчик» | `AchievementParts.swift` · `AchievementShelf` | есть | [255:10589](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=255-10589) |
| Achievement/… (рисунки) | 14 ачивок, 24 рисунка | `Assets.xcassets/Medals` · `medal-<id>`, у ачивок с уровнями `medal-<id>-1…3` | есть | [141:1415](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=141-1415) |

| Экран | Код | Макет |
|---|---|---|
| Профиль: медали и цифры | `ProfileScreen.swift`, цифры — `SeasonFigures.swift` | [146:3661](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=146-3661) |
| Профиль: ещё не катался | `ProfileScreen.swift` · `nearest()` | [255:11065](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=255-11065) |
| Ачивки | `AchievementsScreen.swift` | [146:4080](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=146-4080) |
| Лист ачивки: с уровнями | `AchievementsScreen.swift` · `AchievementSheet` | [147:4666](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=147-4666) |
| Лист ачивки: один уровень | `AchievementsScreen.swift` · `AchievementSheet` | [255:11938](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=255-11938) |

Медали — SVG из общего экспорта рисунков (141:1415), разрезанного по одной; маски заменены обрезкой по контуру. Новую или изменённую медаль экспортировать так же и класть с `preserves-vector-representation`.

Отличия от макетов:

- Мягкой тени под медалью нет: фильтры SVG каталог ассетов Xcode не гарантирует.
- Порядок ачивок и цифры приходят с сервера, на снимках с сервера они не такие, как в макете.
- Состояний загрузки и ошибки в макетах нет. Профиль при загрузке показывает `SkeletonList`; чего сервер не отдал (нет связи, прежняя версия), того раздела нет, а вместо цифр остаётся строка «Мои сезоны». Экран «Ачивки» при ошибке показывает `ArchiveFailureView`.
- Если в текущем сезоне дней ещё нет, а раньше были, цифры — за всё время, заголовок «ВСЁ ВРЕМЯ».
- Строка привязки Apple ID (`appleRow`) в макете не нарисована; она стоит первой в «Настройках» и только у тех, кто Apple ID не привязал.
- Нет в коде: слайд «Новая ачивка» в церемонии и «У кого ещё есть». Сначала нужно решить, что из ачивок видит группа.

## Мои сезоны

Шаг 2 предложения 16 (21.12.2026): личная статистика профиля из архива дней на сервере (`server/API.md`, раздел «Мои сезоны»). Группа не нужна. Запросы и модели — `Archive.swift`; выдуманный архив для снимков и состояний — `ArchiveDemo.swift` (`-seasonsDemo full|empty|offline|unreadable|loading`).

| Компонент Figma | Варианты | Код | Статус | Узел |
|---|---|---|---|---|
| StatChartTile | Вид: Столбики А / Столбики Б / Точки / Число | `StatChartTile.swift` (плитки итогов сезона и «Мои цифры» без группы) | есть | [143:1013](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=143-1013) |
| RecordRow | свойства «Символ», «Название», «Значение», «Где», «Когда» | `SeasonParts.swift` · `RecordRow` (нажатие открывает день или историю по трассе) | есть | [151:1026](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=151-1026) |
| SeasonDayRow | — | `SeasonParts.swift` · `SeasonDayRow` (день, трасса, проход) | есть | [50:720](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=50-720) |
| PisteTimeChart | — | `PisteTimeChart.swift` (Swift Charts: линия по проходам, лучший — закрашенная точка) | есть | [151:1034](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=151-1034) |
| StatTile | Вид: Показатель | `SeasonParts.swift` · `StatTile` (проходы, лучшее и среднее время трассы) | есть | [28:224](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=28-224) |
| NoticeBanner | Тип: Подсказка | `SeasonParts.swift` · `HintBanner` («Прошлый день: только просмотр») | есть | [25:214](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=25-214) |
| DayFacts | — | `RideCard.swift` · `DayFacts(stats:lead:name:)` | есть | [97:596](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=97-596) |
| ReplayButton | — | `ReplayButton.swift` | есть | [30:121](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=30-121) |
| SegmentRow | Тип: Спуск / Подъём | `SegmentRow.swift` | есть | [106:628](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=106-628) |
| SegmentedPicker | Выбрано: 1 / 2 / 3 | системный `Picker(.segmented)` в `SeasonsScreen`; больше трёх вариантов — системное меню | есть | [121:710](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=121-710) |

| Экран | Код | Макет |
|---|---|---|
| Мои сезоны | `SeasonsScreen.swift` | [156:6615](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=156-6615) |
| День · только просмотр | `PastDayScreen.swift` | [156:6839](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=156-6839) |
| История по трассе | `TrailHistoryScreen.swift` | [156:6929](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=156-6929) |
| Рейтинг · без группы, «Мои цифры» | `SoloSeasonFigures.swift` (в `RatingScreen` · `soloBoard`) | [154:6480](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=154-6480) |
| Профиль, цифры сезона со ссылкой «Мои сезоны» | `SeasonFigures.swift` | [146:3661](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=146-3661) |
| Удалить профиль, строка «„Мои сезоны“ и ачивки» | `DeleteProfileScreen.swift` | [155:6660](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=155-6660) |
| Повтор прошлого дня | `ReplayView.swift` (с `day` и `model`): свой трек линией на модели курорта | отдельного макета нет |

Собрано из готового, своих компонентов в Figma не имеют: «Показать все N дней» (`SeasonParts.swift` · `ShowAllButton`, текстовая кнопка), состояние «не загрузилось» (`ArchiveFailureView` поверх EmptyState: «Нет связи» — только когда сервер не ответил; «Не удалось прочитать ответ» — ответ пришёл, но не разобран; остальное — «Не удалось загрузить» с текстом сервера), загрузка (SkeletonList), пустой сезон (EmptyState).

Отличия от макетов:

- День: первой строкой DayFacts добавлен «Итог дня» (перепад, спуски, скорость). В макете 156:6839 этих цифр на экране нет.
- «СПУСКИ И ПОДЪЁМЫ · N»: в коде N — число участков, спусков и подъёмов вместе; в макете стоит 14 при 14 спусках и 14 подъёмах.
- Макетов нет у состояний: загрузка, нет связи, ответ сервера не прочитан, пустой сезон, день вне каталога курортов (вместо кнопки повтора — пояснение), повтор прошлого дня.
- Лучшее время в рекордах сервер выбирает по средней скорости прохода, а не по секундам: трассы разной длины по секундам не сравнить.
- История по трассе: значок трассы — ShapedPisteBadge (форма по сложности, как на карте и в «Моём дне»); в макете 156:6929 — квадрат.
- Выбор сезона: до трёх вариантов — сегменты, как в макете; больше — меню (сегменты с четырьмя сезонами не читаются).
- Столбики в плитках «Перепад» и «Спуски» — по одному на день сезона (последние восемь); в макете 156:6615 их восемь при шести днях.
- Часы повтора прошлого дня идут по поясу курорта (`timeZone` дня), а не телефона.

## Условия, сезон, другие курорты

Из main 16.11.2026 (сборка b591991). Экраны: «Рейтинг · Сезон», «Рейтинг · Сегодня · в других местах», «Мой день · условия», «Мой день · подробности условий», «Карта · другие курорты» на странице «Экраны — сейчас»; полоса условий добавлена и в остальные экраны «Мой день».

| Компонент Figma | Варианты | Код | Статус | Узел |
|---|---|---|---|---|
| ConditionsStrip | — | `app/IdreCup/Conditions.swift` · `ConditionsStrip` | есть | [50:501](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=50-501) |
| ConditionsDetails | — (лист `.medium` / `.large`); списки «ЛИФТЫ» и «ТРАССЫ» | `Conditions.swift` · `ConditionsDetails` | есть | [50:643](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=50-643) |
| ConditionLine | — | `Conditions.swift` · `ConditionsDetails.line()` | вынести | [50:623](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=50-623) |
| LiftStatusRow | Статус: Открыт / Закрыт / Нет данных | `Conditions.swift` · список «ЛИФТЫ» в `ConditionsDetails` | вынести | [50:638](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=50-638) |
| HourForecast | — | `Conditions.swift` · ряд прогноза по часам | вынести | [50:639](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=50-639) |
| DayBrief | — | `DayBrief.swift` (в «Моём дне» до записи; во время записи и на паузе вместо неё ConditionsStrip) | есть | [63:530](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=63-530) |
| MapWeatherChip | — | `MapWeatherChip.swift` (под названием курорта в шапке карты; погода и условия открытого курорта) | есть | [82:5174](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=82-5174) |
| LeaderboardRow (в «Сезоне» и «В других местах») | Вид: Обычная / Своя; в «В других местах» — без места и очков | `LeaderboardRow.swift` · `LeaderboardRow` (в `SeasonBoard` и `RatingScreen.swift` · `dayList`) | есть | [121:737](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=121-737) |
| SeasonDayRow | — | `SeasonParts.swift` · `SeasonDayRow` (дни, трассы и проходы в «Моих сезонах»); `LeaderboardRow.swift` · `SeasonBoard`, «МОИ ДНИ» — ещё своя вёрстка | есть; зачёт сезона перевести на `SeasonDayRow` | [50:720](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=50-720) |
| SeasonCrownRow | Своя: Да / Нет | `LeaderboardRow.swift` · `SeasonCrownRow` (короны сезона в `SeasonBoard`, короны прошедшего кубка) | есть | [50:735](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=50-735) |
| OtherResortsChip | Состояние: Обычный / Выбран | `MapScreen.swift` · `otherResortsChip` | вынести | [50:743](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=50-743) |
| OtherResortsMenu | — (системное `Menu`, разделы по регионам) | `MapScreen.swift` · `otherResortsChip`, `OtherResorts.swift` | есть (системное меню) | [50:744](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=50-744) |

Экраны «Мой день · сводка дня» и «Мой день · запись · сводка свёрнута» (светлая и тёмная тема) — в секции «Мой день» страницы «Экраны — сейчас», узлы 63:4841, 63:4945, 63:5049, 63:5163; при запуске приложение открывает «Мой день». Расхождения из этого раздела исправлены 17.11.2026: в сносках «Сезона» и «Мои дни» текст «вместе 3», «корон 1», как в макете; мелкие подписи 10 pt стали `Typo.caption2` (11). В сносках недели и дня эмодзи заменены значками SF Symbols (`CupSymbol` в `app/IdreCup/CupSymbol.swift`: майки, корона, джокер, гонка).

## Вне приложения

| Компонент Figma | Варианты | Код | Статус | Узел |
|---|---|---|---|---|
| RideLockScreenView | Состояние: Запись / Пауза / Нет данных | `app/Shared/RideLiveViews.swift` · `RideLockScreenView` | есть | [33:265](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=33-265) |
| DynamicIsland | Вид: Compact / Minimal / Expanded | `app/IdreCupLive/RideLive.swift` · `dynamicIsland` | есть | [33:279](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=33-279) |
| WatchHome | Состояние: Выключена / Запись / Пауза | `app/IdreCupWatch/WatchHome.swift` · `WatchHome` | есть | [33:324](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=33-324) |
| QuizTV | — (1920×1080) | `server/src/tv.js` | есть (веб-страница) | [33:326](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=33-326) |

## Новые (из «Экраны — предложения»)

| Компонент Figma | Варианты | Предложение | Статус | Узел |
|---|---|---|---|---|
| RankDelta | Изменение: Вверх / Вниз / Без изменений | 4 · `app/IdreCup/Podium.swift` · `RankDelta` («Неделя») | есть | [35:192](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=35-192) |
| PodiumView | — | 4 · `app/IdreCup/Podium.swift` · `PodiumView` («Неделя») | есть | [35:207](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=35-207) |
| TopThree | — | 12 · `app/IdreCup/Podium.swift` · `TopThree` («Неделя» в строгом стиле, вместо `PodiumView`) | есть (не проверено сборкой) | [85:544](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=85-544) |
| SkeletonView | Вид: Строка / Карточка | 7 · загрузка · `StateViews.swift` · `SkeletonRow`, `SkeletonCard`, `SkeletonList` | есть | [35:243](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=35-243) |
| StoryCard | Слайд: Награда / Список; финальный «Победитель» с конфетти — пока в прежнем наборе, узел 35:264 | 6 · церемония · `app/IdreCup/CeremonyStories.swift` · `CeremonyStories`, `ConfettiView` (кнопка «Итоги дня» в `EveningScreen`) | есть | [123:853](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=123-853) |
| StoryRow | свойство «Линия видна» | `app/IdreCup/CeremonyStories.swift` · `rowList()` | вынести | [123:750](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=123-750) |
| MapSheet | Высота: Малая / Средняя / Большая | 2 · карта на весь экран | новое | [35:473](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=35-473) |
| RecordControl | Состояние: Выкл / Запись | 9 · Controls · `app/IdreCupLive/RideWidget.swift` · `RecordControl` | есть | [35:483](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=35-483) |
| RideWidget | Размер: Маленький / Средний / Экран блокировки | 9 · виджет · `app/IdreCupLive/RideWidget.swift` · `RideWidget` | есть | [35:510](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=35-510) |
| AppIcon | Вариант: Светлая / Тёмная / Tinted | 8 · `Assets.xcassets/AppIcon` (светлая и tinted рисует `tools/make_icons.py`, тёмная — прежняя) | есть (PNG; .icon из Icon Composer — после поездки, нужен Mac) | [35:520](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=35-520) |
| DayHero | Состояние: Запись / Пауза | 3 · «Мой день» крупно · `app/IdreCup/DayHero.swift` (третье состояние «Запись выключена» — серая рамка, как Пауза) | есть | [42:451](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=42-451) |
| Note | Тип: Анимация / Хаптика / Доступность | пометки на макетах | макет | [35:531](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=35-531) |
| ResortSwitcher | — | 11 · `ResortPicker.swift` · `ResortSwitcher` (в `MapScreen.header`) | есть | [57:466](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=57-466) |
| PisteBadge (формы) | Сложность: Зелёная / Синяя / Красная / Чёрная / Нет данных × Размер 26 / 40 | 11 · `PisteShape.swift` · `ShapedPisteBadge`, `PisteForm` (карта Apple, 3D-модель, другие курорты) | есть | [57:502](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=57-502) |
| ResortRow | Вид: Курорт / Горка / Здесь | 11 · `ResortPicker.swift` · `ResortRow` (вида «Здесь» пока нет: Idre всегда в «Рядом») | есть | [57:531](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=57-531) |
| ResortPickerSheet | — (лист .large) | 11 · `ResortPicker.swift` · `ResortPickerSheet` (меню `otherResortsChip` убрано) | есть | [107:614](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=107-614); макет предложения — [57:532](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=57-532) |
| HillInfoSheet | — (лист .medium) | 11 · `ResortPicker.swift` · `HillInfoSheet` (встроен в нижнюю панель карты, не отдельный лист) | есть | [57:619](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=57-619) |
| StatChartTile | Вид: Столбики А / Столбики Б / Точки / Число | 15 · плитки с цифрами по дням кубка в профиле (не путать с `StatTile`) | новое | [143:1013](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=143-1013) |
| StoryCard · слайд «Ачивка» | — | 15 · церемония; если примем — станет вариантом StoryCard «Слайд=Ачивка» | новое | [145:954](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=145-954) |
| SignInWithAppleButton | Стиль: Белая / Чёрная | 16 · первый запуск; системная кнопка из AuthenticationServices, цвета задаёт система (белая на тёмной теме, чёрная на светлой) | новое (системная) | [151:985](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=151-985) |
| NavRow | свойства «Символ», «Значок», «Название», «Подпись», «Подпись видна», «Значение», «Значение видно», «Шеврон» | 16 · строка-переход в профиле и формах | новое | [151:986](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=151-986) |
| GroupRow | Выбрана: Да / Нет | 16 · группа в профиле, нажатие переключает группу | новое | [151:1008](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=151-1008) |
| DeviceRow | Вид: Этот / Другой | 16 · телефоны профиля, «Отключить» у чужого | новое | [151:1025](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=151-1025) |
| CupHistoryRow | Состояние: Идёт / Будет / Прошёл | 16 · кубок в списке группы | новое | [151:1082](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=151-1082) |
| JoinGroupCard | — | 16 · вкладка рейтинга, пока у профиля нет группы: «Создать группу», «Войти по коду» | новое | [151:1083](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=151-1083) |
| GroupCard | свойства «Название», «Подробности», «Код» | 16 · карточка группы с кодом приглашения; вид как у CupCard | новое | [151:1095](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=151-1095) |

Предложение 15 (20.12.2026) — раздел [«15 · Ачивки и плитки с цифрами»](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=146-3647), компоненты — на [листе 20.12.2026](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=139-4135). Код и отличия от макетов — раздел «Ачивки и профиль» выше. Золото, серебро и бронза медалей живут внутри рисунков, новых токенов цвета не добавлено. Закрытая медаль в Figma — режим наложения «Яркость» с непрозрачностью 0,55; в коде ему ближе всего `.saturation(0).opacity(0.55)`.

Предложение 16 (20.12.2026) — раздел [«16 · Профиль, группа, кубок»](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=154-6392), компоненты — на [листе «профиль, группа, кубок»](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=151-977). Поведение — в [docs/spec-additions-profiles-2026-12.md](../docs/spec-additions-profiles-2026-12.md); вход в макетах сразу через Apple. 14 экранов в тёмной и светлой теме: первый запуск, профиль, «Мои сезоны», группа, кубок как событие. Код: шаги 1–3 — разделы «Вход, профиль, группа», «Мои сезоны» и «Группа и кубок как событие» выше. Из готового в экранах: MeCard, SegmentedPicker, FieldView, StatChartTile, StatTile, SeasonDayRow, DayFacts, ReplayButton, SegmentRow, LeaderboardRow, TopThree, PeopleCard, OpponentCell, SeasonCrownRow, NoticeBanner.

Предложение 17 (22.12.2026) — раздел [«17 · Короны»](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=254-14594), компоненты — на [листе «короны и главный экран»](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=254-987). Поведение — в [docs/spec-additions-crowns-2026-12.md](../docs/spec-additions-crowns-2026-12.md). Код есть: `CrownsBoard.swift`, режим «Свободные короны» в `MapScreen.swift` и `TerrainView.swift`; выдуманные короны для снимков — `CrownsDemo.swift` (`-crownsDemo full|empty` вместе с `-groupsDemo`).

Раздел 18 (принят 22.12.2026) — [«18 · С чего начинается приложение»](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=255-9547): вкладка «Главная» в одиннадцати состояниях, вне кубка три вкладки вместо пяти. Поведение — в [docs/spec-additions-home-2026-12.md](../docs/spec-additions-home-2026-12.md). Экран — `HomeScreen.swift` (бывший `MyDayScreen`), данные — `HomeFeed.swift`, тексты строк — `HomeFacts.swift`, выдуманные состояния для снимков — `HomeDemo.swift`. Новые компоненты на том же листе:

| Компонент (Figma) | Варианты | Код | Статус | Узел |
|---|---|---|---|---|
| HomeSeasonCard | — | `HomeParts.swift` · `HomeSeasonCard` (без ответа сервера — прочерки) | есть | [255:9161](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=255-9161) |
| GroupNewsRow | — | `HomeParts.swift` · `GroupNewsRow` | есть | [255:9169](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=255-9169) |
| WelcomeCard | — | `HomeParts.swift` · `WelcomeCard` | есть | [255:9180](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=255-9180) |
| HomeSectionBar | Вкладки: Кубок идёт / Кубка нет | `HomeSectionBar.swift` (в `RootView`) | есть | [255:9233](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=255-9233) |

В строке назначенного кубка срок написан меткой «ЧЕРЕЗ 27 ДНЕЙ», как на экране «Группа» (`CupHistoryRow`), а в макете — серым текстом.

## Предложение 19 (23.12.2026): игры на вечер

Раздел Figma: [19 · Игры на вечер: «Блеф» и «Тайные задания»](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=284-9944), компоненты — на [листе «игры на вечер»](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=282-1183). Поведение — [docs/spec-additions-party-2026-12.md](../docs/spec-additions-party-2026-12.md). Обе игры в коде. Экраны «Блефа» — `BluffScreen.swift`, снимки без сервера — `-section evening -groupsDemo admin -bluffDemo truth|lobby|lie|hero|pick|reveal|results`. Экраны «Тайных заданий» — `MissionsScreen.swift`, снимки — `-section evening -groupsDemo admin -missionsDemo lobby|guess|reveal|results`; карточка на «Главной» — `-section day -nearDemo YES -groupsDemo admin -missionDemo sealed|open|done`. Со снимками макеты ещё не сверены. Экраны телевизора в макете уменьшены до 45 %, настоящий размер — 1920×1080. QR-код — пример.

| Компонент Figma | Варианты | Где в коде | Статус | Узел |
|---|---|---|---|---|
| PartyGameCard | —, свойства «Символ», «Название», «Правило», «Подробности», «Кнопка видна» | `PartyParts.swift` · `PartyGameCard` (в `EveningScreen`) | есть | [282:1196](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=282-1196) |
| RoundHeader | — | `PartyParts.swift` · `RoundHeader`; справа меню «…» | есть | [282:1203](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=282-1203) |
| BluffOption | Состояние: Обычный / Выбран / Свой / Правда / Ложь | `PartyParts.swift` · `BluffOption`; в «Тайных заданиях» — выбор человека | есть | [282:1230](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=282-1230) |
| PlayerChip | Состояние: Думает / Готов / В игре | `PartyParts.swift` · `PlayerChip` | есть | [282:1245](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=282-1245) |
| MissionCard | Состояние: Запечатано / Открыто / Выполнено | `MissionCard.swift` · `MissionCard` (в `HomeScreen`, под записью) | есть | [282:1279](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=282-1279) |
| TVPlayer | Состояние: Думает / Готов | `server/src/pages/tv.html` | есть | [282:1294](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=282-1294) |
| TVAnswer | Состояние: Обычный / Ложь / Правда | `server/src/pages/tv.html` | есть | [282:1306](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=282-1306) |

Общие части экранов обеих игр — `PartyParts.swift`: `PartyPage`, `PartyTitle`, `PartyShareRow`, `PartyPeopleGrid`. Строка итогов игры (GameRow) — `PartyResultRow` там же. Добавлены макеты «Тайных заданий»: [сбор](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=300-11602), [раскрытие у ведущего](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=300-11785), [сбор на телевизоре](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=300-11710). Страница гостя в браузере — `server/src/pages/play.html`.

«Реакция» из приложения убрана; на сервере она остаётся для старых сборок. Её кадры на странице «Экраны — сейчас» устарели.

## Предложение 20 (23.12.2026): детский профиль

Раздел Figma: [20 · Детский профиль](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=296-11272), компоненты — на [листе «детский профиль»](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=295-1247). Поведение — [docs/spec-additions-kids-2026-12.md](../docs/spec-additions-kids-2026-12.md). Со снимками макеты ещё не сверены. Снимки без сервера — `-groupsDemo admin -kidsDemo YES`, вход по коду — `-onboarding code`.

| Компонент Figma | Варианты | Код | Статус | Узел |
|---|---|---|---|---|
| KidRow | — | `KidParts.swift` · `KidRow` (в `ProfileScreen`, раздел «Дети») | есть | [295:1249](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=295-1249) |
| ConsentRow | Отмечено: Нет / Да | `KidParts.swift` · `ConsentRow` (в `NewKidScreen`) | есть | [295:1262](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=295-1262) |
| KidCodeCard | — | `KidParts.swift` · `KidCodeCard` | есть | [295:1263](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=295-1263) |
| RideCard · без скорости | — | `RideCard.swift` при `KidMode.hidesSpeed` | есть | [295:1372](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=295-1372) |
| DayHero · без скорости | — | `DayHero.swift` при `KidMode.hidesSpeed` | есть | [295:1385](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=295-1385) |

| Экран | Код | Макет |
|---|---|---|
| Профиль взрослого · «Дети» | `ProfileScreen.swift` · `kidRows` | [296:11274](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=296-11274) |
| Новый профиль | `NewKidScreen.swift` | [296:11516](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=296-11516) |
| Код для ребёнка | `KidParts.swift` · `KidCodeStep` | [296:11582](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=296-11582) |
| Управление профилем | `KidScreen.swift` | [296:11647](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=296-11647) |
| Первый запуск с «Войти по коду» | `SignInScreen.swift` · `SignInWelcomeStep` | [296:11743](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=296-11743) |
| Вход по коду | `CodeSignInScreen.swift` | [296:11780](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=296-11780) |
| Профиль на телефоне ребёнка | `ProfileScreen.swift` · `meCard()` | [296:11842](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=296-11842) |
| Главная ребёнка | `HomeScreen.swift` | [296:12068](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=296-12068) |

Карточка с аватаром и именем ребёнка — тот же MeCard, в коде `KidParts.swift` · `KidCard`.

## Предложение 21 (26.12.2026): сегодня на курорте

Раздел Figma: [21 · Сегодня на курорте](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=332-11638), компоненты — на [листе «день на курорте»](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=324-1197). Поведение — [docs/spec-additions-resort-day-2026-12.md](../docs/spec-additions-resort-day-2026-12.md). Со снимками сверено 26.12.2026. Снимки без сервера — `-resortDemo 09:41` (который час, день всегда вторник 19 января), лист — `-resortSheet program|hours|help`, раскрытое событие — `-resortEvent bob-evening`, карта — `-section map -focusPlace Charlies`.

| Компонент Figma | Варианты | Код | Статус | Узел |
|---|---|---|---|---|
| ProgramRow | Состояние: Будет / Идёт / Прошло | `ResortDayCard.swift` · `ProgramRow` | есть | [324:1230](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=324-1230) |
| ResortDayCard | День: Сегодня / Завтра | `ResortDayCard.swift` · `ResortDayCard` (в `HomeScreen`, на курорте) | есть | [324:1291](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=324-1291) |
| ProgramCard | Раскрыта: Нет / Да | `ResortDayParts.swift` · `ProgramCard` | есть | [325:1278](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=325-1278) |
| DayChip | Выбран: Нет / Да | `ResortDayParts.swift` · `DayChip` | есть | [325:1285](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=325-1285) |
| DayStrip | — | `ResortDayParts.swift` · `DayStrip` | есть | [325:1286](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=325-1286) |
| HoursRow | Состояние: Открыто / Откроется / Закрыто; свойства «Меню» и «Примечание» | `ResortDayParts.swift` · `HoursRow`, значок — `HoursStateIcon` | есть | [325:1335](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=325-1335) |
| HelpRow | Вид: Звонок / Экстренный / Карта; свойство «Кнопка видна» | `ResortDayParts.swift` · `HelpRow` | есть | [325:1363](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=325-1363) |
| PlaceCard | Состояние: Открыто / Откроется / Закрыто / Без часов; свойство «Меню» | `PlaceCard.swift` · `PlaceCard`; «Без часов» — `MapScreen.swift` · `placeCard()`; в панели карты — вариант MapBottomPanel «Карточка места» [330:7128](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=330-7128) | есть | [330:7127](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=330-7127) |
| PlaceBadge | Выбрана: Нет / Да | `TerrainView.swift` · `symbolImage()`, выбор — `select(place:)`; рисуется кодом на 3D-модели | есть | [363:14026](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=363-14026) |

| Экран | Код | Макет |
|---|---|---|
| Главная · утро | `HomeScreen.swift` · `resortDayCard` | [332:11654](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=332-11654) |
| Главная · идёт запись | `HomeScreen.swift` · `soonRow` | [332:11841](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=332-11841) |
| Главная · вечер | `HomeScreen.swift` · `resortDayCard` | [332:11962](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=332-11962) |
| Главная · дома, до поездки | `HomeScreen.swift` · `tripRow` | [332:12090](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=332-12090) |
| Карта · место с часами | `MapScreen.swift` · `placePanel` | [336:18864](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=336-18864) |
| Лист · Программа | `ResortDaySheet.swift` · `program` | [335:12110](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=335-12110) |
| Лист · событие открыто | `ResortDayParts.swift` · `ProgramCard` | [335:12303](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=335-12303) |
| Лист · Часы | `ResortDaySheet.swift` · `hours` | [335:12523](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=335-12523) |
| Лист · Помощь без связи | `ResortDaySheet.swift` · `help` | [335:12722](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=335-12722) |

Меню и страница бронирования открываются в окне Safari внутри приложения — `SafariPage.swift`.

## Токены

| Figma | Код | Где |
|---|---|---|
| Коллекция «Цвета» (Light, Dark), 45 переменных | `Palette.*`, `Palette.person[0…15]` | `design/tokens.json` → `app/Shared/Design/Tokens.swift` |
| Коллекция «Размеры»: Отступы | `Spacing.xs/s/m/l/xl/xxl/screen` = 4/8/12/16/24/32/20 | там же |
| Коллекция «Размеры»: Радиусы | `Radius.badge/control/card/cardLarge/capsule` = 10/14/18/24/999 (игровой), 6/10/14/16/999 (строгий) | там же |
| Текстовые стили «Текст/…», «Цифры/…» | `Typo.*`, `.overlineStyle()` | там же |
| Коллекция «Размеры», режимы «Игровой» / «Строгий»: `Шрифт/семейство`, `Шрифт/вес …` | `DesignStyle.isStrict`, `Typo.design`, `Typo.weightTitle/Number/Strong/Body/Small`, `UIFont.token(size:weight:)` | `design/tokens.json` · `"style"` и `"styles"` |
| Стили эффектов «Стекло/Liquid Glass», «Стекло/iOS 18 · ultraThin» | `.glassBackground(in:)` | там же |

С 17.11.2026 весь код (приложение, Live Activity, часы) берёт цвета, шрифты и радиусы только из `Tokens.swift`; `Theme.swift` удалён. Тема пока принудительно тёмная (`.preferredColorScheme(.dark)`), поэтому на экране ничего не поменялось: значения Dark совпадают со старыми. Светлая тема включится, когда уберём это ограничение. Шрифты теперь по стилям Dynamic Type и растут с настройкой размера текста. Исключения: размеры значков SF Symbols внутри кружков и крупные цифры `DayHero` (96) и историй (54) — задаются по месту.

## Предложение 5 (17.11.2026): анимации и вибрация

| Где | Что | Код |
|---|---|---|
| CrownRowView | корона `.bounce` при смене короля | `CrownsBoard.swift` · `CrownRowView` |
| SectionBar | флажки «Дуэли» `.wiggle`, пока ждёт вызов; красная точка `.pulse` | `HomeSectionBar.swift` |
| «Сегодня» | `.impact(weight: .heavy)`, когда моё место за день улучшилось | `RatingScreen.swift` · `myDayPlace` |
| «Дуэли» | `.success`, когда мой вызов приняли или дуэль выиграна | `DuelsScreen.swift` · `goodNews` |

Майка лидера из макета пока без анимации: в «Неделе» она текстом в сноске.

## Предложение 12 (04.12.2026): строгий стиль

Раздел Figma: [12 · Строгий стиль](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=86-2294). Стиль — режим коллекции «Размеры»: «Игровой» (SF Pro Rounded, Heavy, радиусы 10/14/18/24, значки-звери, подиум) или «Строгий» (SF Pro, Bold/Semibold, радиусы 6/10/14/16, инициалы, тройка лидеров колонками). Цвета общие.

| Что | Игровой | Строгий | Код |
|---|---|---|---|
| Шрифт | `.rounded`, заголовки Heavy | `.default`, заголовки Bold, подписи Medium | `Typo.*` из `Tokens.swift` |
| Радиусы | 10 / 14 / 18 / 24 | 6 / 10 / 14 / 16 | `Radius.*` |
| Аватар без фото | символ на цвете участника | буква на `raised`, кольцо цвета участника | `AvatarView`, `PersonIcon.image(side:)` (маркер на карте — буква на цвете участника) |
| Топ-3 «Недели» | `PodiumView` | `TopThree` | `RatingScreen.swift` · `weekList` |

Переключение: `"style": "strict"` или `"playful"` в `design/tokens.json`, затем `node design/generate-tokens.js`. Сейчас выбран строгий.

## Экраны — сейчас (17.12.2026)

Страница «Экраны — сейчас» показывает приложение в main (сборка 2262cb1), в строгом стиле. «Карта», «Мой день» и «Курорты и горки» обновлены 16.12.2026, остальные разделы — 17.12.2026, «Сегодня на курорте», «Жильё на карте» и карта в «Семье» — 26.12.2026, кадр «весь посёлок» — 27.12.2026. Нижняя панель разделов заменена на `HomeSectionBar` везде, кроме «Входа» и «Моего дня». «Мой день» устарел: с 22.12.2026 на его месте «Главная», её кадры — в [разделе 18](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=255-9547) и в «Сегодня на курорте». Надписи переведены на «вы» 25.12.2026; «ты» осталось только в устаревших кадрах «Реакции» и в набросках на странице «Экраны — предложения» (с их компонентами «до 17.12.2026»). Фон карты и «Повтора дня» — снимок приложения, интерфейс поверх собран из компонентов.

| Раздел Figma | Экраны | Темы |
|---|---|---|
| [Вход и создание кубка](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=36-2) | вход по коду; создание кубка | тёмная и светлая |
| [Рейтинг](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=36-156) | «Сегодня»; «Неделя»; «Короны»; «Сезон»; «Сегодня» с блоком «В других местах»; нет связи | тёмная и светлая |
| [Дуэли](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=38-906) | вызов и идущая дуэль; лист «Новая дуэль»; ставки зрителей | тёмная и светлая |
| [Карта](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=38-1103) | обзор без данных о трассах; закрытые трассы и друзья; карточка трассы; запись и «где я»; спутник; «Что на карте»; выбор курорта | тёмная |
| [Мой день](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=39-2065) | до записи; запись; пауза; итог дня; список спусков; подробности условий; демо-день | тёмная и светлая |
| [Профиль и админ](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=39-2532) | профиль; настройки кубка у админа | тёмная и светлая |
| [Вечер](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=41-3037) | «Вечер»; «Реакция»: жди, жми, результат; повтор дня; викторина на телефоне; итоги историями: награда, паровозы, антипризы | тёмная и светлая |
| [Курорты и горки](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=107-3094) | Idre Himmelfjäll, Åre, Vemdalsskalet, Björnrike, Klövsjö / Storhogna, Duved · Tegefjäll, Edsåsdalen, Hammarbybacken, Flottsbro, Väsjöbacken, Ekebyhovsbacken | тёмная |
| [Сегодня на курорте](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=366-13529) | «Главная»: утро, запись, вечер, дома до поездки; карточка места с часами на карте; «День на курорте»: программа, открытое событие, часы, помощь | тёмная; утро, программа, часы и помощь — ещё и светлая |
| [Жильё на карте](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=381-21786) | «Где вы живёте?»: весь посёлок, метка над домом; своё жильё; жильё группы | тёмная |

Тёмные кадры сверены со снимками из ветки `screenshots`. Кадр «весь посёлок» пока не сверен: названия районов в нём стоят по новой расстановке, фон временный, до следующих снимков. Только по коду, снимка нет: создание кубка, «В других местах», настройки админа, «Реакция». Приложение всегда тёмное, поэтому светлые кадры сравнить не с чем.

Известные расхождения макета и приложения:

- Код кубка в макете набран JetBrains Mono: системного моноширинного шрифта SF Mono в Figma нет.
- Таб-бар в макете чуть выше (66 pt против ~57), часы — всегда 9:41.

Прежние разделы — на странице «Архив», отвязаны от компонентов: [Вход](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=116-5747), [Рейтинг](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=116-5794), [Дуэли](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=116-5927), [Профиль и админ](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=116-5994), [Вечер](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=116-6037) (до 17.12.2026), [Карта](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=104-8847), [Мой день](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=104-8848) (до 16.12.2026).

Прежние наборы SegmentedPicker, LeaderboardRow, EventCard, DuelCard и StoryCard остались на странице «Компоненты» с пометкой «(до 17.12.2026)»: на них держится страница «Экраны — предложения». В новых макетах — только наборы из таблиц выше ([лист 17.12.2026](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=120-715)).

## Кататься вместе (декабрь 2026): паровоз, ставки, антипризы

Раздел Figma: [13 · Кататься вместе](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=92-3230). Правила — `server/config/rules.json` (`train`, `duel.bet`, `evening.antiprizes`), подсчёт — `server/src/social.js`, текст для спецификации — `docs/spec-additions-2026-12.md`.

| Компонент Figma | Варианты | Код | Статус | Узел |
|---|---|---|---|---|
| DuelBets | Состояние: Открыто / Поставил / Закрыто / Итог | `app/IdreCup/DuelsScreen.swift` · `DuelBets` (внизу карточки идущей дуэли и строк «Ждут ответа» и «История») | есть | [91:571](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=91-571) |
| DuelCard, свойство «Ставки» | включает вложенный DuelBets | `DuelsScreen.swift` · `betsBlock()` | есть | [123:749](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=123-749) |
| StoryCard, слайд «Список» | строки включаются свойствами | `app/IdreCup/CeremonyStories.swift` · `rowList()`, слайды «Паровозы дня» и «Антипризы» | есть | [123:853](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=123-853) |
| LeaderboardRow, сноска | «паровоз +1», «ставки +1» | `app/IdreCup/RatingScreen.swift` · `dayFootnote()` | есть | [121:737](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=121-737) |

Значки антипризов (SF Symbols): `sunrise.fill` — Жаворонок, `moon.stars.fill` — Последний герой, `cup.and.saucer.fill` — Турист, `binoculars.fill` — Потеряшка, `square.grid.2x2.fill` — Коллекционер, `tortoise.fill` — Тихоход; паровоз — `tram.fill`.

## На склоне (16.12.2026)

Раздел Figma: [14 · На склоне](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=98-3629): «Мой день» во время записи, итог дня, карта с карточкой трассы. Поведение — `docs/spec-additions-slope-2026-12.md`. `textSecondary` в тёмной теме стал светлее: `#C6CEEF` вместо `#A9B4E0`.

| Компонент Figma | Варианты | Код | Статус | Узел |
|---|---|---|---|---|
| RecordBar | Состояние: Идёт / Дремлет / Пауза / Неточное место (в коде ещё «Нет сигнала GPS») | `app/IdreCup/RecordBar.swift` | есть | [97:568](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=97-568) |
| RideCard | Сейчас: Подъём / Спуск | `app/IdreCup/RideCard.swift` | есть | [97:595](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=97-595) |
| DayFacts | — | `app/IdreCup/RideCard.swift` · `DayFacts` (вместо RecordingCard); в `HomeScreen` по треку телефона, в `PastDayScreen` по записи дня с сервера | есть | [97:596](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=97-596) |
| PisteStatus | Статус: Открыта / Закрыта / Нет данных | `app/IdreCup/SlopeStatus.swift` · `OpenStatusLabel` | есть | [97:618](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=97-618) |
| MapLegendSheet | — | `app/IdreCup/MapLegendSheet.swift`; перечёркнутый лифт — `ClosedMark` (вместо MapLegend внизу карты) | есть | [97:619](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=97-619) |
| MapControlButton | «Где я» 56 pt, «Вид» 48 pt, стекло | `MapParts.swift` · `MapMeButton`, `MapControlButton` | есть | [31:296](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=31-296) |
| PisteBadge (закрыта) | Сложность: Зелёная / Синяя / Красная / Чёрная | `app/IdreCup/PisteShape.swift` · `ShapedPisteBadge(isClosed:)`; на 3D-модели — `TerrainView.swift` · `badgeImage` | есть | [101:553](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=101-553) |
| DayHero, «Запись» | одна строка: максимум, перепад, спуски, километры | `app/IdreCup/DayHero.swift` · `compact` | есть | [42:415](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=42-415) |
| NoStatusNote | — | `app/IdreCup/MapScreen.swift` · `noStatusNote` | вынести | [106:556](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=106-556) |
| DemoButton | — | `app/IdreCup/HomeScreen.swift` · `demoButton` | вынести | [106:668](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=106-668) |

## Семья: домик и лыжная школа (20.12.2026)

Раздел Figma: [Компоненты · семья](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=135-770), макеты — «Экраны — сейчас», [Семья: домик и лыжная школа](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=135-6443). Поведение — `docs/spec-additions-family-2026-12.md`. Школу видит только участник с личным планом на сервере; домик с 26.12.2026 — значок любого жилья (следующий раздел).

| Компонент Figma | Варианты | Код | Статус | Узел |
|---|---|---|---|---|
| FamilyPlaceBadge | Вид: Домик / Сбор школы | `app/IdreCup/Family.swift` · `FamilyPlaceBadge`; на 3D-модели — `TerrainView.swift` · `symbolImage` с `accent` | есть | [135:776](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=135-776) |
| SkiSchoolCard | Состояние: Идёт / До начала / Закончилась | `app/IdreCup/Family.swift` · `SkiSchoolCard` | есть | [135:849](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=135-849) |
| SkiSchoolRow | — | `app/IdreCup/Family.swift` · `SkiSchoolCard.row` | вынести | [135:777](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=135-777) |

## Жильё на карте: как его поставить (26.12.2026)

Раздел Figma: [22 · Жильё на карте](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=337-14199), компоненты — [Компоненты · жильё на карте](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=337-13693). Поведение — `docs/spec-additions-stay-2026-12.md`. Режим «Где вы живёте?» — отдельный экран `HomePlacingScreen` поверх `MapScreen`; общие части обеих карт — `MapParts.swift`. Экраны из приложения — на странице «Экраны — сейчас»: [Жильё на карте](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=381-21786), в «Семье» — [наш домик](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=135-6454) и [сбор школы](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=381-21787). Кадры со звёздочкой — на странице «Архив».

| Компонент Figma | Варианты | Код | Статус | Узел |
|---|---|---|---|---|
| HomePin | — | `app/IdreCup/HomePin.swift` · `HomePin` | есть | [337:13695](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=337-13695) |
| AreaLabel | — | `app/IdreCup/HomePlacing.swift` · `AreaLabel`; места подписей — `MapLabels.swift` · `MapLabelLayout` | есть | [339:13968](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=339-13968) |
| HomePlacingPanel | — | `app/IdreCup/HomePlacing.swift` · `HomePlacingPanel` | есть | [337:13700](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=337-13700) |
| HomeCard | Чьё: Моё / Моё вместо плана / Из плана / Группы | `app/IdreCup/HomePlacing.swift` · `HomeCard` | есть | [337:13788](https://www.figma.com/design/acerhjwP1YhbPlMWSAF0qy/Idre-Cup?node-id=337-13788) |
