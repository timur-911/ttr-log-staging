# UI refresh к показу — запись о выпуске (21.12.2026)

Статус: **CLOSED — выпущено в Production, оформлено задним числом; Production Smoke Test (раздел 7) пройден владельцем 21.12.2026.** Prod README v0.9.0-ui — e3da093; ветка отката `rollback/pre-ui-20261221` → 47b3c8b. Этот документ фиксирует изменения, разрешения, проверки и точки отката, чтобы выпуск соответствовал порядку RC12 (Staging → проверки → GO → Production → проверка после выпуска). Отступления от порядка перечислены отдельно.

## 1. Границы выпуска

- Только frontend (статические HTML/JS/CSS на GitHub Pages) и один публичный PDF.
- **База данных не менялась**: нет миграций, нет изменений Supabase, RLS, ролей и политик. Записываются те же таблицы и поля, что и в RC12 (`ttr_reviews` insert/update/delete, `team_matches` update; поля `game_number`, `score_a`, `score_b` использовались и раньше).
- RC12 (`91b403c`, ветка `rc12-security`) не изменялся.
- Production до выпуска: `47b3c8b` (RC12). После: `d8ab621`.
- Staging до выпуска: `3f659fd`. После: `532569c`.

## 2. Что изменилось

| Область | Изменение |
|---|---|
| Вход | Новый экран: поля Login/Pass, кнопка Sign in, «Forgot pass?» с подсказкой обратиться к администратору. Восстановление по почте не добавлялось. |
| Шапка | Строка турнира и дат (меняется при выборе турнира, хранится в localStorage), заголовок, ссылка «TTR regulations» (docs/ttr-regulations-2026-08.pdf), «Log out». Подпись пользователя: `ИМЯ · Роль · Last updated ДД.ММ.ГГГГ ЧЧ:ММ:СС`. Скрыта строка уровня доступа (#accessMode). |
| Tournament (новая страница, `tournament.html`) | Первая вкладка. Выбор турнира из календаря 2026 (WTT Champions, Smash, ITTF World events); данные есть только у Chengdu 2026, остальные помечены «(demo)». Даты, число столов, список официальных лиц (roster.js: имя, роль, страна, без e-mail; без рефери и заместителей), TTR MO по датам, назначение стола вручную (только localStorage браузера). Кнопка Import daily umpire schedule открывает прежний импорт PDF; Import general schedule и Import daily schedule — заглушки «not available yet». Права: просмотр `schedule.read`, импорт `schedule.manage`/`schedule.import`, как раньше. |
| New TTR | Импорт PDF перенесён на Tournament. Разделы Observation Context / Review details / Challenge type / Challenge outcome. Review details: Match type (только отображение), Individual match no., Discipline, Challenger, P2P, Subject player, Points score (—, 0–30), Game No. (—, 1–7 → `game_number`). Кнопки Challenge type 1–10 в формулировках регламента, переключатель Normal order / Frequent first (localStorage). Блокировка игрока (пары для XD/WD/MD) после двух неуспешных запросов в матче. Блок caller/decision/measurement/outcome — порядок и логика RC12 без изменений (проверено побайтно и перебором 320 комбинаций). |
| Dashboard / Quick Stats | Statistics переименована в Quick Stats. Service Toss Angle перенесён во вкладку Dashboard: Aspects, Service Toss Angle, Umpires, Players, Teams. Расчёты не менялись. |
| Имена пользователей | people.js: SHA-256 от e-mail в нижнем регистре → отображаемое имя. Открытых e-mail в коде нет. На Production сопоставлен один аккаунт. |

## 3. Коммиты Staging ↔ Production

Каждое изменение применялось одним и тем же скриптом к обоим репозиториям, сначала Staging.

| Staging | Production | Изменение |
|---|---|---|
| ba2f38a | 94327e7 | Login screen |
| 515f985 | f3837cd | Header, tournament overview, форма |
| 9a48c07 | eca6f3a | Отдельная страница Tournament |
| bf50476, a05a488, 4b44aa6 | 2ec94a0, 1abb64c, 0ef02ca | Счёт (промежуточные варианты) |
| f7285b2 | 42eaeee | Выбор турнира |
| cfeb359 | 65f8b5e | Импорт PDF на Tournament |
| a5d0631 | cdeec66 | Quick Stats, вкладка Service Toss Angle |
| 6304b4e | 5117dd7 | PDF регламента |
| 62cbcdd | c3d8a66 | Roster Chengdu, TTR MO, назначение столов |
| 3390258, 1ffbfaf, 6d05d1e, eaf7a62 | dbb8a3b, c1a43f8, 24be195, 5b5ccaa | Challenge type 1–10 |
| 1ada56b | c02e68c | Points score |
| ddf29a2 | e7feb4c | Normal order / Frequent first |
| 13462a2 | bcddbd8 | Правило двух неуспешных запросов |
| 583bb3d | 23f50a9 | Возврат порядка блока outcome как в RC12 |
| ca5f5e2, 18db602 | f7c7070, 5c26381 | Подпись пользователя |
| 6b9b968, 097eac4 | 3ec97ef, 5daae29 | Review details, Game No. |
| ff6a634 | 22ff919 | Скрыт #accessMode |
| 532569c | d8ab621 | Шапка следует выбранному турниру |

## 4. Разрешения владельца (время Алматы, UTC+5)

| Шаг | Разрешение |
|---|---|
| Работа на Staging | Поручение владельца на подготовку интерфейса к показу на Production, 21.12 ≈13:45 |
| Production 5c26381 | GO владельца, ≈15:16 |
| Production 5daae29 | GO владельца, ≈15:26 |
| Production 22ff919 | Прямое указание владельца «убери … с тестового и с прода», ≈15:30 |
| Production d8ab621 | GO владельца, 17:52 |
| Оформление выпуска | Указание владельца «узаконить», 21.12 после выпуска d8ab621 |

## 5. Проверки

- **CI Staging на 532569c** — все зелёные: TTR Staging RBAC Tests [50804799799](https://github.com/timur-911/ttr-log-staging/actions/runs/50804799799), TTR Browser Authorization Regression [50804799762](https://github.com/timur-911/ttr-log-staging/actions/runs/50804799762), TTR Paired Performance Benchmark [50804799907](https://github.com/timur-911/ttr-log-staging/actions/runs/50804799907). Эти же три workflow прошли на каждом промежуточном коммите Staging.
- **Локальный браузерный прогон RBAC-09**: 29 PASS / 0 FAIL после каждого изменения. Тесты B05, B12, E08 обновлены под новую разметку (импорт PDF теперь на Tournament); проверяемые правила доступа не ослаблялись.
- **Эквивалентность Staging ↔ Production** (532569c против d8ab621, все .html/.js/.css кроме vendor): различия только средовые и существовавшие до выпуска — mock-db вместо Supabase-клиента, баннер STAGING, CDN вместо vendor/, префиксы ключей хранилища `ttr-staging-*`, autocomplete полей входа, строка статуса, демо-имена в people.js, источник Report в angle-viz.js. Изменений логики между средами нет.
- **Production после выпуска** (без входа): все страницы и новые ресурсы отдаются 200, ошибок в консоли нет, новая разметка и скрипты загружены, Pages build для d8ab621 — success.
- **Персональные данные**: на сайт попадают только имя, роль и страна официальных лиц; e-mail хранятся только как SHA-256. PDF регламента проверен, персональных данных нет.

## 6. Отступления от порядка RC12 и как они закрыты

| Отступление | Закрытие |
|---|---|
| Коммиты шли сразу в `main` Staging, без отдельной ветки разработки | Состояние зафиксировано веткой `release/ui-refresh-20261221` на 532569c. Следующие изменения — в ветке разработки Staging, слияние в main после зелёного CI. |
| Не было Go/No-Go отчёта до выпуска | Этот документ. |
| Тег отката не был создан до выпуска | Предлагается ветка отката `rollback/pre-ui-20261221` на 47b3c8b в Production (нужен GO; Pages строится только из main, ветка на сайт не влияет). |
| Нет записи в журнале версий Production README | Предлагается запись в README Production (нужен GO; меняет только README, runtime не меняется). |
| Production собирался не копированием байтов из Staging, а тем же скриптом | Эквивалентность проверена (раздел 5). |
| Нет Production Smoke Test с входом | Чек-лист ниже, выполняет владелец. |

## 7. Production Smoke Test (выполнен владельцем 21.12.2026 — PASS)

1. Вход и выход своим аккаунтом; подпись «KHOJAYEV Timur · Роль · Last updated …».
2. Tournament: выбор Chengdu и демо-турнира, шапка меняется, на других вкладках та же шапка.
3. Tournament: Import daily umpire schedule открывает импорт PDF (предпросмотр без применения).
4. New TTR: создать тестовую запись с Game No. и Points score, проверить её в Journal, удалить.
5. Dashboard: вкладка Service Toss Angle строит график; Quick Stats открывается.
6. Export: CSV/JSON/XLSX скачиваются.

## 8. Откат

Только новым коммитом в `main`, без переписывания истории: `git revert` нужных коммитов или восстановление файлов из 47b3c8b (полный откат к RC12), 5c26381 или 5daae29. База данных откатывать не нужно.

## 9. Известные ограничения

- Список турниров, кроме Chengdu, демонстрационный; назначение столов TTR MO хранится только в браузере.
- Import general schedule и Import daily schedule не реализованы.
- «Live updates unavailable. Use Refresh.» — поведение RC12 при ошибке подписки Supabase Realtime; данные корректны, Refresh работает.
