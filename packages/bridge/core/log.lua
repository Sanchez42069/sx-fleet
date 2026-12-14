-- Konsollog med niveauer og præfiks pr. resource. Teksterne kommer fra locale-filerne (ADR-0026);
-- niveaunavnene (ERROR, WARN, INFO, DEBUG) er tekniske markører og oversættes ikke.

local Log = {}
Log.__index = Log

Log.levels = { error = 1, warn = 2, info = 3, debug = 4 }

local TAGS = {
    error = "^1ERROR^7",
    warn = "^3WARN^7",
    info = "^2INFO^7",
    debug = "^5DEBUG^7",
}

---@param opts { prefix: string, level: string?, sink: fun(line: string)? }
function Log.new(opts)
    local self = setmetatable({}, Log)
    self.prefix = opts.prefix
    self.sink = opts.sink or print
    self.level = Log.levels.info
    self:setLevel(opts.level)
    return self
end

---Sætter niveauet. Ukendte navne ignoreres og returnerer false.
function Log:setLevel(name)
    local value = name and Log.levels[name]
    if value then self.level = value end
    return value ~= nil
end

function Log:enabled(level)
    return Log.levels[level] <= self.level
end

function Log:write(level, text)
    if not self:enabled(level) then return end
    self.sink(("[%s] %s %s"):format(self.prefix, TAGS[level], tostring(text)))
end

function Log:error(text) self:write("error", text) end
function Log:warn(text) self:write("warn", text) end
function Log:info(text) self:write("info", text) end
function Log:debug(text) self:write("debug", text) end

return Log
