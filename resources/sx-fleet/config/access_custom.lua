-- Egne adgangsregler (custom). Åben fil (ADR-0010). Kun serveren læser den.
-- Hver funktion får (src, facts, ctx) og returnerer true eller false. facts.job() og facts.charId() giver
-- SxResult fra frameworket, facts.duty() fra tjenesteintegrationen. Brug navnet i Config.Access, fx
--   actions = { ["portal.open"] = { custom = "isFleetStaff" } }
-- En fejl i en funktion nægter netop den handling.
return {
    -- isFleetStaff = function(src, facts)
    --     local job = facts.job()
    --     return job.ok and job.data.name == "police" and job.data.grade >= 3
    -- end,
}
