local M = {}

---@param state kago.explorer.State
---@param on_error fun(err: string?)
---@return kago.explorer.Entry[]
function M.collect(state, on_error)
  local entries = {
    { path = state.root, name = state.root, dir = true, link = false, depth = 0 },
  }
  local search = state.filter
  local filtering = search and search.query ~= ''
  ---@param path string
  ---@param depth integer
  local function scan(path, depth)
    ---@type kago.explorer.Node[]
    local children = {}
    if search and filtering then
      children = search.children[path] or {}
    else
      for name, kind, err in vim.fs.dir(path, { err = true, plain = true }) do
        ---@cast err string?
        if err then
          on_error(err)
          return
        end
        if state.hidden or name:sub(1, 1) ~= '.' then
          children[#children + 1] = {
            path = vim.fs.joinpath(path, name),
            name = name,
            dir = kind == 'directory',
            link = kind == 'link',
          }
        end
      end
    end
    table.sort(children, function(a, b)
      if a.dir ~= b.dir then
        return a.dir
      end
      return a.name < b.name
    end)
    for _, child in ipairs(children) do
      entries[#entries + 1] = {
        path = child.path,
        name = child.name,
        dir = child.dir,
        link = child.link,
        depth = depth,
      }
      if child.dir and (filtering or state.expanded[child.path]) then
        scan(child.path, depth + 1)
      end
    end
  end
  scan(state.root, 1)
  return entries
end

return M
