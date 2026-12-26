-- Runs every spec in its own Neovim: some replace vim.system or compare global state.
local target = arg[1] or 'tests'
local files = { target }
if vim.fn.isdirectory(target) == 0 then
  assert(vim.fn.filereadable(target) == 1, 'Test file does not exist: ' .. target)
  assert(target:match('_spec%.lua$'), 'Expected a *_spec.lua test file')
else
  files = vim.fn.glob(target .. '/**/*_spec.lua', false, true)
  assert(#files > 0, 'No specs found: ' .. target)
end

local failed = {}
for _, file in ipairs(files) do
  local result = vim
    .system({
      vim.v.progpath,
      '--headless',
      '-n',
      '-i',
      'NONE',
      '-u',
      'tests/minimal_init.lua',
      '-c',
      'luafile tests/run_file.lua',
    }, { env = { KAGO_TEST_FILE = file }, text = true, timeout = 60000 })
    :wait()
  io.stdout:write(result.stdout or '', result.stderr or '', '\n')
  io.stdout:flush()
  -- A crash is reported through the signal, with an exit code of 0.
  if result.code ~= 0 or result.signal ~= 0 then
    failed[#failed + 1] = ('%s (exit %d, signal %d)'):format(file, result.code, result.signal)
  end
end

if #failed > 0 then
  error('Failed specs:\n  ' .. table.concat(failed, '\n  '), 0)
end
