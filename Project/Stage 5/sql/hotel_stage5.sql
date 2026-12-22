-- ============================================================================
-- ЭТАП 5. РЕАЛИЗАЦИЯ БД «УПРАВЛЕНИЕ ГОСТИНИЧНЫМ КОМПЛЕКСОМ» (PostgreSQL)
-- Студент: Вобленко Глеб Владимирович | Группа: 11/1-РПО-26/1
-- ============================================================================

-- ============================================================================
-- ЧАСТЬ 1. СОЗДАНИЕ СТРУКТУРЫ (DDL) И ЗАГРУЗКА НАЧАЛЬНЫХ ДАННЫХ (INSERT)
-- (Выполните этот блок ДО начала записи видео)
-- ============================================================================

CREATE EXTENSION IF NOT EXISTS btree_gist;

-- 1. Справочник: Корпус (building)
CREATE TABLE building (
    id_корпуса SMALLINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    название VARCHAR(100) NOT NULL UNIQUE,
    адрес VARCHAR(250) NOT NULL
);

-- 2. Слабая сущность: Этаж (floor)
CREATE TABLE floor (
    id_корпуса SMALLINT NOT NULL REFERENCES building(id_корпуса)
        ON UPDATE CASCADE ON DELETE RESTRICT,
    номер_этажа SMALLINT NOT NULL CHECK (номер_этажа > 0),
    PRIMARY KEY (id_корпуса, номер_этажа)
);

-- 3. Справочник: Категория_номера (room_category)
CREATE TABLE room_category (
    id_категории SMALLINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    название VARCHAR(50) NOT NULL UNIQUE,
    базовая_цена NUMERIC(10, 2) NOT NULL CHECK (базовая_цена >= 0)
);

-- 4. Слабая сущность: Номер (room)
CREATE TABLE room (
    id_корпуса SMALLINT NOT NULL,
    номер_этажа SMALLINT NOT NULL,
    номер_комнаты VARCHAR(10) NOT NULL,
    id_категории SMALLINT NOT NULL REFERENCES room_category(id_категории)
        ON UPDATE CASCADE ON DELETE RESTRICT,
    вместимость SMALLINT NOT NULL CHECK (вместимость > 0),
    PRIMARY KEY (id_корпуса, номер_этажа, номер_комнаты),
    CONSTRAINT fk_room_floor FOREIGN KEY (id_корпуса, номер_этажа)
        REFERENCES floor(id_корпуса, номер_этажа)
        ON UPDATE CASCADE ON DELETE RESTRICT
);

-- 5. Данные клиентов: Гость (guest)
CREATE TABLE guest (
    id_гостя INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    паспорт VARCHAR(20) NOT NULL UNIQUE,
    фамилия VARCHAR(50) NOT NULL,
    имя VARCHAR(50) NOT NULL,
    отчество VARCHAR(50),
    телефон VARCHAR(20) NOT NULL
);

-- 6. Факты бронирования: Бронь (booking)
CREATE TABLE booking (
    id_брони BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    id_гостя INTEGER NOT NULL REFERENCES guest(id_гостя)
        ON UPDATE CASCADE ON DELETE RESTRICT,
    id_корпуса SMALLINT NOT NULL,
    номер_этажа SMALLINT NOT NULL,
    номер_комнаты VARCHAR(10) NOT NULL,
    дата_заезда DATE NOT NULL,
    дата_выезда DATE NOT NULL,
    статус VARCHAR(20) NOT NULL DEFAULT 'создана'
        CHECK (статус IN ('создана', 'активна', 'завершена', 'отменена')),
    CONSTRAINT fk_booking_room FOREIGN KEY (id_корпуса, номер_этажа, номер_комнаты)
        REFERENCES room(id_корпуса, номер_этажа, номер_комнаты)
        ON UPDATE CASCADE ON DELETE RESTRICT,
    CONSTRAINT chk_booking_dates CHECK (дата_выезда > дата_заезда),
    CONSTRAINT excl_booking_no_overlap EXCLUDE USING GIST (
        id_корпуса WITH =,
        номер_этажа WITH =,
        номер_комнаты WITH =,
        daterange(дата_заезда, дата_выезда, '[)') WITH &&
    ) WHERE (статус <> 'отменена')
) WITH (fillfactor = 85);

