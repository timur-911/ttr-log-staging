# TTR Log — ретроспектива развития, оптимизации и внедрения RC12

**Отчётный период:** 14–18 декабря 2026 года (Asia/Almaty, UTC+5).  
**Статус:** завершённый цикл разработки и эксплуатации, RC12 — утверждённый Production Release.  
**Назначение:** техническая история решений, результатов и уроков для дальнейшей разработки TTR Log. Документ не заменяет инструкции по миграции, резервированию или восстановлению.

## 1. Резюме

Исходная версия TTR Log представляла собой единую HTML-страницу, содержащую форму регистрации TTR, журнал, аналитику и вспомогательные рабочие разделы. После её разделения на самостоятельные страницы возникла новая задача: сохранить корректную авторизацию и данные между переходами, устранить повторные запросы и загрузку ненужного JavaScript, уменьшить время готовности интерфейса, не нарушив предметную логику TTR.

Работы прошли три взаимосвязанных цикла:
1. **Архитектура и производительность:** переход от v0.7.38 к многостраничной v0.8.0, hotfix v0.8.1 и десять последовательных кандидатов оптимизации v0.9.0 RC1–RC10.
2. **Ролевая модель и интеграционная валидация:** RC11, RBAC, изолированная БД, mock API, реальные Auth/PostgREST/Realtime и браузерные испытания.
3. **RC12 и Production:** фиксация версий зависимостей, финальная регрессия, проверенное восстановление базы, миграция ролей, публикация выбранных файлов, открытие сайта и приёмка владельцем.

Итогом стал работающий сайт https://timur-911.github.io/ttr-log/. На 18 декабря 2026 года RBAC-11G закрыт, Production Smoke Test принят 10/10, отдельный финальный отчёт и регламент сохранены в Staging. Production deployment — [47b3c8b](https://github.com/timur-911/ttr-log/commit/47b3c8b6db2c4c1e671ef667ad1706b71c835387).

## 2. Исходное состояние и переход на отдельные страницы — 14 декабря

### 2.1. Причина изменения архитектуры

К v0.7.38 аналитическая часть уже включала тематические таблицы Dashboard, статистику, геометрический анализ Service Toss Angle, DEI, импорт расписаний и экспорт. Единая страница требовала общей инициализации большого числа UI-компонентов, даже когда пользователь открывал один рабочий раздел. Разделение интерфейса позволило выделить самостоятельные URL и подготовило основу для избирательной загрузки кода и данных.

### 2.2. Выполненные изменения

