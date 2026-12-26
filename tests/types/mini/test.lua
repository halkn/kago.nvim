---@meta

---@param name string
---@param body fun()
function describe(name, body) end

---@param name string
---@param body fun()
function it(name, body) end

---@param body fun()
function before_each(body) end

---@param body fun()
function after_each(body) end

local M = { expect = {} }

---@param left any
---@param right any
---@param opts? { fail_reason?: string }
function M.expect.equality(left, right, opts) end

---@param msg? string
function M.skip(msg) end

function M.setup() end

---@param file string
function M.run_file(file) end

return M