-- 7. Справочник услуг: Услуга (service)
CREATE TABLE service (
    id_услуги SMALLINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    название VARCHAR(100) NOT NULL UNIQUE,
    цена NUMERIC(10, 2) NOT NULL CHECK (цена >= 0)
);

-- 8. Промежуточная таблица M:N: Услуга_в_брони (booking_service)
CREATE TABLE booking_service (
    id_брони BIGINT NOT NULL REFERENCES booking(id_брони)
        ON UPDATE CASCADE ON DELETE CASCADE,
    id_услуги SMALLINT NOT NULL REFERENCES service(id_услуги)
        ON UPDATE CASCADE ON DELETE RESTRICT,
    количество SMALLINT NOT NULL DEFAULT 1 CHECK (количество > 0),
    дата_оказания DATE NOT NULL,
    PRIMARY KEY (id_брони, id_услуги)
);

-- Триггер для бизнес-правила Б7
CREATE OR REPLACE FUNCTION fn_check_booking_active_for_service()
RETURNS TRIGGER AS $$
DECLARE
    v_status VARCHAR(20);
BEGIN
    SELECT статус INTO v_status
    FROM booking
    WHERE id_брони = NEW.id_брони;

    IF v_status IN ('завершена', 'отменена') THEN
        RAISE EXCEPTION 'Бизнес-правило Б7: нельзя добавить или изменить услугу для брони со статусом "%"', v_status;
    END IF;

    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_check_booking_service_status
BEFORE INSERT OR UPDATE ON booking_service
FOR EACH ROW
EXECUTE FUNCTION fn_check_booking_active_for_service();

-- Индексы для типовых запросов
CREATE INDEX idx_room_category_building ON room (id_категории, id_корпуса);
CREATE INDEX idx_guest_last_name_lower ON guest (lower(фамилия));
CREATE INDEX idx_booking_guest ON booking (id_гостя);
CREATE INDEX idx_booking_active_dates ON booking (дата_заезда, дата_выезда)
    WHERE (статус IN ('создана', 'активна'));
CREATE INDEX idx_booking_service_date ON booking_service (id_услуги, дата_оказания);

-- Представления (VIEW)
CREATE VIEW v_booking_details AS
SELECT
    bk.id_брони,
    g.фамилия || ' ' || g.имя || COALESCE(' ' || g.отчество, '') AS гость,
    g.паспорт,
    b.название AS корпус,
    bk.номер_этажа,
    bk.номер_комнаты,
    rc.название AS категория,
    bk.дата_заезда,
    bk.дата_выезда,
    (bk.дата_выезда - bk.дата_заезда) AS ночей,
    bk.статус,
    (rc.базовая_цена * (bk.дата_выезда - bk.дата_заезда)) AS стоимость_проживания,
    COALESCE(SUM(bs.количество * s.цена), 0.00) AS стоимость_услуг,
    (rc.базовая_цена * (bk.дата_выезда - bk.дата_заезда))
        + COALESCE(SUM(bs.количество * s.цена), 0.00) AS итоговая_сумма
FROM booking bk
JOIN guest g ON g.id_гостя = bk.id_гостя
JOIN room r ON r.id_корпуса = bk.id_корпуса
    AND r.номер_этажа = bk.номер_этажа
    AND r.номер_комнаты = bk.номер_комнаты
JOIN building b ON b.id_корпуса = r.id_корпуса
JOIN room_category rc ON rc.id_категории = r.id_категории
LEFT JOIN booking_service bs ON bs.id_брони = bk.id_брони
LEFT JOIN service s ON s.id_услуги = bs.id_услуги
GROUP BY
    bk.id_брони, g.фамилия, g.имя, g.отчество, g.паспорт,
    b.название, bk.номер_этажа, bk.номер_комнаты, rc.название,
    bk.дата_заезда, bk.дата_выезда, bk.статус, rc.базовая_цена;

CREATE VIEW v_building_load_stats AS
SELECT
    b.название AS корпус,
    COUNT(r.номер_комнаты) AS всего_номеров,
    COUNT(DISTINCT bk.id_брони) FILTER (WHERE bk.статус IN ('создана', 'активна')) AS активных_броней,
    COUNT(DISTINCT bk.id_брони) FILTER (WHERE bk.статус = 'завершена') AS завершённых_броней,
    COALESCE(SUM(rc.базовая_цена * (bk.дата_выезда - bk.дата_заезда))
        FILTER (WHERE bk.статус IN ('активна', 'завершена')), 0.00) AS выручка_номера