| Дата (местная) | Коммит Production | Результат |
|---|---|---|
| 14.12 | [bb3ffec](https://github.com/timur-911/ttr-log/commit/bb3ffec253c1f5e91138523b218d8a4cb4967bd6) | v0.7.38 — последняя зафиксированная исходная версия перед рефакторингом |
| 14.12 | [9e83552](https://github.com/timur-911/ttr-log/commit/9e835521328bbf90f00d23e1462127b66588bc35) | Самостоятельные страницы, общая навигация и Auth |
| 14.12 | [3d47fa4](https://github.com/timur-911/ttr-log/commit/3d47fa4981ab98b5001d0d968423d1c37bb07af9) | Восстановление сессии, состояние редактирования, защита несохранённой формы и данные по назначению страницы |
| 14.12 | [437fd67](https://github.com/timur-911/ttr-log/commit/437fd67821e4c2ec6ad2aa7fcd70d0f59e4a1e7d) | v0.8.0 принята после предрелизного аудита, hardening и Staging acceptance; backup/pre-v0.8.0 |
| 14.12 | [1c236e8](https://github.com/timur-911/ttr-log/commit/1c236e8e6e04da3d9605e20a0fb8a618a35b662e) | v0.8.1: плавная авторизация и межстраничная навигация без вспышки формы входа |

Шесть маршрутов: `index.html` (New TTR / расписание), `journal.html`, `dashboard.html`, `statistics.html`, `export.html`, `login-log.html`. Общие компоненты сохранились в app.js и styles.css. Навигация стала реальным переходом по страницам; редактирование из Journal передаёт идентификатор записи на страницу ввода. В Staging создан изолированный preview с синтетическими данными, без запросов к Production или внешнему Report.

### 2.3. Новый класс проблем

При реальном переходе по HTML-документам браузер повторно инициализирует приложение. Поэтому вместо простого переключения вкладок требовалось управлять повторным получением профиля, сессией, запросами к БД, парсингом библиотек, инициализацией модулей и отображением готового рабочего пространства. Оптимизация не должна была позволять видеть данные прежнего пользователя или обходить права доступа.

## 3. Последовательная программа ускорения — RC1–RC10

Все перечисленные кандидаты оптимизации были последовательно зафиксированы в Staging 14 декабря. Это промежуточные этапы, а не десять отдельных выпусков в Production.

| RC / коммит Staging | Изменение | Зачем сделано |
|---|---|---|
| [RC1 / 368c0bd](https://github.com/timur-911/ttr-log-staging/commit/368c0bd7e7968b162c72ce091f649fe420038a8b) | Общий кэш данных; сначала синтетические fixtures | Сократить повторные обращения к API при переходах |
| [RC2 / cc6312c](https://github.com/timur-911/ttr-log-staging/commit/cc6312c7c9b8cfcbcf07301d6da38798101da4ae) | Progressive authenticated shell | Показывать подтверждённый интерфейс раньше тяжёлых данных и графиков |
| [RC3 / 82ff69c](https://github.com/timur-911/ttr-log-staging/commit/82ff69c4902efd8c15f1942c53319192484d2947) | Неблокирующий аудит входа и проверки доступа | Отделить второстепенные операции от критического пути загрузки, сохраняя обязательную авторизацию |
| [RC4 / 25d2ecd](https://github.com/timur-911/ttr-log-staging/commit/25d2ecd15a5bedf4686c5dc5133936acc9bfb6ac) | Параллельное получение справочников и наблюдений | Уменьшить последовательные сетевые ожидания |
| [RC5 / 3693452](https://github.com/timur-911/ttr-log-staging/commit/36934524ceb7aab2c5cd13fe515366aa090effa8) | Ограниченный stale-while-revalidate, индикатор свежести | Быстро показать допустимые данные для чтения, затем обновить; не считать старый кэш бессрочным |
| [RC6 / 0bf7a90](https://github.com/timur-911/ttr-log-staging/commit/0bf7a903a46dbd8c546b7ff37f840c22701c5e56) | Prefetch навигации и lazy loading библиотек | Подготовить предполагаемый переход, не загружать PDF/XLSX без необходимости |
| [RC7 / 83da47d](https://github.com/timur-911/ttr-log-staging/commit/83da47d50f39947457fab88c2006969236ba1280) | Индексированная проекция Journal и сводки | Снизить повторные вычисления при фильтрации и отображении записей |
| [RC8 / 0c584e8](https://github.com/timur-911/ttr-log-staging/commit/0c584e83864b1d49a1a83e89c6321c3a5ec6ce9b) | Локальная диагностика производительности | Измерять этапы, а не субъективное ощущение быстродействия |
| [RC9 / d004ffc](https://github.com/timur-911/ttr-log-staging/commit/d004ffc78fb71464a1a5f7e5cae8d9c09324c2b2) | Отложенный bootstrap и Resource Timing | Выделить стоимость начала приложения, ресурсов и инициализации |
| [RC10 / c0f54cb](https://github.com/timur-911/ttr-log-staging/commit/c0f54cb9c5ceded5cf605056da0c99937e002403) | Page-specific bundles, восстановление при сбоях загрузки зависимостей | Загружать только модули нужной страницы и корректно сообщать о сетевых/инициализационных ошибках |

### 3.1. Итоговая архитектура ускорения

По состоянию на точный Production SHA RC12:

- `data-cache.js` — кэш разрешённого набора справочников, расписания, reviews и аналитических views. Обязательная область: environment + competition + user ID + role. Повторные одинаковые запросы объединяются; проверяются поколения и сигналы инвалидации, устаревший результат не перезаписывает новый.
- TTL / предельный общий возраст для чтения: команды, игроки, судьи — 1 ч / 24 ч; типы челленджей и решения — 24 ч / 7 суток; competition entries — 30 мин / 6 ч; матчи — 5 мин / 30 мин; TTR и аналитические observations — 1 мин / 5 мин. Это пределы кэша, а не обещание свежести при недоступной сети. Stale admission разрешается явно для соответствующих read-only путей. Смена пользователя или роли, выход и инвалидация не должны оставлять доступным прежний защищённый контекст.
- `resource-loader.js` — разрешённый перечень страниц и библиотек, разделённая загрузка модулей. Prefetch только same-origin страниц по намерению перехода (120 мс), с учётом saveData/медленного соединения, без произвольных внешних URL. Контроль ожидаемого API модуля, обработка network/initialization/timeout (20 с). Lazy PDF и XLSX.
- `dashboard-bundle.js` и `statistics-bundle.js` — изолированные аналитические bundles с сохранённым порядком зависимых компонентов. Entry использует schedule-import.js; Journal, Export и Login Log не требуют этих аналитических bundles для начального отображения.
- `performance.js` — события session/profile/audit, navigation.ready, workspace.ready, workspace.paint (приближение через два animation frames), fetch/render, cache/network/stale, загрузка библиотек и Realtime. Ограниченный журнал (500 событий, 40 снимков), локальная история и экспорт JSON. Allowlist не сохраняет произвольные API URL, query strings или расширения браузера.
- `app.js` — связывает проверенную сессию, доступную навигацию, данные нужной страницы, обновление и Realtime. UI state отделён от данных, которыми управляет сервер. Оптимизация не отменяет авторизацию.

### 3.2. Что показали замеры ускорения

Из восстановленных ранних диагностических JSON `ttr-performance (1).json` (RC9) и `ttr-performance (1)(1).json` (RC10) известны отдельные значения:

| Метрика, мс | RC9 | RC10 | Изменение |
|---|---:|---:|---:|
| workspace.ready | 1227,2 | 292,0 | −76,2% |
| workspace.paint | 1448,4 | 398,8 | −72,5% |
| Navigation loadEnd | 1807,7 | 396,3 | −78,1% |

Это **отдельные диагностические наблюдения**, а не статистическая оценка ускорения всех страниц: точная сопоставимость маршрута, условий, сети и выборки не установлена. Они иллюстрируют возможный выигрыш от уменьшения критического пути. Воспроизводимый контролируемый A/B для RC10/RC11 приведён ниже. Сопоставимой полной численной серии для исходной single-page версии не найдено; нельзя утверждать точный процент ускорения RC12 относительно v0.7.38.

## 4. Ролевая модель и RC11

Параллельно оптимизации стало важно формально определить права доступа. Ранние требования RBAC-01 (38 критериев T01–T38) прослеживаются в [матрице RBAC-08](https://github.com/timur-911/ttr-log-staging/blob/91b403c985e6e824dbf56f13d04a501cbdae64d3/tests/RBAC-08-coverage.md). Отдельные исходные документы RBAC-02/03/05 в доступных материалах не восстановлены; их названия и даты не реконструируются по догадке. RBAC-04 подтверждён исходным комментарием permissions.js. Здесь зафиксированы подтверждённые решения этих ранних работ, а не искусственная хронология.

### 4.1. Канонические роли и независимое право владельца

| Операция | Admin | Match Official | Observer |
|---|---|---|---|
| Чтение Journal, расписания, справочников, аналитики; экспорт | Да | Да | Да |
| Создание TTR | Да | Да | Нет |
| Изменение собственных TTR | Да | Да | Нет |
| Изменение чужих TTR | Да | Нет | Нет |
| Удаление TTR | Да | Нет | Нет |
| Изменение/импорт расписания, управление справочниками | Да | Нет | Нет |
| Login Log | Только подтверждённое отдельное право audit.read | То же правило | То же правило |

Login Log не является автоматическим правом любого Admin: MIG-ADR-10 (15 декабря) сохранил существующую проверку владельца на сервере и добавил обязательную действительную membership. Владелец без профиля не получает доступ; право независимо от основной роли. В реальном Production на момент релиза один Admin и три Match Official; Observer остаётся поддерживаемой ролью только чтения, пока ни одного такого профиля нет.

`permissions.js` (RBAC-04) — неизменяемая матрица разрешений и проверка контекста, владения записью и маршрута. `role-ui.js` — отображение названия роли, действий, навигации; не самостоятельный источник полномочий. Невалидные роли/контексты и отсутствующие профили отклоняются. PostgreSQL RLS — авторитетная граница доступа: скрытые кнопки, локальный кэш или JS не заменяют серверную авторизацию.

### 4.2. RBAC-06 — серверная миграция и защита

Пакет SQL, сохранённый в [db/rbac-06](https://github.com/timur-911/ttr-log-staging/tree/91b403c985e6e824dbf56f13d04a501cbdae64d3/db/rbac-06), подготовил:
- изменение ограничения роли profiles и перевод трёх существовавших пользователей с legacy observer на match_official;
- политики review INSERT/UPDATE (match official — собственные записи, admin — все), действующие правила чтения/удаления и отдельный helper ttr_can_write_reviews;
- отдельный guard неизменяемости id, created_by, created_at при UPDATE, прежний ttr_validate сохранён; UUID при INSERT остаётся пригодным для защиты от повторного сохранения;
- проверку membership для существующего owner RPC (MIG-ADR-10), без переписывания исторического Login Log;
- транзакционные preflight/forward/validate/rollback с обязательными контрольными отпечатками профилей, схемы, данных; fail-closed при расхождении схемы/ACL, без автоматического применения к Production.

Сценарии PostgreSQL 17.12: начальный [run #1](https://github.com/timur-911/ttr-log/actions/runs/49617309310) — 45/45; расширенный — 65/65. Проверялись права разных ролей, anonymous, профиль, владение, изменения полей, rollback и равенство исходных отпечатков. Первичная синтетическая PostgreSQL репетиция не означала верификацию настоящего Supabase Auth/REST. Для окончательного внедрения применялся reviewed пакет db/rbac-11, не ранняя копия db/rbac-06.

### 4.3. RBAC-07 — Staging RC11

[6a7a92f](https://github.com/timur-911/ttr-log-staging/commit/6a7a92f9776d3e3a589abfab2efc5adb7948b139), 15 декабря: независимый mock API с пятью тестовыми аккаунтами (два Admin, два Match Official, один Observer), 32 reviews, отдельным namespace локального хранения. Mock самостоятельно отклоняет операции, а не просто повторяет UI Permission Engine. Проверки role transition, profile removal, account switch и очистки кэша. Mock не является границей безопасности — browser localStorage доступен тестировщику.

## 5. Автоматизированная проверка и производительность RBAC

### 5.1. RBAC-08 и RBAC-09

| Проверка | Итог | Источник |
|---|---|---|
| RBAC-08 Release CI #3, frontend | 307/307 | [49622204874](https://github.com/timur-911/ttr-log/actions/runs/49622204874) |
| RBAC-08 PostgreSQL | 65/65, forward и exact rollback PASS | тот же run |
| RBAC-08 Staging #1 | 406/406, включая 99 независимых mock assertions | [49622340592](https://github.com/timur-911/ttr-log-staging/actions/runs/49622340592) |
| RBAC-09 Browser run #3 | 29 PASS / 0 FAIL | [49624883027](https://github.com/timur-911/ttr-log-staging/actions/runs/49624883027) |
| RBAC-09 Staging unit #3 | 406/406 | [49624883010](https://github.com/timur-911/ttr-log-staging/actions/runs/49624883010) |

Всего RBAC-08 учитывал 471 уникальное автоматизированное утверждение/сценарий без повторного учёта общих frontend тестов (307 + 65 + 99). Это не число уникальных end-to-end требований. Браузерная проверка добавила 29 сценариев другой гранулярности: anonymous на шести маршрутах, role navigation, собственное/чужое редактирование, создание/удаление, audit, три формата экспорта, PDF preview/apply в synthetic среде, downgrade/promotion, account switch, прямой обход mock API с проверкой сохранённого состояния.

Browser run #1 остановился на неподдерживаемом runner, #2 — 22/29 из-за настройки тестов, #3 — PASS после Ubuntu 24.04, выбора нужного матча и раскрытия Notes. Это исправления тестового окружения, не дефекты Production приложения. Chromium 141.0.7390.37, тестировался локальный Staging preview; реальные RLS и сетевые задержки ещё требовали проверки.

### 5.2. RBAC-10 — контролируемый RC10/RC11 A/B

[CI run 49626406066](https://github.com/timur-911/ttr-log-staging/actions/runs/49626406066), [отчёт](https://github.com/timur-911/ttr-log-staging/blob/91b403c985e6e824dbf56f13d04a501cbdae64d3/tests/RBAC-10-performance-results.md); 16 декабря местного времени. Одинаковый Chromium и Ubuntu; 30 визитов владельца на версию плюс 9 Match Official и 8 Observer в описанном тесте.

| Медиана, мс | RC10 | RC11 | Изменение RC11/RC10 |
|---|---:|---:|---:|
| Navigation | 22,9 | 25,0 | +9,2% |
| Workspace | 30,85 | 32,0 | +3,7% |
| Paint | 47,8 | 53,2 | +11,3% |
| Warm cache hits | 96/96 | 96/96 | без изменений |

RC11 максимум 34,8/50,0/68,7 мс для трёх метрик. По одному первичному обращению за профилем на страницу; непредусмотренные сетевые запросы и uncaught page errors отсутствовали в controlled CI. Абсолютная разница небольшая, блокирующей регрессии не обнаружено. Export paint +9,8 мс, Entry +8,1 мс — наблюдение.

Ручные замеры опубликованного Staging (10 сопоставленных по маршрутам визитов):

| Медиана, мс | RC10 | RC11 | Изменение | Порог |
|---|---:|---:|---:|---:|
| Navigation ready | 232,75 | 179,55 | −22,9% | ≤400 |
| Workspace ready | 292,9 | 230,05 | −21,5% | ≤500 |
| Paint | 406,35 | 397,45 | −2,2% | ≤650 |
| Warm data cache | 32/32 | 32/32 | без изменений | 100% |

Ручные результаты показывали высокую вариативность: отдельные визиты превышали 1 с до paint. Частично задержка возникала до запуска JS (HTML responseEnd), но её точная первопричина не доказана. Медианы прошли принятые пороги. **Не следует складывать проценты RC9→RC10 и RC10→RC11 либо воспринимать искусственные CI миллисекунды как сетевое SLA Production.**

## 6. RBAC-11A–11F: интеграция с настоящим Supabase и RC12

| Этап / дата | Что проверено | Результат и подтверждение |
|---|---|---|
| 11A, 17.12 | Временный Supabase в GitHub Actions (CLI 2.79.0, Docker, PG17); Auth JWT, PostgREST RLS, Realtime | 4/4 + cleanup, [run #3 50072336041](https://github.com/timur-911/ttr-log-staging/actions/runs/50072336041). Free plan не позволил создать отдельный постоянный cloud project; выбран disposable CI. Realtime после явного JWT, bounded readiness и независимой контрольной доставки подтверждён. |
| 11B, 17.12 | Санитизированная схема приложения без реальных данных; сравнение 13 категорий, 557 объектов/entries; реальные synthetic Auth, legacy роли, fixture | [50077492791](https://github.com/timur-911/ttr-log-staging/actions/runs/50077492791), [50079132655](https://github.com/timur-911/ttr-log-staging/actions/runs/50079132655), 13/13, S01–S04 PASS. 4 аккаунта, 8 native / 10 combined / 6 angle. Не полная эквивалентность managed schemas. |
| 11C, 17.12 | Reviewed SQL на восстановленной полной прикладной схеме: forward, exact rollback, повторный forward | M01–M03 PASS, [50080446715](https://github.com/timur-911/ttr-log-staging/actions/runs/50080446715). Первая попытка остановилась до runner из-за YAML; исправление shell, без изменения SQL. |
| 11D, 17.12 | Настоящие JWT/PostgREST: CRUD, владение, immutable identity, deny persisted state, owner entitlement, live role changes, invalid JWT, upsert и audit idempotency | D01–D18, 117/117, [50082342230](https://github.com/timur-911/ttr-log-staging/actions/runs/50082342230). Run #1 остановлен P0001 для no-profile INSERT; уточнено ожидание специфичного исключения с проверкой неизменного состояния, добавлены own-delete cases. Не менялись RLS/миграция. |
| 11E, 17.12 | Реальное клиентское приложение, legacy compatibility, Realtime, PDF/экспорт, browser integration | 12/12 E01–E12, 117 API, preflight 5/5, [50088986618](https://github.com/timur-911/ttr-log-staging/actions/runs/50088986618). Исправлено разрешение зависимостей браузера. |
| 11F, 17.12 | Строгие security gates, повторы производительности, регрессия и фиксация RC12 | preflight 5/5, API 117/117, E12/12, SEC 4/4, PERF 7/7, 210 measurements, XLSX 30/30, cleanup PASS: [CI #5](https://github.com/timur-911/ttr-log-staging/actions/runs/50097794076), [Regression #14](https://github.com/timur-911/ttr-log-staging/actions/runs/50097794273). |

### 6.1. Security hardening зависимостей — RC12

В RC11 финальные SEC-03/SEC-04 потребовали точного закрепления версии Supabase JS и отказа от непроверенных внешних исполняемых библиотек. Вместо ослабления тестов создан [RC12 / 91b403c](https://github.com/timur-911/ttr-log-staging/commit/91b403c985e6e824dbf56f13d04a501cbdae64d3), сохранены проверенные локальные distributions:

| Библиотека | Пин | Файлы |
|---|---|---|
| Supabase JS | 2.89.0 | vendor/supabase.js |
| D3 | 7.9.0 | vendor/d3.min.js |
| SheetJS xlsx | 0.18.5 | vendor/xlsx.full.min.js |
| PDF.js (pdfjs-dist) | 3.11.174 | vendor/pdf.min.js, vendor/pdf.worker.min.js |

Добавлены лицензии, npm lock и vendor/manifest.json с SHA-256 и npm integrity; 5/5 файлов сверены с независимо установленными distributions, затем в локальном Production commit. SEC-05 проверял literal Notes round-trip без инъекции DOM, SEC-06 — neutralization CSV и строковые типы XLSX. Это не полный аудит всех XSS или CVE; старые PDF.js и SheetJS остаются предметом самостоятельного обновления, существующие isEvalSupported:false и export-only scope — меры ограничения, а не доказательство отсутствия рисков.

### 6.2. Финальный performance acceptance RC12

30 повторений каждого сценария; p50/p95/max (nearest-rank), мс, локальная синтетическая интеграционная среда. Пороги из [final-validation.md](https://github.com/timur-911/ttr-log-staging/blob/99d12a7a4b4137d79ac292fc580567e2dd98cc3b/db/rbac-11/final-validation.md).

| Сценарий | p50 | p95 | max | Порог, мс |
|---|---:|---:|---:|---:|
| P01 Cold login (включая context setup/close) | 432 | 456 | 527 | 5000 |
| P02 Warm Export/Journal round trip | 334 | 394 | 411 | 3000 |
| P03 Authenticated API read | 2 | 3 | 21 | 500 |
| P04 Подготовка формы, save и persisted check | 355 | 408 | 438 | 1500 |
| P05 Независимая API запись → наблюдаемое обновление Journal | 337 | 399 | 431 | 3000 |
| P06 XLSX download + re-enable | 141 | 164 | 243 | 5000 |
| P07 Input → два animation frames | 33 | 50 | 50 | 300 |

Все семь сценариев прошли. P06: 30 действительных скачиваний и проверка каждого workbook (74 строки), pacing 250 мс вне замера. Первопричина ранее наблюдавшихся слишком быстрых повторных скачиваний не установлена окончательно. 210 замеров — сумма повторов, не число отдельных функциональных требований. Метрики не представляют SLA реальной сети.

**Решение:** 17 декабря RBAC-11F закрыт, RC12 заморожен отдельным коммитом, CI/test commit e4da9f1, acceptance 99d12a7. Развёртывание ещё не было разрешено; требовался RBAC-11G.

## 7. RBAC-11G: подготовка реального выпуска — 17–18 декабря

### 7.1. Backup & Restore

- Read-only проверка Production: baseline v0.8.1 `1c236e8`, PostgreSQL 17.12, 1 admin и 3 legacy observers, 60 native / 130 combined / 97 углов (Chengdu 2026); 4 Auth users, отсутствовали storage buckets/objects.
- GitHub Pages: legacy, main/root, HTTPS enforced, без CNAME. Инвентаризированы TTR PostgreSQL RBAC Tests и pages-build-deployment. На прежнем main .github отсутствовал; RBAC workflow существовал на release branch. Нельзя было бездумно слить всю ветку разработки.
- Локальный оператор подготовил PostgreSQL client 17.12, Docker 29.10.2, Supabase CLI 3.7.0. Устаревшие Xcode Command Line Tools и отсутствие нужных CLI устранены. Использован отдельно подтверждённый Session Pooler, без передачи паролей в чате.
- Логическое резервирование roles.sql, schema.sql, data.sql; SHA-256 3/3; неизменный публичный manifest до и после dump. Первый локальный restore показал отличающийся schema hash при совпадающих data/profile hash. Диагностика 6 функций, 17 relations, ACL и default privileges выявила более широкие локальные grants. Чистый restore v2 с проверенной подготовкой default privileges дал полное равенство reviewed manifest. Исходный dump не редактировался.
- Реальная изолированная копия: 4 Auth users, 4 identities, 4 profiles, ноль orphan profiles. Forward→validate→rollback→повторный forward→повторная validate завершены успешно; восстановлены исходные profile/schema/data hashes, затем повторены ожидаемые migrated hashes. Дополнительно проверены 5 sequences, 5 extensions, Realtime publication ttr_reviews (columns/filter).
- Локальные проверки браузера на адаптированной копии с ограничением доступа к Production API: Admin и Match Official; статические 6/6, functional 36/36 по сводному runbook. PDF preview без применения, CSV/JSON/XLSX, Login Log, доступ к чужим записям и выход.
- Создан AES-256 encrypted DMG, прочитан read-only, внутренние checksums совпали; локальная и независимая облачная копия проверены по SHA-256. В Production ранее не вносились изменения. После fresh freeze подготовлен новый отдельный финальный backup, а не повторное использование старого.

### 7.2. Выборочная сборка продукта

Production commit `47b3c8b6db2c4c1e671ef667ad1706b71c835387` подготовлен локально с родителем `1c236e8` и точными runtime bytes RC12 (26 изменённых/добавленных файлов, 3679 вставок/64 удаления). Не объединяли 28-коммитную ветку RC12 целиком: она включала SQL, тесты и документы. Infrastructure integrity и runtime equivalence = 0 (git diff --quiet exit code). Пять vendor SHA-256 совпали. Допущены два ранее известных форматных исключения — vendor/supabase.js (upstream formatting) и trailing whitespace в dashboard-bundle.js:161; сохранены неизменные проверенные bytes.

### 7.3. Maintenance Gate и выпуск

Локально отрепетирован отдельный PostgREST pre-request hook ttr_maintenance.reject_request(), HTTP 503/PT503; схема приложения и данные неизменны при установке. Аноним, Admin, Match Official и service_role проверены (19/19 HTTP/RPC вызовов); существующий JWT блокируется; прямой операторский SQL сохраняется. Auth sign-in при активной блокировке возможен: механизм ограничивает Data API, не все managed endpoints. После согласования scoped freeze владелец подтвердил отсутствие внешних прямых writers. Auth fingerprint проверялся в нескольких точках, полный технический freeze Auth не установлен.

**Контрольные разрешения и результаты:**

| Контроль | Итог |
|---|---|
| Final Readiness | 7/7 PASS |
| MAINTENANCE GO (отдельное разрешение только блокировки и backup) | Gate ON, fresh backup/restore и повторная локальная репетиция; 8/8 PASS |
| CUTOVER GO (отдельное разрешение миграции и публикации) | Forward/validate, rollback tag/bundle, обычный push согласованного SHA, Pages built, 21 asset byte verification |
| Post-deploy verification | 6/6 PASS, включая Auth fingerprint против backup, hook и reviewed manifest |
| OPEN GO (отдельное разрешение открытия) | 5/5 PASS: hook OFF, API доступен без раскрытия anonymous данных, post-opening DB manifest равен pre-opening |
| Production Smoke Test | 10/10 PASS, подтверждён владельцем |

18 декабря RC12 принят окончательно. Роли: 1 Admin, 0 Observer, 3 Match Official. Схема и migrated profile fingerprint подтверждены независимым read-only preflight. Контрольные количества 60/130/97 сохранены. До открытого smoke полный прикладной data fingerprint равнялся ожидаемому результату. После интерактивных входов общий data hash изменился (в составе manifest присутствует Login Log); независимой пообъектной атрибуции изменения только Login Log нет. Не следует описывать общий hash после открытия как неизменный.

### 7.4. Инциденты и решения

| Инцидент | Принятое решение |
|---|---|
| Ранний local restore ACL mismatch | Диагностика и чистый восстановленный target с подготовкой default privileges; точное равенство manifest |
| Service_role recovery HTTP 403 локально; дополнительный Python stdin EOF | Отдельное возобновление и authenticated Admin recovery; service_role 403 не root-caused |
| Port 54321 collision, сетевые интерфейсы/offline guard, pooler timeout | Остановка вместо сброса Production, повторная безопасная локальная репетиция после устранения блокеров |
| Maintenance catalog state differs | Исправлен двойной подсчёт pg_roles и pg_db_role_setting (одно и то же свойство); проверка авторитетного каталога |
| Cutover stage 10: Session Pooler разрыв после push | Проверка фактического DB и main, не повторная миграция; post-deploy 6/6 PASS |
| Ошибочный пароль при opening | Остановка до изменения, повторный ввод, opening 5/5 PASS |
| Временный сбой Match Official sign-in / ранее Journal spinner | Вход/страница восстановились без новых Production изменений; причина не доказана |

При каждом неопределённом результате проверялись реальные состояние/manifest/commit, а не сообщение скрипта как единственный источник истины. Автоматический rollback, force push или слепое повторение forward не использовались.

## 8. Итоговая архитектура и эксплуатационный статус

| Компонент | Production | Staging / испытания |
|---|---|---|
| Репозиторий | timur-911/ttr-log, main | timur-911/ttr-log-staging; rc12-security сохраняется как frozen candidate; main содержит документацию и Staging history |
| Frontend | GitHub Pages, статические HTML/JS/CSS и локальные библиотеки | Синтетический локальный mock preview; изолированные CI browser fixtures |
| Backend | Production Supabase PostgreSQL/Auth/PostgREST/Realtime; RLS | Disposable Supabase через GitHub Actions (не утверждается наличие отдельного постоянного hosted Staging DB) |
| Пользователи | Реальные учётные записи; admin/match_official/observer модель | Synthetic accounts; для восстановления использовался отдельный offline local sandbox с данными Production |
| Состояние | RC12 LIVE; maintenance hook OFF | Frozen RC12 неизменён; развивать следующий цикл отдельно |

### 8.1. Границы достигнутого результата

- Нет доказательства универсального ускорения в процентах для любой сети/устройства; лабораторные и ручные замеры измеряют разные условия.
- Тесты представительны, но не исчерпывают все браузеры, модели угроз, каждую API операцию и долгосрочную нагрузку. Local service_role recovery HTTP403, transient Auth/Journal и pooler проблемы остаются наблюдениями.
- Tested logical backup/restore относится к прикладной БД и зафиксированным Auth/sequence/ACL проверкам; полноценное disaster recovery всей облачной платформы не доказано. Freeze Data API не равен полному техническому Auth freeze.
- Неактивная функция maintenance сохранена для отдельно разрешённого контролируемого восстановления блокировки. После открытия нельзя применять старый rollback вслепую; нужно оценить новые записи, согласовать DB и frontend rollback и отдельно авторизовать восстановление.
- Два старых vendor пакета, CI checkout deprecation, организация регулярных backups и улучшение release automation — дальнейшие задачи. Они не представлены как реализованные в RC12.

### 8.2. Выводы и рекомендации (не выполненные работы)

1. Наблюдение Production первые 24–48 ч: ошибки Auth, Journal/Statistics/Dashboard, Realtime и скорость cold/warm открытия; не менять данные искусственно.
2. Архивировать выпуск: этот отчёт, Final Go/No-Go Report, Release Runbook, private encrypted backups/checksums, baseline tag/bundle, frozen RC12.
3. После стабилизации — Staging Synchronization Audit; выделить новый development branch, оставить исторический RC12 неизменным, проверить mock/real integration separation. Не заменять Staging полной копией Production.
4. Улучшить CI/CD: один идемпотентный release runner, read-only retry для временных соединений, проверка resume state, один атомарный набор manifest checks, ограниченные ручные approval gates, отчёт и безопасное восстановление. Не автоматизировать необоснованный destructive rollback.
5. Регулярное резервирование и контроль восстановления, политика хранения и удаление offline real-data sandbox после отдельного согласования. Отдельная задача по неактивной maintenance функции и vendor upgrades.
6. Сформировать baseline тестирования Production latency на репрезентативных маршрутах, с разными сетями/браузерами, без смешивания CI и сетевых результатов. Уточнить metric definitions и SLO.

## 9. Индекс первичных источников и артефактов

- [Production history](https://github.com/timur-911/ttr-log/commits/main/) — 9e83552, 3d47fa4, 437fd67, 1c236e8, 47b3c8b.
- [Staging history](https://github.com/timur-911/ttr-log-staging/commits/main/) — RC1–RC10, RBAC-07–11F, RBAC-11G closure.
- [Frozen RC12 tree](https://github.com/timur-911/ttr-log-staging/tree/91b403c985e6e824dbf56f13d04a501cbdae64d3) — ранние RBAC SQL/test docs, permissions/cache modules, vendor manifest/lock.
- [RBAC-06 test-results](https://github.com/timur-911/ttr-log-staging/blob/91b403c985e6e824dbf56f13d04a501cbdae64d3/db/rbac-06/test-results.md), [MIG-ADR-10](https://github.com/timur-911/ttr-log-staging/blob/91b403c985e6e824dbf56f13d04a501cbdae64d3/db/rbac-06/MIG-ADR-10.md).
- [RBAC-08 coverage](https://github.com/timur-911/ttr-log-staging/blob/91b403c985e6e824dbf56f13d04a501cbdae64d3/tests/RBAC-08-coverage.md), [RBAC-09 browser results](https://github.com/timur-911/ttr-log-staging/blob/91b403c985e6e824dbf56f13d04a501cbdae64d3/tests/RBAC-09-browser-results.md), [RBAC-10 performance results](https://github.com/timur-911/ttr-log-staging/blob/91b403c985e6e824dbf56f13d04a501cbdae64d3/tests/RBAC-10-performance-results.md).
- RBAC-11A–D acceptance documents in frozen candidate tests/: RBAC-11A-feasibility-results.md, RBAC-11B-acceptance.md, RBAC-11C-acceptance.md, RBAC-11D-acceptance.md. [RBAC-11 reviewed SQL](https://github.com/timur-911/ttr-log-staging/tree/e4da9f194f53e8de872bc27d88de0445c6b82167/db/rbac-11/reviewed). [RBAC-11E/F final validation](https://github.com/timur-911/ttr-log-staging/blob/99d12a7a4b4137d79ac292fc580567e2dd98cc3b/db/rbac-11/final-validation.md).
- [Final Go/No-Go Report](final-go-no-go-report.md) — commit 901412a; [Production Release Runbook](release-runbook.md) — commit 6f5b61b. Это источники подробных backup/restore/maintenance/cutover evidence и процедур. Ранее указанные NO-GO являются историческими этапами, а не действующим решением после закрытия.
- Личные диагностические JSON RC9/RC10 и terminal/UI evidence владельца: ранние единичные замеры и операционные проверки. Приватные оригиналы, backups, user UUIDs, пароли и Auth fingerprints не включены в публичный архив.

Пределы ретроспективы: составлена по фактической истории коммитов, доступным репозиторным документам и сохранённым сообщениям оператора. Это реконструкция завершённого цикла, а не журнал каждой промежуточной команды. Отдельные ранние RBAC-02/03/05 записи и полноценный baseline single-page timings не обнаружены. Не утверждается независимое повторное проведение всех исторических тестов.

**Итог:** архитектурный цикл завершён — многостраничное приложение, ускоренный критический путь, изоляция кэша и модулей, серверная RBAC, автоматизированные тесты, воспроизводимый релиз с проверенным восстановлением. RBAC-11G CLOSED, RC12 LIVE, owner acceptance GO (18.12.2026). Документальная фиксация не меняет Production и frozen RC12.
