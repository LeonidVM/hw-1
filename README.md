# ДЗ-1. Первый ETL-пайплайн: GBIF API → PostgreSQL. Кошачьи России
 
Jupyter Notebook разово выгружает из мировой базы биоразнообразия **GBIF** все наблюдения представителей семейства кошачьих (Felidae) на территории России, очищает их и загружает в PostgreSQL, поднятый в Docker. Повторный запуск не создаёт дублей.
 
---
 
## 1. Источник данных
 
| | |
|---|---|
| **Название** | [GBIF — Global Biodiversity Information Facility](https://www.gbif.org/), [Occurrence Search API](https://techdocs.gbif.org/en/openapi/v1/occurrence) |
| **Тип** | REST API (JSON), без ключа и авторизации |
| **Endpoint** | `GET https://api.gbif.org/v1/occurrence/search?taxonKey=9703&country=RU&hasCoordinate=true&occurrenceStatus=PRESENT&limit=300&offset={N}` |
| **Срез** | `taxonKey=9703` — семейство Felidae, `country=RU`, только записи с координатами и со статусом «обнаружен» |
| **Объём** | **5206 наблюдений** (на 30.11.2026), 18 страниц по 300 записей, ~19 видов/групп |
| **Пагинация** | offset-пагинация: `offset` + `limit` (≤ 300), стоп по `endOfRecords: true`; глубина ограничена `offset` ≤ 100 000 |
 
**Почему этот источник.** GBIF — реальный научный агрегатор тысяч датасетов (iNaturalist, музейные коллекции, палеонтологические базы), поэтому данные по-настоящему неоднородные: `eventDate` приходит в разных форматах (дата, дата со временем, интервал), один и тот же регион записан по-разному (`Moskva` / `Moscow City`), поле названия датасета имеет два варианта имени, у ~90 полей много пропусков. Transform получается содержательным. Плюс неожиданный инсайт: **74% «кошачьих» в России — домашние кошки** `Felis catus`.
 
Таксон и страну можно поменять в `.env` (`GBIF_TAXON_KEY`, `GBIF_COUNTRY`) — пайплайн тот же.
 
---
 
## 2. Схема данных источника
 
Пример ответа (сокращено: показаны используемые поля, у реальной записи их ~90):
 
```json
{
  "offset": 2000,
  "limit": 300,
  "endOfRecords": false,
  "count": 5206,
  "results": [
    {
      "key": 4606815363,
      "species": "Lynx lynx",
      "scientificName": "Lynx lynx (Linnaeus, 1758)",
      "genus": "Lynx",
      "taxonRank": "SPECIES",
      "iucnRedListCategory": "LC",
      "basisOfRecord": "HUMAN_OBSERVATION",
      "eventDate": "2024-04-03T11:12",
      "year": 2024, "month": 4, "day": 3,
      "decimalLatitude": 58.178414,
      "decimalLongitude": 52.66011,
      "coordinateUncertaintyInMeters": 244.0,
      "countryCode": "RU",
      "stateProvince": "Udmurt",
      "recordedBy": "<ник наблюдателя>",
      "institutionCode": "iNaturalist",
      "datasetKey": "50c9509d-22c7-4a22-a47d-8c48425ef4a7",
      "datasetName": "iNaturalist research-grade observations",
      "license": "http://creativecommons.org/licenses/by-nc/4.0/legalcode",
      "issues": ["COORDINATE_ROUNDED", "CONTINENT_DERIVED_FROM_COORDINATES"],
      "media": [ { "type": "StillImage", "identifier": "https://..." } ],
      "lastInterpreted": "2026-11-26T11:36:02.689+00:00"
    }
  ]
}
```
 
| Поле | Тип | Описание |
|---|---|---|
| `key` | integer | уникальный id записи в GBIF |
| `species` | string \| нет | вид; отсутствует, если особь определена только до рода |
| `scientificName` | string | научное название с автором |
| `genus`, `taxonRank` | string | род, ранг (`SPECIES`, `SUBSPECIES`, `GENUS`) |
| `iucnRedListCategory` | string | категория Красной книги МСОП: `LC`, `VU`, `EN`, `NE`... |
| `basisOfRecord` | string | `HUMAN_OBSERVATION`, `PRESERVED_SPECIMEN`, `FOSSIL_SPECIMEN`... |
| `eventDate` | string \| нет | **разный формат**: `2024-04-01`, `2024-04-08T10:23`, `2024-04-09T14:41:28`, `2019-06-01/2019-06-30` |
| `year`, `month`, `day` | integer \| нет | дата, разобранная GBIF |
| `decimalLatitude`, `decimalLongitude` | float | координаты WGS84 |
| `coordinateUncertaintyInMeters` | float \| нет | точность координат |
| `stateProvince` | string \| нет | регион (без единого справочника) |
| `recordedBy` | string \| нет | наблюдатель |
| `institutionCode`, `datasetKey` | string, UUID | источник записи |
| `datasetName` / `datasetTitle` | string | название датасета (в разных записях по-разному) |
| `license` | string (URL) | лицензия Creative Commons |
| `issues` | array of string | флаги качества данных от GBIF |
| `media` | array of object | фото / аудио |
| `lastInterpreted` | string (ISO 8601) | когда GBIF последний раз обработал запись |
 
---
 
## 3. Схема целевой таблицы
 
Таблица `raw.gbif_felidae_occurrences` создаётся [`init/init.sql`](init/init.sql) при первом старте контейнера.
 
| Колонка | Тип | Откуда / как |
|---|---|---|
| `occurrence_id` | `BIGINT PRIMARY KEY` | `key` |
| `species` | `TEXT` | `species` |
| `scientific_name` | `TEXT NOT NULL` | `scientificName` |
| `genus` | `TEXT` | `genus` |
| `taxon_rank` | `TEXT` | `taxonRank` |
| `iucn_category` | `TEXT` | `iucnRedListCategory` |
| `is_domestic` | `BOOLEAN NOT NULL` | `species = 'Felis catus'` |
| `basis_of_record` | `TEXT` | `basisOfRecord` |
| `event_date` | `DATE` | `year`/`month`/`day`, иначе первые 10 символов `eventDate` |
| `event_datetime_local` | `TIMESTAMP` | `eventDate`, только если в нём есть время |
| `event_date_raw` | `TEXT` | `eventDate` как есть |
| `latitude`, `longitude` | `DOUBLE PRECISION NOT NULL` + `CHECK` диапазона | `decimalLatitude`, `decimalLongitude` |
| `coordinate_uncertainty_m` | `DOUBLE PRECISION` | `coordinateUncertaintyInMeters` |
| `state_province` | `TEXT` | `stateProvince` (`""` → `NULL`) |
| `recorded_by` | `TEXT` | `recordedBy` |
| `institution_code` | `TEXT` | `institutionCode` |
| `dataset_key` | `UUID` | `datasetKey` (невалидный → `NULL`) |
| `dataset_name` | `TEXT` | `datasetName`, иначе `datasetTitle` |
| `license` | `TEXT` | URL → код: `CC-BY-NC-4.0`, `CC-BY-4.0`, `CC0-1.0` |
| `issues` | `TEXT[] NOT NULL` | `issues` |
| `media_count` | `INTEGER NOT NULL` | длина `media` |
| `last_interpreted` | `TIMESTAMPTZ` | `lastInterpreted` |
| `loaded_at` | `TIMESTAMPTZ NOT NULL DEFAULT now()` | время последней загрузки |
 
Индексы: `species`, `event_date`.
 
---
 
## 4. Архитектура пайплайна
 
```mermaid
flowchart LR
    API["GBIF Occurrence API<br/>GET /v1/occurrence/search<br/>taxonKey=9703, country=RU"]
 
    subgraph NB["notebooks/etl.ipynb"]
        E["Extract<br/>offset/limit до endOfRecords<br/>таймаут + ретраи 429/5xx"]
        T["Transform<br/>~90 → 23 поля, разбор eventDate,<br/>лицензии, типы, фильтры, дедуп"]
        L["Load<br/>INSERT ... ON CONFLICT<br/>DO UPDATE (upsert)"]
        E --> T --> L
    end
 
    subgraph DC["docker compose"]
        PG[("PostgreSQL 16<br/>raw.gbif_felidae_occurrences")]
    end
 
    ENV[".env"] -. параметры .-> NB
    API -- JSON --> E
    L -- psycopg2 --> PG
    NB -. логи .-> LOG["logs/etl.log"]
```
 
Текстом: `GBIF REST API → Extract (requests) → Transform (pandas) → Load (psycopg2, upsert) → Postgres raw.gbif_felidae_occurrences`.
 
**Ключевые решения:**
- **Идемпотентность** — `ON CONFLICT (occurrence_id) DO UPDATE`: повторный запуск обновляет строки, а не дублирует. В логе пишется `вставлено N, обновлено M`; на повторном запуске `вставлено 0`.
- **Дубли внутри выгрузки** — при offset-пагинации живой базы запись может «съехать» на соседнюю страницу и прийти дважды, поэтому в Transform есть дедупликация по `occurrence_id`.
- **Обработка ошибок** — повтор с экспоненциальной паузой при сетевых сбоях, `429` (с учётом `Retry-After`) и `5xx`; понятные сообщения, если нет `.env` или переменной, не поднят контейнер, нет таблицы; загрузка одной транзакцией (откат при ошибке).
- **Логирование** — модуль `logging`, вывод в ноутбук и в `logs/etl.log`.
- **Конфигурация** — пароли, URL, таксон и страна только в `.env`.
---
 
## 5. Структура репозитория
 
```
hw-1/
├── README.md
├── .gitignore
├── .env.example          # шаблон переменных окружения
├── docker-compose.yml    # PostgreSQL 16.4 + healthcheck + volume
├── init/
│   └── init.sql          # схема raw и таблица gbif_felidae_occurrences
├── notebooks/
│   └── etl.ipynb         # Extract → Transform → Load → Проверка
└── requirements.txt
```
 
---
 
## 6. Как запустить
 
Нужны: Docker с Compose v2, Python 3.10+, git.
 
```bash
# 1. Клонировать репозиторий
git clone https://github.com/LeonidVM/hw-1.git
cd hw-1
 
# 2. Создать .env из шаблона (при желании поменять пароль)
cp .env.example .env
 
# 3. Поднять Postgres и дождаться статуса healthy
docker compose up -d
docker compose ps          # STATUS: Up ... (healthy)
 
# 4. Создать виртуальное окружение и поставить зависимости
python3 -m venv .venv
source .venv/bin/activate          # Windows: .venv\Scripts\activate
pip install -r requirements.txt
 
# 5. Запустить ноутбук
jupyter notebook notebooks/etl.ipynb
#    → Kernel → Restart Kernel and Run All Cells
#    или без интерфейса:
#    jupyter nbconvert --to notebook --execute --inplace notebooks/etl.ipynb
 
# 6. Проверить результат прямо в БД
docker compose exec postgres sh -c 'psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -c "SELECT COUNT(*) FROM raw.gbif_felidae_occurrences;"'
```
 
Остановить: `docker compose down`. Удалить вместе с данными (init.sql выполнится заново): `docker compose down -v`.
 
> ⏱ **Время выгрузки** зависит от скорости GBIF: от ~2 до ~20 минут (GBIF иногда отдаёт страницу по 300 записей до 2 минут). Прогресс виден в выводе ячейки Extract и в `logs/etl.log` (`tail -f logs/etl.log`). Для быстрой проверки можно выставить `API_MAX_PAGES=2` в `.env` — загрузятся только первые 600 записей.
 
---
 
## 7. Результат
 
Вывод последней ячейки ноутбука («Проверка») после полной выгрузки:
 
```
SELECT COUNT(*) FROM raw.gbif_felidae_occurrences;  →  5206
Дублей по occurrence_id: 0
 
Наблюдения по видам:
                 species iucn_category  observations first_seen  last_seen
             Felis catus            NE          3847 2004-07-09 2026-11-16
               Lynx lynx            LC           565 2006-01-15 2026-11-07
             Felis manul            NE           393 1995-01-01 2025-01-06
         Panthera tigris            NE           224 2007-06-10 2026-10-08
         Panthera pardus            NE            46 2015-01-22 2026-09-28
        Felis silvestris            NE            32 2006-05-01 2026-06-11
               Lynx lynx            NE            27 2014-01-29 2026-08-16
        Panthera spelaea            NE            24       None       None
Prionailurus bengalensis            NE            18 2012-11-22 2026-05-17
 (до вида не определено)            NE            11       None       None
             Uncia uncia            NE             6 2014-08-12 2026-06-02
         Panthera tigris            EN             4 2023-08-02 2025-08-08
         Panthera pardus            VU             2 2022-06-11 2022-06-11
Machairodus irtyschensis            NE             2       None       None
             Felis chaus            LC             1 2026-05-16 2026-05-16
                   Felis            NE             1       None       None
            Panthera leo            NE             1       None       None
        Felis silvestris            LC             1 2026-05-31 2026-05-31
Prionailurus bengalensis            LC             1 2025-08-27 2025-08-27
 
Первые 5 строк:
21:20:14 | INFO    | ETL завершён за 1255.3 с
   occurrence_id          species     basis_of_record  event_date   latitude  \
0      841588036      Felis catus   HUMAN_OBSERVATION  2012-10-31  51.111282   
1      841588037      Felis catus   HUMAN_OBSERVATION  2012-08-05  51.210325   
2      859365723        Lynx lynx  PRESERVED_SPECIMEN        None -17.844400   
3      865739434  Panthera tigris  PRESERVED_SPECIMEN        None  60.000000   
4      865739455  Panthera tigris  PRESERVED_SPECIMEN        None  60.000000   
 
    longitude    state_province       license  
0   82.651382              None  CC-BY-NC-4.0  
1   82.087644              None  CC-BY-NC-4.0  
2  -64.410600              None       CC0-1.0  
3  105.000000  Krasnoyarsk Krai     CC-BY-4.0  
4  105.000000  Krasnoyarsk Krai     CC-BY-4.0  
```
 
**Проверка идемпотентности** — повторный запуск (на первых двух страницах):
 
```
Load завершён: вставлено 0, обновлено 600 (всего 600)
SELECT COUNT(*) FROM raw.gbif_felidae_occurrences;  →  5206   (не изменилось)
```
 
**Что видно в данных:**
- **74% записей (3847 из 5206) — домашние кошки** `Felis catus`; из диких больше всего рыси (592), манула (393) и амурского тигра (228).
- Встречаются **ископаемые** виды — пещерный лев `Panthera spelaea` и саблезубая кошка `Machairodus irtyschensis`: у палеонтологических находок нет даты наблюдения.
- **Одна запись рыси с `country=RU` имеет координаты −17.84, −64.41 — это Боливия**: фильтр GBIF по стране работает по полю `country`, а не по координатам, и ошибка в музейной записи проходит насквозь.
- **Категория МСОП непоследовательна**: один и тот же вид встречается с разными значениями (`Panthera tigris` — `NE` и `EN`, `Lynx lynx` — `LC` и `NE`), в зависимости от того, как GBIF сопоставил таксон.
- Координаты `60.0, 105.0` у старых музейных экземпляров — это «центр региона», а не точка находки.
---
 
## 8. Что можно улучшить
 
- **Проверка «страна ↔ координаты»** — отбрасывать или помечать флагом записи, у которых точка лежит вне границ России (bounding box или полигон в PostGIS); заодно ловить «округлённые» координаты вида `60.0, 105.0`.
- **Справочник видов** — отдельная таблица из `/v1/species/{key}` с русскими названиями (`vernacularNames`) и единой категорией МСОП на вид, вместо непоследовательного поля в каждой записи; синонимы (`Uncia uncia` / `Panthera uncia`, `Felis manul` / `Otocolobus manul`) приводить к принятому имени.
- **Нормализация регионов** — привести `stateProvince` к справочнику субъектов РФ (`Moskva` и `Moscow City` → «Москва»).
- **Ускорение выгрузки** — число страниц известно из первого ответа (`count`), остальные страницы можно качать параллельно (`concurrent.futures`), сократив ~20 минут до 2–3.
- **Инкрементальная загрузка** — забирать только записи, изменённые после последнего запуска (по `lastInterpreted` / `modified`).
- **Не обновлять неизменившиеся строки** — условие `WHERE ... IS DISTINCT FROM EXCLUDED...` в upsert, чтобы `loaded_at` менялся только при реальных изменениях.
- **Большие объёмы** — search API не пагинирует дальше 100 000 записей; для крупных срезов нужен асинхронный [GBIF Download API](https://techdocs.gbif.org/en/data-use/api-downloads) (нужна бесплатная регистрация).
- **Слои raw → staging → mart** — сырой JSON в `JSONB`, очистка в БД, витрина «наблюдения по видам / годам / регионам».
- **Вынести логику из ноутбука** в Python-модуль с тестами (`pytest`) и запускать по расписанию (Airflow / cron).