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
local c = '33333333-3333-7333-8333-333333333333'
local d = '44444444-4444-7444-8444-444444444444'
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
      data = { data = { { id = a, name = 'same title', cwd = '/project/first', status = { type = 'idle' } } }, nextCursor = 'page2' }
    else
      data = { data = { { id = a, name = 'same title', cwd = '/project/first' },
        { id = b, name = 'same title', cwd = '/project/second', status = { type = 'active' } },
        { id = c, name = 'Alpha', cwd = '/project/third', status = { type = 'notLoaded' } },
        { id = d, name = 'Zulu', cwd = '/project/zero', status = { type = 'idle' } } }, nextCursor = vim.NIL }
    end
  else data = { thread = { id = input.threadId, name = 'same title', cwd = '/project/second' } } end
  callback({ code = 0, stdout = vim.json.encode(data), stderr = '' })
end
plugin.setup({ storage_dir = storage })
vim.api.nvim_buf_set_name(0, sourcepath)
vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'first line', 'second line', 'third line', 'fourth line' })
local source = vim.api.nvim_get_current_buf()
local source_win, source_tab = vim.api.nvim_get_current_win(), vim.api.nvim_get_current_tabpage()
local source_width, source_height = vim.api.nvim_win_get_width(source_win), vim.api.nvim_win_get_height(source_win)
assert(vim.fn.maparg('<CR>', 'n') == '', 'submit key leaked into ordinary source buffers')
for _, mode in ipairs({ 'n', 'x' }) do
  assert(vim.fn.maparg(' aa', mode) ~= '', 'comment shortcut aa is missing')
  assert(vim.fn.maparg(' ac', mode) == '', 'obsolete comment shortcut ac is still mapped')
end

