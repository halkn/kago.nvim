local M = {}
local git = require('kago.explorer.git')

-- Until the git status arrives, nothing is known to be ignored. Below a root that is ignored itself,
-- everything is, and leaving it out would only show an empty tree.
---@param state kago.explorer.State
---@param path string
---@return boolean
function M.excluded(state, path)
  return not state.ignored
    and state.git_status ~= nil
    and git.ignored(state.git_status, path)
    and not git.ignored(state.git_status, state.root)
end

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
        local child = vim.fs.joinpath(path, name)
        if (state.hidden or name:sub(1, 1) ~= '.') and not M.excluded(state, child) then
          children[#children + 1] = {
            path = child,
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
