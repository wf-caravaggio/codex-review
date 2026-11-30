-- Exercise real Telescope and key mappings; substitute only the Codex process boundary.
local root = assert(vim.env.CODEX_REVIEW_ROOT)
vim.opt.runtimepath:prepend(root)
local plugged = vim.fn.stdpath('data') .. '/plugged/'
vim.opt.runtimepath:append(vim.env.CODEX_REVIEW_TELESCOPE or plugged .. 'telescope.nvim')
vim.opt.runtimepath:append(vim.env.CODEX_REVIEW_PLENARY or plugged .. 'plenary.nvim')
assert(pcall(require, 'telescope'), 'UI tests require Telescope and Plenary runtime paths')
vim.o.columns, vim.o.lines = 150, 45
local state = require('telescope.actions.state')
local actions = require('telescope.actions')
local plugin = require('codex_review')
local storage, sourcepath = vim.fn.tempname(), vim.fn.tempname() .. ' source.lua'
local a = '11111111-1111-7111-8111-111111111111'
local b = '22222222-2222-7222-8222-222222222222'
local requests, sends, notes, pending = {}, {}, {}, nil
vim.notify = function(text) notes[#notes + 1] = text end
local function key(text)
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(text, true, false, true), 'xt', false)
end
local function wait(predicate, message)
  assert(vim.wait(2000, predicate, 10), message)
end
local function search(text, expected)
  local buf = vim.api.nvim_get_current_buf()
  assert(vim.bo[buf].filetype == 'TelescopePrompt', 'picker did not open')
  local picker = state.get_current_picker(buf)
  picker:set_prompt(text)
  wait(function()
    local entry = state.get_selected_entry()
    return entry and entry.value.id == expected and picker.manager:num_results() == 1
  end, 'search did not narrow to the requested UUID')
  actions.select_default(buf)
end
vim.system = function(argv, opts, callback)
  if argv[2] == 'queue' then
    sends[#sends + 1], pending = argv, callback
    return
  end
  local input = vim.json.decode(opts.stdin)
  requests[#requests + 1] = input
  local data
  if input.action == 'list' then
    if not input.cursor then
      data = { data = { { id = a, name = 'same title', cwd = '/project/first' } }, nextCursor = 'page2' }
    else
      data = { data = { { id = a, name = 'same title', cwd = '/project/first' },
        { id = b, name = 'same title', cwd = '/project/second' } }, nextCursor = vim.NIL }
    end
  else data = { thread = { id = input.threadId, name = 'same title', cwd = '/project/second' } } end
  callback({ code = 0, stdout = vim.json.encode(data), stderr = '' })
end
plugin.setup({ storage_dir = storage })
vim.api.nvim_buf_set_name(0, sourcepath)
vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'first line', 'second line', 'third line', 'fourth line' })
local source = vim.api.nvim_get_current_buf()
assert(vim.fn.maparg(' a<CR>', 'n') == '', 'submit key leaked into ordinary source buffers')

-- All pages are searchable and duplicate names retain their actual UUID.
key(' as')
wait(function() return vim.bo.filetype == 'TelescopePrompt' end, 'conversation shortcut did not open Telescope')
assert(#requests == 2 and requests[2].cursor == 'page2', 'search omitted later pages')
local picker = state.get_current_picker(vim.api.nvim_get_current_buf())
wait(function() return picker.manager and picker.manager:num_results() == 2 end, 'page overlap was not deduplicated')
search('/project/second', b)
key('<Esc>')
vim.api.nvim_set_current_buf(source)

-- Actual visual mapping captures the selected range and starts editing the opinion.
key('ggVj ac')
local first = vim.api.nvim_get_current_buf()
local text = table.concat(vim.api.nvim_buf_get_lines(first, 0, -1, false), '\n')
assert(text:find('Selected lines: 1-2', 1, true), 'visual mapping lost the selection')
assert(vim.b.codex_review_thread_id == b, 'picker selected the wrong same-name task')
local row = vim.api.nvim_win_get_cursor(0)[1]
assert(vim.api.nvim_buf_get_lines(first, row - 2, row - 1, false)[1] == 'Feedback:', 'cursor did not enter the opinion field')
assert(vim.wo.winbar:find(b:sub(1, 8), 1, true), 'feedback does not display its fixed target')
key('<Esc>')
vim.api.nvim_buf_set_lines(first, row - 1, row, false, { 'Please check these two lines.' })
key(' a<CR>')
assert(#sends == 1 and sends[1][4] == b, 'feedback shortcut did not submit to the pinned UUID')
assert(not vim.bo[first].modifiable)
pending({ code = 0, stdout = 'queued', stderr = '' })
wait(function() return vim.wo.winbar:find('sent', 1, true) ~= nil end, 'title did not show sent state')
local original = vim.api.nvim_buf_get_lines(first, 0, -1, false)

-- Source windows lose the feedback title. A new question opens a fresh round.
vim.api.nvim_set_current_buf(source)
assert(not vim.wo.winbar:find('Codex |', 1, true), 'feedback title remained on a source window')
vim.api.nvim_win_set_cursor(0, { 3, 0 })
key(' ac')
local second = vim.api.nvim_get_current_buf()
assert(first ~= second and vim.api.nvim_buf_get_name(second):find('-0002.md', 1, true))
assert(table.concat(vim.api.nvim_buf_get_lines(second, 0, -1, false), '\n'):find('Selected lines: 3-3', 1, true))
key('<Esc>')
assert(vim.deep_equal(original, vim.api.nvim_buf_get_lines(first, 0, -1, false)))
key(' ah')
assert(vim.bo.filetype == 'TelescopePrompt')
local historybuf = vim.api.nvim_get_current_buf()
local history = state.get_current_picker(historybuf)
history:set_prompt('0001 sent')
wait(function() return history.manager and history.manager:num_results() == 1 end, 'history search failed')
actions.select_default(historybuf)
assert(vim.api.nvim_get_current_buf() == first and not vim.bo.modifiable)
key('<Esc> a<CR>')
assert(#sends == 1, 'history shortcut resent the previous round')

-- Cancellation leaves the target unchanged. Search supports UUID, too.
vim.api.nvim_set_current_buf(source)
key(' as')
wait(function() return vim.bo.filetype == 'TelescopePrompt' end, 'second picker missing')
actions.close(vim.api.nvim_get_current_buf())
key('<Esc> ao')
assert(vim.api.nvim_get_current_buf() == second and vim.b.codex_review_thread_id == b)
vim.api.nvim_set_current_buf(source)
key(' as')
wait(function() return vim.bo.filetype == 'TelescopePrompt' end, 'UUID picker missing')
search(a, a)
key('<Esc> ao')
assert(vim.b.codex_review_thread_id == a)

-- Reconfiguration removes only owned mappings and preserves a user override.
vim.api.nvim_set_current_buf(source)
vim.keymap.set('n', ' ao', '<cmd>let g:codex_user_override = 1<CR>', { desc = 'User override' })
plugin.setup({ storage_dir = storage, keymaps = { prefix = '<Space>z' } })
assert(vim.fn.maparg(' as', 'n') == '' and vim.fn.maparg(' zs', 'n') ~= '')
assert(vim.fn.maparg(' ao', 'n', false, true).desc == 'User override')
plugin.setup({ storage_dir = storage, keymaps = false })
assert(vim.fn.maparg(' zs', 'n') == '' and vim.fn.maparg(' ao', 'n') ~= '')
vim.fn.delete(storage, 'rf')
print('PASS: real Telescope search across pages, UUID routing, visual/current-line shortcuts, editing position, submit, history, cancellation, target display, mapping ownership')
vim.cmd('qa!')
