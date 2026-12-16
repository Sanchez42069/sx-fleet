-- Migrationer for sx-fleet i rækkefølge (ADR-0037 i sx-police). FiveM kan ikke liste mapper, så runneren læser
-- denne liste med LoadResourceFile. En udgivet migration ændres aldrig. Rettelser er nye migrationer.
return {
    prefix = "sx_fleet_",
    migrations = {
        { version = 1, name = "init", file = "0001_init.sql" },
        { version = 2, name = "register", file = "0002_register.sql" },
        { version = 3, name = "issues", file = "0003_issues.sql" },
        { version = 4, name = "condition", file = "0004_condition.sql" },
        { version = 5, name = "workshop", file = "0005_workshop.sql" },
        { version = 6, name = "equipment", file = "0006_equipment.sql" },
        { version = 7, name = "keycabinet", file = "0007_keycabinet.sql" },
        { version = 8, name = "stations", file = "0008_stations.sql" },
        { version = 9, name = "workshop_space", file = "0009_workshop_space.sql" },
        { version = 10, name = "economy", file = "0010_economy.sql" },
        { version = 11, name = "purchase", file = "0011_purchase.sql" },
        { version = 12, name = "order_batches", file = "0012_order_batches.sql" },
        { version = 13, name = "org_members", file = "0013_org_members.sql" },
    },
}
