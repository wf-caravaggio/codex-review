local M = {}
local owned = {}
local prefix

local function map(mode, lhs, rhs, desc, buf, expr)
  local target = buf or 0
  local existing = vim.api.nvim_buf_call(target, function() return vim.fn.maparg(lhs, mode, false, true) end)
  if next(existing) and not (existing.desc or ''):find('Codex Review: ', 1, true) then
    vim.notify('Codex Review: keeping existing mapping ' .. lhs, vim.log.levels.WARN)
    return
  end
  local opts = { silent = true, desc = 'Codex Review: ' .. desc, expr = expr }
  if buf then opts.buffer = buf end
  vim.keymap.set(mode, lhs, rhs, opts)
  owned[#owned + 1] = { mode = mode, lhs = lhs, buf = buf, desc = opts.desc }
end

function M.feedback(buf)
  if not prefix then return end
  map('n', '<CR>', function()
    if vim.w.codex_review_return_win then return '<Cmd>CodexReviewSubmit<CR>' end
    return '<CR>'
  end, 'Submit this round', buf, true)
  map('n', 'q', '<cmd>CodexReviewClose<CR>', 'Close feedback (draft kept)', buf)
end

function M.setup(config)
  for _, item in ipairs(owned) do
    if not item.buf or vim.api.nvim_buf_is_valid(item.buf) then
      local existing = vim.api.nvim_buf_call(item.buf or 0, function()
        return vim.fn.maparg(item.lhs, item.mode, false, true)
      end)
      if existing.desc == item.desc then
        pcall(vim.keymap.del, item.mode, item.lhs, item.buf and { buffer = item.buf } or {})
      end
    end
  end
  owned, prefix = {}, nil
  if config == false then return end
  prefix = type(config) == 'table' and config.prefix or '<Space>a'
  map('n', prefix .. 's', '<cmd>CodexReviewSelect<CR>', 'Search conversations')
  map('n', prefix .. 'a', '<cmd>CodexReviewComment<CR>', 'Comment on current line')
  map('x', prefix .. 'a', ":<C-u>'<,'>CodexReviewComment<CR>", 'Comment on selected code')
  map('n', prefix .. 'o', '<cmd>CodexReviewToggle<CR>', 'Toggle feedback')
  map('n', prefix .. 'h', '<cmd>CodexReviewHistory<CR>', 'Browse feedback history')
  map('n', prefix .. 'i', '<cmd>CodexReviewStatus<CR>', 'Show target and status')
  map('n', prefix .. '?', '<cmd>CodexReviewMenu<CR>', 'More actions')
  local ok, wk = pcall(require, 'which-key')
  if ok and type(wk.add) == 'function' then
    wk.add({ { prefix, group = 'Codex' }, { prefix, group = 'Codex', mode = 'x' } })
  end
end

return M