-- All pages are searchable and duplicate names retain their actual UUID.
key('ggVj aa')
wait(function() return vim.bo.filetype == 'TelescopePrompt' end, 'unbound comment did not open conversation selection')
assert(#requests == 2 and requests[2].cursor == 'page2', 'search omitted later pages')
local picker = state.get_current_picker(vim.api.nvim_get_current_buf())
local function ordered(expected, label)
  wait(function()
    if not picker.manager or picker.manager:num_results() ~= #expected then return false end
    for index, id in ipairs(expected) do
      if picker.manager:get_entry(index).value.id ~= id then return false end
    end
    return true
  end, 'wrong conversation order: ' .. label)
  assert(picker.prompt_title:find(label, 1, true), 'sort mode missing from title')
end
ordered({ a, b, c, d }, 'Recent: newest first')
key('<C-r>'); ordered({ d, c, b, a }, 'Recent: oldest first')
key('<C-s>'); ordered({ c, a, b, d }, 'Name: A-Z')
key('<C-r>'); ordered({ d, a, b, c }, 'Name: Z-A')
key('<C-s>'); ordered({ a, b, c, d }, 'Directory: A-Z')
key('<C-r>'); ordered({ d, c, b, a }, 'Directory: Z-A')
key('<C-s>'); ordered({ b, a, d, c }, 'Status: A-Z')
key('<C-r>'); ordered({ c, a, d, b }, 'Status: Z-A')
-- Filtering must not restore fuzzy-score order; sort changes retain the query.
picker:set_prompt('same title')
ordered({ a, b }, 'Status: Z-A')
key('<C-r>'); ordered({ b, a }, 'Status: A-Z')
assert(picker:_get_prompt() == 'same title', 'sort change erased the search input')
key('<C-s>'); ordered({ a, b }, 'Recent: newest first')
picker:set_prompt('')
ordered({ a, b, c, d }, 'Recent: newest first')
key('<C-s>'); ordered({ c, a, b, d }, 'Name: A-Z')
search('/project/second', b)
key('<Esc>')

-- Selecting a conversation automatically resumes the original visual comment.
local first = vim.api.nvim_get_current_buf()
assert(vim.api.nvim_win_get_config(0).relative == 'editor', 'feedback did not open in a floating window')
assert(vim.api.nvim_get_current_tabpage() == source_tab and #vim.api.nvim_list_tabpages() == 1,
  'opening feedback created a tab')
assert(#vim.api.nvim_tabpage_list_wins(source_tab) == 2, 'expected a source window and a feedback float')
assert(vim.api.nvim_win_get_width(source_win) == source_width
  and vim.api.nvim_win_get_height(source_win) == source_height, 'feedback changed the source layout')
local text = table.concat(vim.api.nvim_buf_get_lines(first, 0, -1, false), '\n')
assert(text:find('Selected lines: 1-2', 1, true), 'visual mapping lost the selection')
assert(vim.b.codex_review_thread_id == b, 'picker selected the wrong same-name task')
local row = vim.api.nvim_win_get_cursor(0)[1]
assert(vim.api.nvim_buf_get_lines(first, row - 2, row - 1, false)[1] == 'Feedback:', 'cursor did not enter the opinion field')
assert(vim.wo.winbar:find(b:sub(1, 8), 1, true), 'feedback does not display its fixed target')
key('<Esc>')
vim.api.nvim_buf_set_lines(first, row - 1, row, false, { 'Please check these two lines.' })
local first_path = vim.api.nvim_buf_get_name(first)
key('q')
assert(vim.api.nvim_get_current_win() == source_win and vim.api.nvim_get_current_buf() == source,
  'closing feedback did not return to the original source window')
assert(vim.api.nvim_win_get_width(source_win) == source_width, 'closing feedback changed the source width')
assert(table.concat(vim.fn.readfile(first_path), '\n'):find('Please check these two lines.', 1, true))
assert(not vim.bo[first].modified and #sends == 0, 'closing required a save or sent feedback')
key(' ao')
assert(vim.api.nvim_get_current_buf() == first, 'toggle did not restore the same draft')
key(' ao')
assert(vim.api.nvim_get_current_win() == source_win, 'toggle did not close feedback')
key(' ao')
assert(vim.api.nvim_get_current_buf() == first and #vim.api.nvim_list_tabpages() == 1
  and #vim.api.nvim_tabpage_list_wins(source_tab) == 2, 'toggle did not restore a single feedback float')
vim.api.nvim_win_set_cursor(0, { row, 0 })
key('A Addendum<Esc>')
wait(function() return table.concat(vim.fn.readfile(first_path), '\n'):find('Addendum', 1, true) ~= nil end,
  'editing did not automatically save the draft')
local feedback_win = vim.api.nvim_get_current_win()
local line_count = vim.api.nvim_buf_line_count(first)
key('A<CR>another line<Esc>')
assert(vim.api.nvim_buf_line_count(first) == line_count + 1 and #sends == 0, 'insert-mode Enter did not just add a line')
vim.api.nvim_set_current_win(source_win)
vim.api.nvim_win_set_buf(source_win, first)
key('gg<CR>')
assert(vim.api.nvim_win_get_cursor(source_win)[1] == 2 and #sends == 0, 'Enter submitted outside the feedback float')
vim.api.nvim_win_set_buf(source_win, source)
vim.api.nvim_set_current_win(feedback_win)
assert(vim.fn.maparg(' a<CR>', 'n') == '', 'old prefixed submit mapping is still active')
key('<CR>')
assert(#sends == 1 and sends[1][4] == b, 'feedback shortcut did not submit to the pinned UUID')
assert(not vim.bo[first].modifiable)
assert(vim.api.nvim_get_current_win() == feedback_win, 'feedback closed before the receipt arrived')
pending({ code = 1, stdout = '', stderr = 'test rejection' })
wait(function() return vim.bo[first].modifiable end, 'failed round did not become editable')
assert(vim.api.nvim_get_current_win() == feedback_win, 'failed submission closed the feedback window')
key('<CR>')
assert(#sends == 2 and sends[2][4] == b, 'retry did not use the pinned UUID')
pending({ code = 0, stdout = 'queued', stderr = '' })
wait(function() return not vim.api.nvim_win_is_valid(feedback_win) end, 'successful submission did not close the feedback window')
assert(vim.api.nvim_get_current_win() == source_win, 'submission did not return to the source window')
local original = vim.api.nvim_buf_get_lines(first, 0, -1, false)
plugin.open()
assert(vim.api.nvim_win_get_config(0).relative == 'editor'
  and vim.api.nvim_buf_get_name(0):find('-0002.md', 1, true), 'next round did not open a feedback window')

-- Source windows lose the feedback title. A new question opens a fresh round.
vim.api.nvim_set_current_buf(source)
assert(not vim.wo.winbar:find('Codex |', 1, true), 'feedback title remained on a source window: ' .. vim.inspect({
  bar = vim.wo.winbar, previous = vim.w.codex_review_winbar, win = vim.api.nvim_get_current_win(), source_win = source_win,
}))
vim.api.nvim_win_set_cursor(0, { 3, 0 })
key(' aa')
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
key('<Esc><CR>')
assert(#sends == 2, 'history shortcut resent the previous round')

-- Cancellation leaves the target unchanged. Search supports UUID, too.
vim.api.nvim_set_current_buf(source)
key(' as')
wait(function() return vim.bo.filetype == 'TelescopePrompt' end, 'second picker missing')
assert(state.get_current_picker(vim.api.nvim_get_current_buf()).prompt_title:find('Name: A-Z', 1, true), 'sort preference was not remembered')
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