FROM building b
LEFT JOIN room r ON r.id_корпуса = b.id_корпуса
LEFT JOIN room_category rc ON rc.id_категории = r.id_категории
LEFT JOIN booking bk ON bk.id_корпуса = r.id_корпуса
    AND bk.номер_этажа = r.номер_этажа
    AND bk.номер_комнаты = r.номер_комнаты
GROUP BY b.id_корпуса, b.название;

CREATE VIEW v_service_revenue AS
SELECT
    s.название AS услуга,
    s.цена AS текущая_цена,
    COALESCE(SUM(bs.количество), 0) AS оказано_единиц,
    COALESCE(SUM(bs.количество * s.цена), 0.00) AS выручка
FROM service s
LEFT JOIN booking_service bs ON bs.id_услуги = s.id_услуги
LEFT JOIN booking bk ON bk.id_брони = bs.id_брони AND bk.статус <> 'отменена'
GROUP BY s.id_услуги, s.название, s.цена;

-- Загрузка начальных данных (INSERT)
INSERT INTO building (название, адрес) VALUES
('Главный корпус', 'Приморский пр., д. 10'),
('Морской корпус', 'Приморский пр., д. 12'),
('Парковый корпус', 'Приморский пр., д. 14');

INSERT INTO floor (id_корпуса, номер_этажа) VALUES
(1, 1), (1, 2), (1, 3),
(2, 1), (2, 2),
(3, 1);

INSERT INTO room_category (название, базовая_цена) VALUES
('Стандарт', 4500.00),
('Комфорт', 6800.00),
('Люкс', 12500.00),
('Апартаменты', 18000.00);

INSERT INTO room (id_корпуса, номер_этажа, номер_комнаты, id_категории, вместимость) VALUES
(1, 1, '101', 1, 2),
(1, 1, '102', 1, 2),
(1, 2, '201', 2, 2),
(1, 2, '202', 2, 3),
(1, 3, '301', 3, 2),
(2, 1, '101А', 1, 2),
(2, 1, '102А', 2, 2),
(2, 2, '201А', 3, 4),
(3, 1, '01-VIP', 4, 4),
(3, 1, '02-VIP', 4, 4);

INSERT INTO guest (паспорт, фамилия, имя, отчество, телефон) VALUES
('4015 112233', 'Смирнов', 'Алексей', 'Дмитриевич', '+7-921-111-22-33'),
('4016 445566', 'Васильева', 'Ольга', 'Сергеевна', '+7-921-222-33-44'),
('4017 778899', 'Кузнецов', 'Игорь', NULL, '+7-921-333-44-55'),
('4018 102030', 'Попова', 'Мария', 'Ивановна', '+7-921-444-55-66'),
('4019 405060', 'Соколов', 'Дмитрий', 'Николаевич', '+7-921-555-66-77'),
('4020 708090', 'Михайлова', 'Елена', 'Петровна', '+7-921-666-77-88'),
('4021 121314', 'Фёдоров', 'Андрей', NULL, '+7-921-777-88-99'),
('4022 151617', 'Новикова', 'Татьяна', 'Сергеевна', '+7-921-888-99-00'),
('4023 181920', 'Морозов', 'Кирилл', 'Павлович', '+7-921-999-00-11'),
('4024 212223', 'Лебедева', 'Юлия', 'Андреевна', '+7-921-000-11-22');

INSERT INTO service (название, цена) VALUES
('Завтрак «Шведский стол»', 1200.00),
('SPA-комплекс (1 посещение)', 3500.00),
('Трансфер из аэропорта', 2500.00),
('Ужин в ресторане', 2200.00),
('Парковка (сутки)', 800.00);

