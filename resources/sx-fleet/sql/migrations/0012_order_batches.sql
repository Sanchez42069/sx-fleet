-- sx-fleet · migration 0012 · samlede bestillinger (F7b)
--
--   * batch_no: bestillingens nummer. En bestilling kan indeholde mange køretøjer. Hvert køretøj er stadig sin
--     egen ordrelinje med egen reservation, levering og tilstand. NULL (ordrer fra før F7b) = ordrens eget nummer.

-- sx:only-if missing-column sx_fleet_orders batch_no
ALTER TABLE sx_fleet_orders ADD COLUMN batch_no BIGINT UNSIGNED NULL, ADD KEY ix_orders_batch (batch_no);
