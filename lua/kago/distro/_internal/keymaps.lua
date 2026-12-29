-- Mappings that need logic, another feature or a test. Plain preferences stay in the user's config.
local M = {}

local function accept_completion_or_jump()
  if vim.fn.pumvisible() == 1 then
    return vim.fn.complete_info({ 'selected' }).selected == -1 and '<C-n><C-y>' or '<C-y>'
  end
  if vim.snippet.active({ direction = 1 }) then
    return '<Cmd>lua vim.snippet.jump(1)<CR>'
  end
  return '<Tab>'
end

local function previous_completion_or_jump()
  if vim.fn.pumvisible() == 1 then
    return '<C-p>'
  end
  if vim.snippet.active({ direction = -1 }) then
    return '<Cmd>lua vim.snippet.jump(-1)<CR>'
  end
  return '<S-Tab>'
end

function M.setup()
  local map = vim.keymap.set

  -- Emacs-style motions in insert mode. <C-\><C-o> keeps `.` to the text typed after
  -- the motion (ins-repeat replays cursor keys) without <C-o>'s end-of-line shift.
  map('i', '<C-b>', '<C-\\><C-o><Left>')
  map('i', '<C-f>', '<C-\\><C-o><Right>')
  map('i', '<C-e>', function()
    return vim.fn.pumvisible() == 1 and '<C-e>' or '<C-\\><C-o><End>'
  end, { expr = true })

  -- Nothing is preselected ("noselect" in 'completeopt'), so <Tab> picks the first
  -- item itself. Mapping <Tab> replaces the default one that jumps through an
  -- active snippet, which is kept here as the fallback.
  map('i', '<Tab>', accept_completion_or_jump, {
    expr = true,
    desc = 'Accept completion or jump in snippet',
  })
  map('i', '<S-Tab>', previous_completion_or_jump, {
    expr = true,
    desc = 'Previous completion or jump back in snippet',
  })

  map('n', '<Tab>', '<C-w>w')
  map('n', '<S-Tab>', '<C-w>W')

  map('n', '<Leader>c', 'gcc', { remap = true })
  -- Not 'v', which would also catch text typed over a snippet placeholder.
  map({ 'x', 'o' }, '<Leader>c', 'gc', { remap = true })

  map('n', '<C-e>', vim.diagnostic.open_float)
  map('n', '<LocalLeader>d', vim.diagnostic.setqflist)
end

return M
