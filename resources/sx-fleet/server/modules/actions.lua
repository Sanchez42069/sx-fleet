-- Handlingskatalog for sx-fleet (F0). Samme format som sx-police (bridge/interfaces/permissions.lua).
-- Rollerne er et redigerbart standardforslag, ikke hårdkodede: kunden ændrer job og grad i
-- config/config.lua (Access.roles). Adminrettigheden kontrolleres på serveren og er uafhængig af politijobbet.
-- Handlingerne for køretøjer, værksted, økonomi og indstillinger tilføjes i deres faser (F1-F12).
-- Betjente, flådeansvarlige og ledelse (redigerbart forslag), eller administrator.
local OFFICERS = { anyOf = { { roles = { "officer", "fleet_manager", "management" } }, { ace = "sx-fleet.admin" } } }

return {
    actions = {
        ["admin.status"] = { module = "admin", scope = "player", sensitive = false, audit = false,
            default = { ace = "sx-fleet.admin" }, desc = "Kapabilitetsrapport og status." },
        ["portal.open"] = { module = "portal", scope = "player", sensitive = false, audit = false,
            default = { anyOf = { { roles = { "officer", "fleet_manager", "management", "mechanic" } },
                { ace = "sx-fleet.admin" } } },
            desc = "Åbn administrationsportalen. Hvad der vises, afgøres af de enkelte handlinger." },
        ["terminal.open"] = { module = "vehicle", scope = "player", sensitive = false, audit = false,
            default = { anyOf = { { roles = { "officer", "fleet_manager", "management", "mechanic" } },
                { ace = "sx-fleet.admin" } } },
            desc = "Brug udleveringsterminalen." },
        ["vehicle.issue"] = { module = "vehicle", scope = "player", sensitive = false, audit = false,
            default = OFFICERS,
            desc = "Få udleveret et køretøj (og modtage en overdragelse)." },
        ["vehicle.return"] = { module = "vehicle", scope = "player", sensitive = false, audit = false,
            default = OFFICERS,
            desc = "Aflevere et køretøj (egen udlevering eller patruljens)." },
        ["vehicle.lock"] = { module = "vehicle", scope = "player", sensitive = false, audit = false,
            default = {},
            desc = "Låse og låse op. Åben handling: Fleet-adgangen til netop det køretøj afgør "
                .. "(nøgle, patrulje, mekaniker, bjærgning, admin)." },
        ["vehicle.fault.clear"] = { module = "vehicle", scope = "player", sensitive = false, audit = false,
            default = { anyOf = { { roles = { "mechanic", "fleet_manager" } }, { ace = "sx-fleet.admin" } } },
            desc = "Ophæve fejlmeldinger på et køretøj." },
        ["vehicle.service"] = { module = "vehicle", scope = "player", sensitive = false, audit = false,
            default = { anyOf = { { roles = { "mechanic", "fleet_manager" } }, { ace = "sx-fleet.admin" } } },
            desc = "Melde service udført på et køretøj." },
        ["access.mechanic"] = { module = "vehicle", scope = "player", sensitive = true, audit = true,
            default = { anyOf = { { roles = { "mechanic", "fleet_manager" } }, { ace = "sx-fleet.admin" } } },
            desc = "Midlertidig mekanikeradgang til et køretøj (logges)." },
        ["access.tow"] = { module = "vehicle", scope = "player", sensitive = true, audit = true,
            default = { anyOf = { { roles = { "mechanic", "fleet_manager" } }, { ace = "sx-fleet.admin" } } },
            desc = "Midlertidig bjærgningsadgang til et køretøj (logges)." },
        ["admin.vehicles"] = { module = "admin", scope = "player", sensitive = true, audit = true,
            default = { ace = "sx-fleet.admin" },
            desc = "Oprette køretøjer, se registret og afklare uklar garagestatus (/sx-fleet:vehicle)." },
        ["admin.settings"] = { module = "admin", scope = "player", sensitive = true, audit = true,
            default = { ace = "sx-fleet.admin" }, desc = "Ændre systemindstillinger og stationer." },
    },
    -- Standardforslag (spec v1.0 afsnit 4): police grad 0-2 Betjent, 3 Flådeansvarlig, 4 Ledelse, mechanic
    -- Mekaniker. Grad er mindste grad. Kunden retter det i Config.Access.roles.
    defaultRoles = {
        officer = { jobs = { police = 0 } },
        fleet_manager = { jobs = { police = 3 } },
        management = { jobs = { police = 4 } },
        mechanic = { jobs = { mechanic = 0 } },
    },
    deviceDefaults = { seats = { -1, 0 }, requires = {} },
    modules = { "admin", "portal", "vehicle" },
}
