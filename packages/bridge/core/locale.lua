-- Locale-loader (ADR-0026). Formatet følger ox_lib: locales/<sprog>.json med flade nøgler og tekstværdier.
-- `${nøgle}` indsætter en anden tekst fra samme fil. `{navn}` indsætter en parameter fra kaldet.
-- Mangler en nøgle i det valgte sprog, bruges referencesproget. Mangler den også dér, vises selve nøglen,
-- så fejlen stadig kan genkendes i loggen.

local Locale = {}
Locale.__index = Locale

local function loadStrings(read, decode, lang)
    if type(lang) ~= "string" or not lang:match("^[%a_%-]+$") then return nil, "invalid" end
    local text = read(lang)
    if not text then return nil, "missing" end
    local ok, data = pcall(decode, text)
    if not ok or type(data) ~= "table" then return nil, "invalid" end
    local out = {}
    for key, value in pairs(data) do
        if type(key) == "string" and type(value) == "string" then out[key] = value end
    end
    return out
end

---@class SxLocaleOptions
---@field read fun(lang: string): string?  læser locales/<sprog>.json, nil hvis filen mangler
---@field decode fun(text: string): any     json.decode
---@field lang string?                      ønsket sprog (fra config)
---@field reference string                  referencesproget

---@param opts SxLocaleOptions
---@return table locale, string? problem "missing"/"invalid" når det valgte sprog ikke kunne bruges
function Locale.new(opts)
    local self = setmetatable({ lang = opts.reference, reference = opts.reference }, Locale)
    self.fallback = loadStrings(opts.read, opts.decode, opts.reference) or {}
    self.strings = self.fallback
    local problem
    local wanted = opts.lang or opts.reference
    if wanted ~= opts.reference then
        local strings, err = loadStrings(opts.read, opts.decode, wanted)
        if strings then
            self.strings, self.lang = strings, wanted
        else
            problem = err
        end
    end
    if next(self.fallback) == nil and self.strings == self.fallback then problem = problem or "missing" end
    return self, problem
end

function Locale:raw(key)
    return self.strings[key] or self.fallback[key]
end

---Oversætter `key` og indsætter `${nøgle}`-referencer og `{navn}`-parametre.
---@param key string
---@param params table?
function Locale:t(key, params)
    local text = self:raw(key)
    if not text then return key end
    text = text:gsub("%${([^}]+)}", function(ref) return self:raw(ref) or ref end)
    if params then
        text = text:gsub("{([%w_]+)}", function(name)
            local value = params[name]
            if value == nil then return nil end
            return tostring(value)
        end)
    end
    return text
end

return Locale
