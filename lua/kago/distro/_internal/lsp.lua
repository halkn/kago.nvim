local M = {}

-- One file each in distro/lsp/.
M.servers = {
  'pyright',
  'ruff',
  'emmylua_ls',
  'shuck',
  'rumdl',
  'ryl',
  'gopls',
  'mise',
}

---@class kago.distro.lsp.Config: vim.lsp.Config
---@field format_code_actions? string[] code action kinds applied, in order, before formatting

local function apply_code_action(client, bufnr, kind)
  -- codeAction requires `context`, which make_range_params() does not return.
  local params = vim.lsp.util.make_range_params(0, client.offset_encoding) --[[@as lsp.CodeActionParams]]
  params.context = { diagnostics = {}, only = { kind } }

  local response, err = client:request_sync('textDocument/codeAction', params, 1000, bufnr)
  local failure = err or (response and response.err and response.err.message)
  if failure then
    vim.notify(('[%s] %s: %s'):format(client.name, kind, failure), vim.log.levels.WARN)
    return
  end

  local action = response and response.result and response.result[1]
  if not action then
    return
  end
  if not action.edit and not action.command and client:supports_method('codeAction/resolve') then
    local resolved = client:request_sync('codeAction/resolve', action, 1000, bufnr)
    action = resolved and resolved.result or action
  end
  if action.edit then
    vim.lsp.util.apply_workspace_edit(action.edit, client.offset_encoding)
  end
  if action.command then
    -- Client:exec_cmd() is async, which would let the write finish before the
    -- command applies, so the request stays synchronous here.
    local command = type(action.command) == 'table' and action.command or action
    client:request_sync('workspace/executeCommand', {
      command = command.command,
      arguments = command.arguments,
    }, 1000, bufnr)
  end
end

local function format_buffer()
  local bufnr = vim.api.nvim_get_current_buf()
  for _, client in
    ipairs(vim.lsp.get_clients({ bufnr = bufnr, method = 'textDocument/codeAction' }))
  do
    local config = client.config --[[@as kago.distro.lsp.Config]]
    for _, kind in ipairs(config.format_code_actions or {}) do
      apply_code_action(client, bufnr, kind)
    end
  end
  vim.lsp.buf.format({ bufnr = bufnr, timeout_ms = 1000 })
end

---@param bufnr integer
---@param method vim.lsp.protocol.Method.ClientToServer
---@param leaving integer? id of a client to leave out
---@return boolean
local function is_supported(bufnr, method, leaving)
  for _, client in ipairs(vim.lsp.get_clients({ bufnr = bufnr, method = method })) do
    if client.id ~= leaving then
      return true
    end
  end
  return false
end

local keymaps = {
  { 'textDocument/definition', 'n', 'gd', vim.lsp.buf.definition },
  { 'textDocument/declaration', 'n', 'gD', vim.lsp.buf.declaration },
  { 'textDocument/rename', 'n', '<F2>', vim.lsp.buf.rename },
  { 'textDocument/signatureHelp', 'i', '<C-k>', vim.lsp.buf.signature_help },
  { 'textDocument/documentSymbol', 'n', '<LocalLeader>s', vim.lsp.buf.document_symbol },
  { 'workspace/symbol', 'n', '<LocalLeader>S', vim.lsp.buf.workspace_symbol },
  { 'textDocument/codeAction', 'n', '<LocalLeader>c', vim.lsp.buf.code_action },
  { 'textDocument/formatting', 'n', '<LocalLeader>f', format_buffer },
}

local function setup_keymaps(client, bufnr)
  local bufopts = { silent = true, buffer = bufnr }
  for _, map in ipairs(keymaps) do
    local method, mode, lhs, rhs = unpack(map)
    if client:supports_method(method) then
      vim.keymap.set(mode, lhs, rhs, bufopts)
    end
  end
end

-- LSP items replace the buffer words of 'autocomplete' (options.lua)
-- from the first letter. autotrigger fires only on the server's trigger
-- characters and never while the 'autocomplete' menu is open, so the identifier
-- characters are added and 'autocomplete' is turned off for the buffer.
-- The trigger characters change here rather than in on_init: a shared on_init
-- would be replaced by the servers that define their own, and enable() below
-- reads them right after.
-- Markdown keeps the buffer words: prose is written from the words already in
-- the file, and rumdl completes only fence languages and links, on its own
-- trigger characters.
local identifier_chars =
  vim.split('abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_', '')

local function setup_completion(client, bufnr)
  local provider = client.server_capabilities.completionProvider
  if not provider then
    return
  end
  if vim.bo[bufnr].filetype ~= 'markdown' then
    provider.triggerCharacters =
      vim.list.unique(vim.list_extend(provider.triggerCharacters or {}, identifier_chars))
    vim.bo[bufnr].autocomplete = false
  end
  vim.lsp.completion.enable(true, client.id, bufnr, { autotrigger = true })
end

local function on_attach(ev)
  local client = vim.lsp.get_client_by_id(ev.data.client_id)
  if client == nil then
    return
  end
  setup_keymaps(client, ev.buf)
  setup_completion(client, ev.buf)
end

local function on_detach(ev)
  -- LspDetach also fires while the buffer is being wiped, when the
  -- buffer-scoped APIs below would throw.
  if not vim.api.nvim_buf_is_valid(ev.buf) then
    return
  end
  -- The client is still attached while LspDetach runs.
  local leaving = ev.data.client_id
  if not is_supported(ev.buf, 'textDocument/completion', leaving) then
    vim.bo[ev.buf].autocomplete = vim.go.autocomplete
  end
  if not is_supported(ev.buf, 'textDocument/documentHighlight', leaving) then
    vim.lsp.util.buf_clear_references(ev.buf)
  end
end

function M.setup()
  local group = vim.api.nvim_create_augroup('kago_distro_lsp', { clear = true })
  vim.api.nvim_create_autocmd('LspAttach', { group = group, callback = on_attach })
  vim.api.nvim_create_autocmd('LspDetach', { group = group, callback = on_detach })

  -- These ask for a capable client when they fire. Registered per buffer on attach, they would
  -- outlive the one client that supports them, and running setup() again would drop them.
  vim.api.nvim_create_autocmd('BufWritePre', {
    group = group,
    desc = 'LSP format on save',
    callback = function(ev)
      if is_supported(ev.buf, 'textDocument/formatting') then
        format_buffer()
      end
    end,
  })
  vim.api.nvim_create_autocmd({ 'CursorHold', 'CursorHoldI' }, {
    group = group,
    desc = 'LSP document highlight',
    callback = function(ev)
      if is_supported(ev.buf, 'textDocument/documentHighlight') then
        vim.lsp.buf.document_highlight()
      end
    end,
  })
  vim.api.nvim_create_autocmd({ 'CursorMoved', 'CursorMovedI' }, {
    group = group,
    desc = 'LSP clear references',
    callback = function(ev)
      vim.lsp.util.buf_clear_references(ev.buf)
    end,
  })

  -- Enabled once for every buffer: both only request from clients that support
  -- the method, so no capability check per attach is needed.
  vim.lsp.inlay_hint.enable(true)
  vim.lsp.codelens.enable(true)

  vim.lsp.enable(M.servers)
end

return M
