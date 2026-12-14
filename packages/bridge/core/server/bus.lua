-- Intern bus mellem moduler i samme resource (kanal "bus", ADR-0031, interfaces/events/internal.lua).
-- En lokal Lua-funktion, ikke FiveM-events, så den kan ikke nås udefra. Hændelser udsendes, når ændringen er
-- gemt. Handlere må ikke ændre payloaden og må ikke yield'e. En fejl i én handler stopper ikke de andre.

local Bus = {}

-- opts.onError(name, err)
---@param opts table?
function Bus.new(opts)
    opts = opts or {}
    local handlers = {}
    local bus = {}

    ---@param name string fx "vehicle.removed"
    ---@param fn fun(data: table)
    function bus.on(name, fn)
        handlers[name] = handlers[name] or {}
        table.insert(handlers[name], fn)
    end

    ---@param name string
    ---@param data table
    function bus.emit(name, data)
        for _, fn in ipairs(handlers[name] or {}) do
            local ok, err = pcall(fn, data)
            if not ok and opts.onError then pcall(opts.onError, name, err) end
        end
    end

    return bus
end

return Bus
