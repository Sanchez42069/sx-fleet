-- oxmysql-lignende exports oven på mysql-klienten (kun udviklingsværktøj, CI). Lader database-adapteren
-- (packages/bridge/adapters/database/oxmysql.lua) køre mod MariaDB og MySQL uden FiveM. Samme signatur som
-- oxmysql 2.14.4: method(self, sql, params, cb, resource, isPromise), cb(result, fejltekst).
-- Transaktioner køres som ét klientkald (START TRANSACTION … COMMIT). Ved en fejl afbryder klienten, og serveren
-- ruller transaktionen tilbage, når forbindelsen lukkes. Ligesom oxmysql gives kun true/false tilbage.

local Cli = require("packages.test-kit.mysqlcli")

local Shim = {}

---@param database string
---@param env table? fx { DB_PORT = "3307" } for at efterligne en database, der ikke svarer
function Shim.new(database, env)
    local cli = Cli.new(database, env)
    local function wrap(fn)
        return function(_, sql, params, cb, resource, isPromise)
            local ok, result = pcall(fn, sql, params)
            if ok then
                cb(result)
            elseif isPromise then
                cb(nil, ("%s was unable to execute a query!\nQuery: %s\n%s"):format(tostring(resource),
                    tostring(sql), tostring(result)))
            end
        end
    end
    local function first(rows)
        return rows[1]
    end
    return {
        query = wrap(function(sql, params) return cli.raw(cli.bind(sql, params)) end),
        single = wrap(function(sql, params) return first(cli.raw(cli.bind(sql, params))) end),
        scalar = wrap(function(sql, params)
            local rows = cli.raw(cli.bind(sql, params))
            return rows[1] and rows[1][rows.header[1]] or nil
        end),
        insert = wrap(function(sql, params)
            local rows = cli.raw(cli.bind(sql, params) .. "; SELECT LAST_INSERT_ID() AS id")
            return tonumber(rows[#rows].id)
        end),
        update = wrap(function(sql, params)
            local rows = cli.raw(cli.bind(sql, params) .. "; SELECT ROW_COUNT() AS n")
            return tonumber(rows[#rows].n)
        end),
        transaction = function(_, queries, _, cb)
            local parts = { "START TRANSACTION" }
            for _, q in ipairs(queries) do parts[#parts + 1] = cli.bind(q[1], q[2]) end
            parts[#parts + 1] = "COMMIT"
            cb((pcall(cli.raw, table.concat(parts, ";\n"))))
        end,
        isReady = function() return cli.ready() end,
    }
end

return Shim
