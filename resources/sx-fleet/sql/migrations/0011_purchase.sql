-- sx-fleet · migration 0011 · køb og salg (F7, ADR-0014)
--
--   * sx_fleet_orders: købsordrer. preparing = klargøres, waiting = klar, men venter på en ledig plads eller krog,
--     delivered = registreret i flåden og nøgleskabet, cancelled = annulleret (reservationen frigivet), failed =
--     betalingen blev ikke gennemført. Vognnummer og køretøj sættes først ved registreringen. Ordrer slettes aldrig.
--   * radio_id: køretøjets Radio ID. Unikt og adskilt fra vognnummeret. Eksisterende køretøjer får et ved start.

CREATE TABLE IF NOT EXISTS sx_fleet_orders (
    order_id          CHAR(26)         CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    order_no          BIGINT UNSIGNED  NOT NULL,
    state             ENUM('preparing','waiting','delivered','cancelled','failed') NOT NULL,
    wait_reason       VARCHAR(24)      NULL,
    department        VARCHAR(32)      NOT NULL,
    category          VARCHAR(32)      NOT NULL,
    model             VARCHAR(32)      NOT NULL,
    station           VARCHAR(64)      NOT NULL,
    district          VARCHAR(4)       NOT NULL,
    equipment         JSON             NOT NULL,
    price             BIGINT UNSIGNED  NOT NULL,
    account_id        VARCHAR(64)      CHARACTER SET ascii COLLATE ascii_bin NULL,
    payment_id        CHAR(26)         CHARACTER SET ascii COLLATE ascii_bin NULL,
    vehicle_uid       CHAR(26)         CHARACTER SET ascii COLLATE ascii_bin NULL,
    unit              VARCHAR(24)      NULL,
    ordered_by        VARCHAR(64)      NULL,
    ordered_name      VARCHAR(96)      NULL,
    ready_at          BIGINT UNSIGNED  NOT NULL,
    created_at        BIGINT UNSIGNED  NOT NULL,
    updated_at        BIGINT UNSIGNED  NOT NULL,
    PRIMARY KEY (order_id),
    UNIQUE KEY uq_orders_no (order_no),
    KEY ix_orders_state (state, ready_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- sx:only-if missing-column sx_fleet_register radio_id
ALTER TABLE sx_fleet_register ADD COLUMN radio_id VARCHAR(16) CHARACTER SET ascii COLLATE ascii_bin NULL,
    ADD UNIQUE KEY uq_register_radio (radio_id);
