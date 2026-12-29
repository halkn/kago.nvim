---@meta

local M = {}

---@param opts table?
function M.setup(opts) end

---@param direction 'first'|'last'|'next'|'prev'
function M.nav_hunk(direction) end

function M.stage_hunk() end

function M.reset_hunk() end

function M.preview_hunk() end

return M
