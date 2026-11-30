-- Выполняется автоматически при ПЕРВОМ старте контейнера Postgres
-- (файлы из /docker-entrypoint-initdb.d запускаются, только если volume пустой).

CREATE SCHEMA IF NOT EXISTS raw;

CREATE TABLE IF NOT EXISTS raw.gbif_felidae_occurrences (
    occurrence_id             BIGINT            PRIMARY KEY,  -- GBIF key, ключ идемпотентности
    species                   TEXT,                           -- NULL, если определено только до рода
    scientific_name           TEXT              NOT NULL,
    genus                     TEXT,
    taxon_rank                TEXT,                           -- SPECIES / SUBSPECIES / GENUS ...
    iucn_category             TEXT,                           -- статус Красной книги МСОП: LC / EN / NE ...
    is_domestic               BOOLEAN           NOT NULL,     -- Felis catus (домашняя кошка)
    basis_of_record           TEXT,                           -- HUMAN_OBSERVATION / PRESERVED_SPECIMEN ...
    event_date                DATE,                           -- дата наблюдения (из year/month/day)
    event_datetime_local      TIMESTAMP,                      -- местное время, если в eventDate оно было
    event_date_raw            TEXT,                           -- исходная строка eventDate
    latitude                  DOUBLE PRECISION  NOT NULL,
    longitude                 DOUBLE PRECISION  NOT NULL,
    coordinate_uncertainty_m  DOUBLE PRECISION,
    state_province            TEXT,
    recorded_by               TEXT,
    institution_code          TEXT,
    dataset_key               UUID,
    dataset_name              TEXT,
    license                   TEXT,                           -- нормализовано: CC-BY-NC-4.0, CC0-1.0 ...
    issues                    TEXT[]            NOT NULL DEFAULT '{}',  -- флаги качества от GBIF
    media_count               INTEGER           NOT NULL DEFAULT 0,
    last_interpreted          TIMESTAMPTZ,                    -- когда GBIF последний раз обработал запись
    loaded_at                 TIMESTAMPTZ       NOT NULL DEFAULT now(),

    CONSTRAINT chk_latitude  CHECK (latitude  BETWEEN -90  AND 90),
    CONSTRAINT chk_longitude CHECK (longitude BETWEEN -180 AND 180)
);

CREATE INDEX IF NOT EXISTS idx_gbif_felidae_species    ON raw.gbif_felidae_occurrences (species);
CREATE INDEX IF NOT EXISTS idx_gbif_felidae_event_date ON raw.gbif_felidae_occurrences (event_date);

COMMENT ON TABLE raw.gbif_felidae_occurrences IS
    'Наблюдения кошачьих (Felidae) в России из GBIF Occurrence API, загружаются notebooks/etl.ipynb';
