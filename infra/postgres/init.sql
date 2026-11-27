-- Демо-сеть центра Москвы. Координаты приблизительные: сегменты между
-- остановками прямые, этого достаточно для MVP-прогноза и карты.
CREATE EXTENSION IF NOT EXISTS postgis;

CREATE TABLE routes (
    id SMALLINT PRIMARY KEY,
    gtfs_id TEXT,
    short_name TEXT NOT NULL,
    long_name TEXT NOT NULL,
    transport_type TEXT NOT NULL CHECK (transport_type IN ('bus', 'tram', 'trolley')),
    color TEXT NOT NULL
);

CREATE TABLE stops (
    id SMALLINT PRIMARY KEY,
    gtfs_id TEXT,
    name TEXT NOT NULL,
    code TEXT NOT NULL UNIQUE,
    location GEOGRAPHY(POINT, 4326) NOT NULL
);

CREATE TABLE route_stops (
    route_id SMALLINT NOT NULL REFERENCES routes (id) ON DELETE CASCADE,
    stop_id SMALLINT NOT NULL REFERENCES stops (id) ON DELETE CASCADE,
    stop_sequence SMALLINT NOT NULL,
    PRIMARY KEY (route_id, stop_sequence),
    UNIQUE (route_id, stop_id)
);

-- Избранное без аккаунтов: ключ — идентификатор устройства.
CREATE TABLE favorites (
    id INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    device_id TEXT NOT NULL,
    stop_id SMALLINT NOT NULL REFERENCES stops (id) ON DELETE CASCADE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    UNIQUE (device_id, stop_id)
);

CREATE INDEX stops_location_gix ON stops USING GIST (location);
CREATE INDEX favorites_device_idx ON favorites (device_id);
CREATE UNIQUE INDEX routes_gtfs_id_uidx ON routes (gtfs_id) WHERE gtfs_id IS NOT NULL;
CREATE UNIQUE INDEX stops_gtfs_id_uidx ON stops (gtfs_id) WHERE gtfs_id IS NOT NULL;

INSERT INTO routes (id, gtfs_id, short_name, long_name, transport_type, color) VALUES
    (1, 'demo-12', '12', 'Белорусский вокзал — Красные Ворота', 'bus', '#2F6FED'),
    (2, 'demo-t1', 'Т1', 'Цветной бульвар — Новокузнецкая', 'tram', '#D64545'),
    (3, 'demo-5', '5', 'Смоленская — Курская', 'trolley', '#1F8A4C');

INSERT INTO stops (id, gtfs_id, name, code, location) VALUES
    (1,  'demo-s1',  'Белорусский вокзал', 'BLRSK', ST_SetSRID(ST_MakePoint(37.5900, 55.7660), 4326)::geography),
    (2,  'demo-s2',  'Маяковская',         'MAYAK', ST_SetSRID(ST_MakePoint(37.6020, 55.7635), 4326)::geography),
    (3,  'demo-s3',  'Тверская',           'TVERS', ST_SetSRID(ST_MakePoint(37.6120, 55.7610), 4326)::geography),
    (4,  'demo-s4',  'Охотный Ряд',        'OHOTN', ST_SetSRID(ST_MakePoint(37.6220, 55.7575), 4326)::geography),
    (5,  'demo-s5',  'Лубянка',            'LUBYA', ST_SetSRID(ST_MakePoint(37.6320, 55.7605), 4326)::geography),
    (6,  'demo-s6',  'Красные Ворота',     'KRASN', ST_SetSRID(ST_MakePoint(37.6440, 55.7650), 4326)::geography),
    (7,  'demo-s7',  'Цветной бульвар',    'CVETN', ST_SetSRID(ST_MakePoint(37.6220, 55.7720), 4326)::geography),
    (8,  'demo-s8',  'Трубная',            'TRUBN', ST_SetSRID(ST_MakePoint(37.6240, 55.7660), 4326)::geography),
    (9,  'demo-s9',  'Кузнецкий Мост',     'KUZNE', ST_SetSRID(ST_MakePoint(37.6260, 55.7600), 4326)::geography),
    (10, 'demo-s10', 'Китай-город',        'KITAY', ST_SetSRID(ST_MakePoint(37.6340, 55.7540), 4326)::geography),
    (11, 'demo-s11', 'Новокузнецкая',      'NOVOK', ST_SetSRID(ST_MakePoint(37.6300, 55.7465), 4326)::geography),
    (12, 'demo-s12', 'Смоленская',         'SMOLN', ST_SetSRID(ST_MakePoint(37.5880, 55.7500), 4326)::geography),
    (13, 'demo-s13', 'Арбатская',          'ARBAT', ST_SetSRID(ST_MakePoint(37.6000, 55.7525), 4326)::geography),
    (14, 'demo-s14', 'Библиотека Ленина',  'BIBL',  ST_SetSRID(ST_MakePoint(37.6100, 55.7535), 4326)::geography),
    (15, 'demo-s15', 'Площадь Революции',  'REVOL', ST_SetSRID(ST_MakePoint(37.6280, 55.7560), 4326)::geography),
    (16, 'demo-s16', 'Курская',            'KURSK', ST_SetSRID(ST_MakePoint(37.6480, 55.7580), 4326)::geography);

INSERT INTO route_stops (route_id, stop_id, stop_sequence) VALUES
    (1, 1, 1), (1, 2, 2), (1, 3, 3), (1, 4, 4), (1, 5, 5), (1, 6, 6),
    (2, 7, 1), (2, 8, 2), (2, 9, 3), (2, 5, 4), (2, 10, 5), (2, 11, 6),
    (3, 12, 1), (3, 13, 2), (3, 14, 3), (3, 4, 4), (3, 15, 5), (3, 10, 6), (3, 16, 7);