INSERT INTO booking (id_гостя, id_корпуса, номер_этажа, номер_комнаты, дата_заезда, дата_выезда, статус) VALUES
(1, 1, 1, '101', '2026-12-20', '2026-12-25', 'завершена'),
(2, 1, 1, '101', '2026-12-25', '2026-12-28', 'активна'),
(3, 1, 2, '201', '2026-12-22', '2026-12-26', 'активна'),
(4, 1, 3, '301', '2026-12-23', '2026-12-27', 'активна'),
(5, 2, 1, '101А', '2026-12-28', '2027-01-03', 'создана'),
(6, 2, 2, '201А', '2026-12-29', '2027-01-05', 'создана'),
(7, 3, 1, '01-VIP', '2026-12-24', '2026-12-27', 'активна'),
(8, 1, 2, '202', '2026-12-10', '2026-12-15', 'завершена'),
(9, 2, 1, '102А', '2026-12-30', '2027-01-02', 'отменена'),
(10, 2, 1, '102А', '2026-12-30', '2027-01-04', 'создана');

INSERT INTO booking_service (id_брони, id_услуги, количество, дата_оказания) VALUES
(2, 1, 3, '2026-12-26'),
(2, 5, 3, '2026-12-25'),
(3, 1, 4, '2026-12-23'),
(3, 3, 1, '2026-12-22'),
(4, 2, 2, '2026-12-24'),
(4, 4, 2, '2026-12-25'),
(5, 3, 1, '2026-12-28'),
(6, 2, 4, '2026-12-30'),
(7, 1, 6, '2026-12-25'),
(7, 2, 2, '2026-12-26');

-- ============================================================================
-- ЧАСТЬ 2. ЗАПРОСЫ ДЛЯ ЗАПИСИ ВИДЕО
-- (Выделяйте по одному запросу и нажимайте F5 / Execute во время записи)
-- ============================================================================

-- Запрос 1. Поиск свободных номеров на заданные даты и категорию (требование П1)
SELECT
    b.название AS корпус,
    r.номер_этажа,
    r.номер_комнаты,
    rc.название AS категория,
    r.вместимость,
    rc.базовая_цена AS цена_за_сутки
FROM room r
JOIN building b ON b.id_корпуса = r.id_корпуса
JOIN room_category rc ON rc.id_категории = r.id_категории
WHERE rc.название IN ('Комфорт', 'Люкс')
  AND NOT EXISTS (
      SELECT 1
      FROM booking bk
      WHERE bk.id_корпуса = r.id_корпуса
        AND bk.номер_этажа = r.номер_этажа
        AND bk.номер_комнаты = r.номер_комнаты
        AND bk.статус IN ('создана', 'активна')
        AND daterange(bk.дата_заезда, bk.дата_выезда, '[)')
            && daterange('2026-12-25', '2026-12-28', '[)')
  )
ORDER BY rc.базовая_цена, b.название, r.номер_комнаты;

-- Запрос 2. Детали брони №4 и расчёт итоговой суммы (требование П5)
SELECT
    bk.id_брони,
    g.фамилия || ' ' || g.имя AS гость,
    b.название AS корпус,
    bk.номер_комнаты,
    rc.название AS категория,
    (bk.дата_выезда - bk.дата_заезда) AS ночей,
    (rc.базовая_цена * (bk.дата_выезда - bk.дата_заезда)) AS сумма_проживания,
    COALESCE(SUM(bs.количество * s.цена), 0.00) AS сумма_услуг,
    (rc.базовая_цена * (bk.дата_выезда - bk.дата_заезда))
        + COALESCE(SUM(bs.количество * s.цена), 0.00) AS итоговая_сумма
FROM booking bk
JOIN guest g ON g.id_гостя = bk.id_гостя
JOIN room r ON r.id_корпуса = bk.id_корпуса
    AND r.номер_этажа = bk.номер_этажа
    AND r.номер_комнаты = bk.номер_комнаты
JOIN building b ON b.id_корпуса = r.id_корпуса
JOIN room_category rc ON rc.id_категории = r.id_категории
LEFT JOIN booking_service bs ON bs.id_брони = bk.id_брони
LEFT JOIN service s ON s.id_услуги = bs.id_услуги
WHERE bk.id_брони = 4
GROUP BY bk.id_брони, g.фамилия, g.имя, b.название, bk.номер_комнаты,
         rc.название, bk.дата_заезда, bk.дата_выезда, rc.базовая_цена;

-- Запрос 3. Проверка ограничений: попытка забронировать занятый номер (Б1)
INSERT INTO booking (id_гостя, id_корпуса, номер_этажа, номер_комнаты, дата_заезда, дата_выезда, статус)
VALUES (3, 1, 1, '101', '2026-12-27', '2026-12-30', 'создана');
