-- Standardiserede svar og fejlobjekter (SxResult/SxError, ADR-0030). Kategori og retryable kommer fra
-- fejlkataloget, så modtageren ikke behøver kataloget.

local Errors = require("packages.bridge.interfaces.errors")

local Result = {}

---@return SxResult
function Result.ok(data, source)
    return { ok = true, data = data, source = source }
end

---@param code string kode fra interfaces/errors.lua
---@param opts { message: string?, details: table?, source: string? }?
---@return SxResult
function Result.fail(code, opts)
    local def = Errors[code] or Errors.internal
    if not Errors[code] then code = "internal" end
    opts = opts or {}
    return {
        ok = false,
        source = opts.source,
        err = { code = code, category = def.category, retryable = def.retryable, message = opts.message,
            source = opts.source, details = opts.details },
    }
end

return Result
