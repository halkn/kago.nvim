---@meta

local M = {}

---@return string[]
function M.get_available() end

---@return string[]
function M.get_installed() end

---@param languages string[]
function M.install(languages) end

---@param languages string[]?
---@param opts { summary: boolean }?
function M.update(languages, opts) end

return M
