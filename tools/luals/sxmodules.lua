---@meta
-- SX-modulindlæseren (packages/bridge/core/bootstrap.lua, ADR-0044). Kun til LuaLS-typetjek.

---@class SxModules
---@field define fun(name: string, fn: fun(require: fun(name: string): any, ...): any)
---@field require fun(name: string): any
---@field has fun(name: string): boolean
SxModules = {}
