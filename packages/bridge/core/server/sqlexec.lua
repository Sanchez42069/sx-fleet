-- Executor til migrationsrunneren på FXServer: oxmysql 2.14.4 (fase 1.2). Database-adapteren i fase 1.3
-- (afvigelse 10) erstatter den for resten af produktet.
--
-- oxmysql kalder ikke en almindelig callback ved fejl (verificeringsnoter §5). Derfor bruges samme kald som
-- oxmysqls egen MySQL.query.await: callback med fejl som andet argument (isPromise = true) og Citizen.Await.
-- En fejl bliver til en Lua-fejl med databasens besked. Skal køres i en tråd (CreateThread).

local SqlExec = {}

---@param natives { exports: table, promise: table, Citizen: table, GetCurrentResourceName: function }
function SqlExec.oxmysql(natives)
    local resource = natives.GetCurrentResourceName()
    local function call(method, sql, params)
        local ox = natives.exports.oxmysql
        local p = natives.promise.new()
        ox[method](ox, sql, params, function(result, err)
            if err then
                -- oxmysql: "<resource> was unable to execute a query!\nQuery: …\n<besked>". Kun beskeden bruges.
                local message = tostring(err):match("([^\n]+)$") or tostring(err)
                p:reject(message)
            else
                p:resolve(result)
            end
        end, resource, true)
        return natives.Citizen.Await(p)
    end
    return {
        query = function(sql, params) return call("query", sql, params) or {} end,
        update = function(sql, params) return call("update", sql, params) or 0 end,
        exec = function(sql) call("query", sql, nil) end,
        ready = function()
            local ok, ready = pcall(function() return natives.exports.oxmysql:isReady() end)
            return ok and ready == true
        end,
    }
end

return SqlExec
