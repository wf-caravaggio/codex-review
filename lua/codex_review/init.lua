local M = {}
local options, drafts, documents = {}, {}, {}
local selected_thread
local selection_version = 0
local root = debug.getinfo(1, 'S').source:sub(2):match('^(.*)/lua/codex_review/init.lua$')

local function notify(text, level)
  vim.notify(text, level or vim.log.levels.INFO, { title = 'Codex Review' })
end
local function socket_path()
  return options.socket or vim.fn.expand('~/.codex/app-server-control/app-server-control.sock')
end
local function valid_uuid(id)
  return type(id) == 'string' and id:match('^%x%x%x%x%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%x%x%x%x%x%x%x%x$') ~= nil
end
local function run(argv, settings, callback)
  local ok, err = pcall(vim.system, argv, settings, vim.schedule_wrap(callback))
  if not ok then notify('Cannot start process: ' .. tostring(err), vim.log.levels.ERROR) end
  return ok
end
local function request(payload, callback)
  payload.socket = payload.socket or socket_path()
  run({ options.python or 'python3', root .. '/scripts/bridge.py' }, {
    stdin = vim.json.encode(payload), text = true, timeout = 20000,
  }, function(result)
    if result.code ~= 0 then notify(vim.trim(result.stderr or 'Interface request failed'), vim.log.levels.ERROR); return end
    local ok, data = pcall(vim.json.decode, result.stdout, { luanil = { object = true } })
    if not ok or type(data) ~= 'table' then notify('Invalid interface response', vim.log.levels.ERROR); return end
    callback(data)
  end)
end
local function label(thread)
  local name = type(thread.name) == 'string' and thread.name ~= '' and thread.name or thread.preview or '(unnamed)'
  return string.format('%s | %s | %s | %s', name, thread.cwd or '', (thread.status or {}).type or 'unknown', thread.id)
end
local function bind(thread)
  selected_thread = thread
  notify('Selected for this Neovim process: ' .. label(thread))
end
function M.select(on_selected)
  if type(on_selected) ~= 'function' then on_selected = nil end
  selection_version = selection_version + 1
  local version, socket = selection_version, socket_path()
  local choices, ids, cursors = {}, {}, {}
  local function page(cursor)
    request({ action = 'list', cursor = cursor, socket = socket }, function(data)
      if version ~= selection_version then return end
      for _, item in ipairs(data.data or {}) do
        if valid_uuid(item.id) and not ids[item.id] then
          choices[#choices + 1], ids[item.id] = item, true
        end
      end
      if data.nextCursor then
        if cursors[data.nextCursor] then notify('Repeated conversation cursor; search cancelled', vim.log.levels.ERROR); return end
        cursors[data.nextCursor] = true
        page(data.nextCursor)
        return
      end
      if #choices == 0 then notify('No saved Codex conversations found'); return end
      require('codex_review.picker').select(choices, {
        prompt = 'Codex conversations',
        format_item = label,
        sort_id = 'conversations',
        sorts = {
          { label = 'Recent', order = 'newest first', reverse_order = 'oldest first' },
          { label = 'Name', key = function(item)
            return (type(item.name) == 'string' and item.name ~= '' and item.name or item.preview or ''):lower()
          end },
          { label = 'Directory', key = function(item) return (item.cwd or ''):lower() end },
          { label = 'Status', key = function(item) return ((item.status or {}).type or 'unknown'):lower() end },
        },
      }, function(item)
        if version ~= selection_version or not item then return end
        bind(item)
        if on_selected then on_selected(item) end
      end)
    end)
  end
  page()
end
local function with_conversation(action)
  if selected_thread then action(selected_thread); return end
  local win, buf = vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf()
  M.select(function(thread)
    if not vim.api.nvim_win_is_valid(win) or vim.api.nvim_win_get_buf(win) ~= buf then
      notify('The original window changed; run the action again', vim.log.levels.WARN)
      return
    end
    vim.api.nvim_set_current_win(win)
    action(thread)
  end)
end
function M.bind(id)
  if not valid_uuid(id) then notify('A complete thread UUID is required', vim.log.levels.ERROR); return end
  selection_version = selection_version + 1
  local version = selection_version
  request({ action = 'read', threadId = id }, function(data)
    if version ~= selection_version then return end
    if not data.thread or data.thread.id ~= id then notify('Server returned a different thread UUID', vim.log.levels.ERROR); return end
    bind(data.thread)
  end)
end
function M.status()
  local buf = vim.api.nvim_get_current_buf()
  local draft = drafts[buf]
  local thread = draft and draft.thread or selected_thread
  if not thread then with_conversation(M.status); return end
  request({ action = 'read', threadId = thread.id, socket = draft and draft.socket }, function(data)
    if not data.thread or data.thread.id ~= thread.id then notify('Server returned a different thread UUID', vim.log.levels.ERROR); return end
    notify(label(data.thread) .. (draft and (' | round ' .. draft.round .. ' | ' ..
      (draft.sent and 'sent' or draft.sending and 'sending' or draft.delivery_unknown and 'delivery unknown' or 'draft')) or ''))
  end)
end

local function directory(socket)
  return (options.storage_dir or vim.fn.stdpath('data') .. '/codex-review') .. '/' .. vim.fn.sha256(socket):sub(1, 12)
end
local function save_draft(buf)
  local doc = drafts[buf]
  if not doc or not vim.api.nvim_buf_is_valid(buf) or not vim.bo[buf].modified then return true end
  if doc.sent or doc.sending or doc.delivery_unknown or doc.saving then return true end
  doc.saving = true
  local ok, err = pcall(vim.api.nvim_buf_call, buf, function() vim.cmd('silent noautocmd keepalt write') end)
  doc.saving = false
  if not ok then notify('Cannot automatically save feedback: ' .. tostring(err), vim.log.levels.ERROR) end
  return ok
end
local function freeze(doc, frozen)
  for buf, item in pairs(drafts) do
    if item == doc and vim.api.nvim_buf_is_valid(buf) then
      vim.bo[buf].readonly = frozen
      vim.bo[buf].modifiable = not frozen
      local name = doc.thread.name or doc.thread.preview or doc.thread.id
      local title = string.format('Codex | %s | %s | round %d | %s', vim.fn.strcharpart(name:gsub('[\r\n]', ' '), 0, 60),
        doc.thread.id:sub(1, 8), doc.round,
        doc.sent and 'sent' or doc.sending and 'sending' or doc.delivery_unknown and 'delivery unknown' or 'draft')
      for _, win in ipairs(vim.fn.win_findbuf(buf)) do
        if vim.w[win].codex_review_winbar == nil then
          local original = vim.wo[win].winbar
          -- Redisplaying a hidden buffer can restore its previous window-local title.
          if original:find('^Codex |') then original = doc.source_winbar or vim.go.winbar end
          vim.w[win].codex_review_winbar = original
        end
        vim.wo[win].winbar = title:gsub('%%', '%%%%')
      end
    end
  end
end
local function show(doc, created)
  local caller = vim.api.nvim_get_current_win()
  local previous = drafts[vim.api.nvim_get_current_buf()]
  local return_win = vim.w[caller].codex_review_return_win or caller
  doc.source_winbar = previous and previous.source_winbar or vim.wo.winbar
  if doc.source_winbar:find('^Codex |') then doc.source_winbar = vim.go.winbar end
  local ok, buf = pcall(function()
    local target = vim.fn.bufadd(doc.path)
    vim.fn.bufload(target)
    return target
  end)
  if not ok then notify('Cannot open feedback: ' .. tostring(buf), vim.log.levels.ERROR); return end
  local win
  for _, candidate in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if vim.w[candidate].codex_review_return_win then win = candidate; break end
  end
  if win and not save_draft(vim.api.nvim_win_get_buf(win)) then return end
  local opened, err = pcall(function()
    if win then
      vim.api.nvim_win_set_buf(win, buf)
      vim.api.nvim_set_current_win(win)
    else
      local columns, lines = vim.o.columns, vim.o.lines - vim.o.cmdheight
      local width = math.max(1, math.min(columns - 2, math.floor(columns * 0.8)))
      local height = math.max(1, math.min(lines - 2, math.floor(lines * 0.8)))
      win = vim.api.nvim_open_win(buf, true, {
        relative = 'editor',
        row = math.max(0, math.floor((lines - height - 2) / 2)),
        col = math.max(0, math.floor((columns - width - 2) / 2)),
        width = width,
        height = height,
        style = 'minimal',
        border = 'rounded',
      })
    end
  end)
  if not opened then notify('Cannot open feedback: ' .. tostring(err), vim.log.levels.ERROR); return end
  vim.w[win].codex_review_return_win = return_win
  drafts[buf] = doc
  vim.bo[buf].buftype, vim.bo[buf].bufhidden = '', 'hide'
  vim.bo[buf].buflisted = true
  vim.bo[buf].swapfile, vim.bo[buf].filetype = true, 'markdown'
  local initial = { 'Target thread: ' .. doc.thread.id, 'Feedback round: ' .. doc.round, '', 'Feedback:', '' }
  doc.empty_text = table.concat(initial, '\n')
  if created then vim.api.nvim_buf_set_lines(buf, 0, -1, false, initial) end
  vim.b[buf].codex_review_thread_id, vim.b[buf].codex_review_socket = doc.thread.id, doc.socket
  require('codex_review.keymaps').feedback(buf)
  freeze(doc, doc.sent or doc.sending or doc.delivery_unknown)
  return buf
end
local function open_feedback(thread, force_new)
  local socket = socket_path()
  local dir = directory(socket)
  local ok, err = pcall(vim.fn.mkdir, dir, 'p', 448)
  if not ok then notify('Cannot create feedback directory: ' .. tostring(err), vim.log.levels.ERROR); return end
  local rounds = {}
  for _, name in ipairs(vim.fn.readdir(dir)) do
    local number = name:match('^' .. vim.pesc('code-' .. thread.id .. '-') .. '(%d+)%.md$')
    if number then rounds[#rounds + 1] = { number = tonumber(number), path = dir .. '/' .. name } end
  end
  table.sort(rounds, function(a, b) return a.number > b.number end)
  if not force_new then
    for _, item in ipairs(rounds) do
      local doc = documents[item.path]
      if not (doc and doc.sent) and vim.fn.filereadable(item.path .. '.sent') == 0 then
        local initialize = not doc and vim.fn.getfsize(item.path) == 0
        doc = doc or { thread = vim.deepcopy(thread), socket = socket, path = item.path, round = item.number,
          delivery_unknown = vim.fn.filereadable(item.path .. '.pending') == 1 }
        documents[item.path] = doc
        return show(doc, initialize)
      end
    end
  end
  local number = rounds[1] and rounds[1].number + 1 or 1
  while true do
    local path = string.format('%s/code-%s-%04d.md', dir, thread.id, number)
    local fd, create_error, code = vim.uv.fs_open(path, 'wx', 384)
    if fd then
      vim.uv.fs_close(fd)
      local doc = { thread = vim.deepcopy(thread), socket = socket, path = path, round = number }
      documents[path] = doc
      return show(doc, true)
    end
    if code ~= 'EEXIST' then notify('Cannot create feedback file: ' .. tostring(create_error), vim.log.levels.ERROR); return end
    number = number + 1
  end
end
function M.open()
  with_conversation(function(thread)
    local buf = open_feedback(thread)
    if buf then notify('Feedback target: ' .. label(thread)) end
  end)
end
function M.close()
  local buf, win = vim.api.nvim_get_current_buf(), vim.api.nvim_get_current_win()
  local doc = drafts[buf]
  if not doc then return end
  if not save_draft(buf) then return end
  local return_win = vim.w[win].codex_review_return_win
  if #vim.api.nvim_list_wins() == 1 then vim.cmd('enew')
  else vim.api.nvim_win_close(win, false) end
  if return_win and vim.api.nvim_win_is_valid(return_win) then vim.api.nvim_set_current_win(return_win) end
end
function M.toggle()
  if drafts[vim.api.nvim_get_current_buf()] then M.close() else M.open() end
end
function M.new()
  with_conversation(function(thread) open_feedback(thread, true) end)
end
function M.history()
  local draft = drafts[vim.api.nvim_get_current_buf()]
  local thread, socket = draft and draft.thread or selected_thread, draft and draft.socket or socket_path()
  if not thread then with_conversation(M.history); return end
  local dir, items = directory(socket), {}
  if vim.fn.isdirectory(dir) == 0 then notify('No feedback history for this conversation'); return end
  for _, name in ipairs(vim.fn.readdir(dir)) do
    local round = name:match('^' .. vim.pesc('code-' .. thread.id .. '-') .. '(%d+)%.md$')
    if round then
      local path = dir .. '/' .. name
      items[#items + 1] = documents[path] or { thread = vim.deepcopy(thread), socket = socket, path = path,
        round = tonumber(round), sent = vim.fn.filereadable(path .. '.sent') == 1,
        delivery_unknown = vim.fn.filereadable(path .. '.pending') == 1 }
    end
  end
  table.sort(items, function(a, b) return a.round > b.round end)
  if #items == 0 then notify('No feedback history for this conversation'); return end
  require('codex_review.picker').select(items, {
    prompt = 'Codex feedback history: ' .. (thread.name or thread.id),
    format_item = function(doc)
      return string.format('Round %04d | %s | %s', doc.round,
        doc.sent and 'sent' or doc.sending and 'sending' or doc.delivery_unknown and 'delivery unknown' or 'draft', doc.path)
    end,
  }, function(doc)
    if doc then documents[doc.path] = doc; show(doc, false) end
  end)
end
function M.unbind()
  selection_version = selection_version + 1
  selected_thread = nil
  notify('Conversation selection cleared; existing feedback keeps its target')
end
function M.menu()
  local items = {
    { 'Search conversations', M.select }, { 'Open feedback', M.open }, { 'Browse feedback history', M.history },
    { 'Show target and status', M.status }, { 'Create a separate new round', M.new },
    { 'Recover or attach this feedback file', M.adopt }, { 'Clear conversation selection', M.unbind },
    { 'Retry current round ONLY after checking Codex did not receive it', function() M.submit({ bang = true }) end },
  }
  require('codex_review.picker').select(items, {
    prompt = 'Codex actions', format_item = function(item) return item[1] end,
  }, function(item) if item then item[2]() end end)
end
function M.adopt()
  local source = vim.api.nvim_get_current_buf()
  if drafts[source] then notify('This feedback is already attached'); return end
  local first = vim.api.nvim_buf_get_lines(source, 0, 1, false)[1] or ''
  local id = vim.b[source].codex_review_thread_id or first:match('^Target thread: (.+)$')
  if not valid_uuid(id) then notify('This buffer has no Codex feedback UUID', vim.log.levels.ERROR); return end
  local socket = vim.b[source].codex_review_socket or socket_path()
  if socket ~= socket_path() then notify('Feedback belongs to a different socket', vim.log.levels.ERROR); return end
  selection_version = selection_version + 1
  local version = selection_version
  request({ action = 'read', threadId = id, socket = socket }, function(data)
    if version ~= selection_version or not vim.api.nvim_buf_is_valid(source) then return end
    if not data.thread or data.thread.id ~= id then notify('Server returned a different thread UUID', vim.log.levels.ERROR); return end
    local name = vim.api.nvim_buf_get_name(source)
    local number = vim.fn.fnamemodify(name, ':t'):match('^' .. vim.pesc('code-' .. id .. '-') .. '(%d+)%.md$')
    if number and vim.fn.fnamemodify(name, ':h') == directory(socket) then
      local doc = documents[name] or { thread = vim.deepcopy(data.thread), socket = socket, path = name, round = tonumber(number),
        sent = vim.fn.filereadable(name .. '.sent') == 1, delivery_unknown = vim.fn.filereadable(name .. '.pending') == 1 }
      documents[name] = doc
      show(doc, false)
      selected_thread = data.thread
      notify('Feedback recovered from ' .. name)
      return
    end
    local text = vim.api.nvim_buf_get_lines(source, 0, -1, false)
    -- Import into a separate round; never overwrite either the old buffer or another feedback file.
    local buf = open_feedback(data.thread, true)
    if not buf then return end
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, text)
    selected_thread = data.thread
    save_draft(buf)
    notify('Feedback recovered into ' .. vim.api.nvim_buf_get_name(buf))
  end)
end
function M.comment(args)
  local source = vim.api.nvim_get_current_buf()
  local path = vim.api.nvim_buf_get_name(source)
  if path == '' then notify('Save or name the source buffer first', vim.log.levels.ERROR); return end
  local first, last = args.line1, args.line2
  local contents = vim.api.nvim_buf_get_lines(source, 0, -1, false)
  local padding = math.max(0, math.floor(options.context_lines or 5))
  local low, high = math.max(1, first - padding), math.min(#contents, last + padding)
  local reference = vim.fn.sha256(table.concat(contents, '\n') .. (vim.bo[source].endofline and '\n' or ''))
  local lines, fence = {}, '```'
  for line = low, high do
    lines[#lines + 1] = string.format('%s%6d | %s', line >= first and line <= last and '>' or ' ', line, contents[line])
    for run in contents[line]:gmatch('`+') do if #run >= #fence then fence = run .. '`' end end
  end
  local body = {
    'File: ' .. path, string.format('Selected lines: %d-%d', first, last),
    string.format('Context lines: %d-%d; > marks selected lines.', low, high),
    'Buffer text SHA-256 (UTF-8, LF): ' .. reference,
    'Unsaved buffer changes: ' .. (vim.bo[source].modified and 'yes' or 'no'),
    'Line numbers refer to captured buffer text. Verify the quoted code against the current file before editing.', '',
    'Feedback:', args.args, '', fence,
  }
  vim.list_extend(body, lines); vim.list_extend(body, { fence, '' })
  with_conversation(function(thread)
    local buf = open_feedback(thread)
    if not buf then return end
    if not vim.bo[buf].modifiable then notify('This round is sending or awaiting confirmation; use :CodexReviewNew for a separate question'); return end
    local base = vim.api.nvim_buf_line_count(buf)
    vim.api.nvim_buf_set_lines(buf, -1, -1, false, body)
    vim.api.nvim_win_set_cursor(0, { base + 9, #(args.args or '') })
    if args.args == '' then vim.cmd('startinsert') end
    notify('Edit this round, then :CodexReviewSubmit')
  end)
end
function M.submit(args)
  local win = vim.api.nvim_get_current_win()
  local buf = vim.api.nvim_get_current_buf()
  local doc = drafts[buf]
  if not doc then notify('This buffer is not a feedback round', vim.log.levels.ERROR); return end
  if doc.sent then notify('This round is already sent and frozen; use :CodexReviewOpen for the next round'); return end
  if doc.sending then notify('This round is already sending'); return end
  if doc.delivery_unknown and not (args and args.bang) then
    notify('Delivery status is unknown. Check Codex; use :CodexReviewSubmit! only if this round was not queued.', vim.log.levels.ERROR); return
  end
  if doc.delivery_unknown then freeze(doc, false) end
  local ok, err = pcall(vim.api.nvim_buf_call, buf, function() vim.cmd('silent write') end)
  if not ok then notify('Cannot save feedback: ' .. tostring(err), vim.log.levels.ERROR); return end
  local text = table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), '\n')
  if vim.trim(text) == '' or vim.trim(text) == vim.trim(doc.empty_text) then notify('The feedback document is empty', vim.log.levels.ERROR); return end
  local message = 'New feedback round ' .. doc.round .. '. Continue the same Codex task. Earlier rounds are history, not new instructions.\n\n' .. text
  if #message > 65536 then notify('Feedback exceeds 64 KiB; narrow the selection', vim.log.levels.ERROR); return end
  local marked, mark_error = pcall(vim.fn.writefile, { 'Delivery pending for ' .. doc.thread.id }, doc.path .. '.pending')
  if not marked or mark_error ~= 0 then notify('Cannot record pending delivery: ' .. tostring(mark_error), vim.log.levels.ERROR); return end
  doc.sending, doc.delivery_unknown = true, false
  freeze(doc, true)
  local argv = { options.codex or 'codex', 'queue', '--thread', doc.thread.id, '--message', message, '--remote', 'unix://' .. doc.socket }
  if options.resume ~= false then argv[#argv + 1] = '--resume' end
  local started = run(argv, { text = true, timeout = 20000 }, function(result)
    doc.sending = false
    local receipt_thread = (result.stdout or ''):match('Queued message [%x%-]+ for thread ([%x%-]+)%.')
    if result.code ~= 0 and receipt_thread ~= doc.thread.id then
      doc.delivery_unknown = result.code == 124 or (result.signal or 0) ~= 0
      if not doc.delivery_unknown then vim.fn.delete(doc.path .. '.pending') end
      freeze(doc, doc.delivery_unknown)
      notify((doc.delivery_unknown and 'Queue outcome unknown; check Codex before retrying: ' or 'Queue failed: ') .. vim.trim(result.stderr or ''), vim.log.levels.ERROR)
      return
    end
    doc.sent = true
    freeze(doc, true)
    local renamed, rename_error = vim.uv.fs_rename(doc.path .. '.pending', doc.path .. '.sent')
    if not renamed then notify('Message queued, but could not finalize its marker: ' .. tostring(rename_error), vim.log.levels.WARN) end
    if vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_buf(win) == buf
      and vim.w[win].codex_review_return_win then
      if vim.api.nvim_get_current_win() == win then M.close()
      else vim.api.nvim_win_close(win, false) end
    end
    local warning = vim.trim(result.stderr or '')
    notify('Queued to ' .. label(doc.thread) .. '\nThis round is frozen. Use :CodexReviewOpen for the next round.\n' .. vim.trim(result.stdout or '')
      .. (warning ~= '' and ('\n' .. warning) or ''), warning ~= '' and vim.log.levels.WARN or vim.log.levels.INFO)
  end)
  if not started then doc.sending = false; vim.fn.delete(doc.path .. '.pending'); freeze(doc, false) end
end
function M.setup(opts)
  local previous_socket = socket_path()
  options = opts or {}; selection_version = selection_version + 1
  if previous_socket ~= socket_path() then selected_thread = nil end
  local function command(name, fn, settings)
    vim.api.nvim_create_user_command(name, fn, vim.tbl_extend('force', { force = true }, settings or {}))
  end
  command('CodexReviewSelect', M.select)
  command('CodexReviewBind', function(args) M.bind(args.args) end, { nargs = 1 })
  command('CodexReviewStatus', M.status)
  command('CodexReviewOpen', M.open)
  command('CodexReviewToggle', M.toggle)
  command('CodexReviewClose', M.close)
  command('CodexReviewNew', M.new)
  command('CodexReviewHistory', M.history)
  command('CodexReviewMenu', M.menu)
  command('CodexReviewAdopt', M.adopt)
  command('CodexReviewUnbind', M.unbind)
  command('CodexReviewComment', M.comment, { range = true, nargs = '*' })
  command('CodexReviewSubmit', M.submit, { bang = true })
  require('codex_review.keymaps').setup(options.keymaps)
  for buf in pairs(drafts) do
    if vim.api.nvim_buf_is_valid(buf) then require('codex_review.keymaps').feedback(buf) end
  end
  local group = vim.api.nvim_create_augroup('CodexReview', { clear = true })
  vim.api.nvim_create_autocmd({ 'TextChanged', 'TextChangedI' }, { group = group, callback = function(event)
    local doc = drafts[event.buf]
    if not doc then return end
    doc.save_version = (doc.save_version or 0) + 1
    local version = doc.save_version
    vim.defer_fn(function()
      if package.loaded.codex_review == M and drafts[event.buf] == doc and doc.save_version == version then save_draft(event.buf) end
    end, 300)
  end })
  vim.api.nvim_create_autocmd({ 'InsertLeave', 'BufLeave', 'BufWinLeave' }, { group = group, callback = function(event) save_draft(event.buf) end })
  vim.api.nvim_create_autocmd('VimLeavePre', { group = group, callback = function()
    for buf in pairs(drafts) do save_draft(buf) end
  end })
  vim.api.nvim_create_autocmd('BufEnter', { group = group, callback = function(event)
    local doc = drafts[event.buf]
    if doc then freeze(doc, doc.sent or doc.sending or doc.delivery_unknown)
    elseif vim.w.codex_review_winbar ~= nil then
      vim.wo.winbar = vim.w.codex_review_winbar
      vim.w.codex_review_winbar = nil
    end
  end })
  vim.api.nvim_create_autocmd('BufWipeout', { group = group, callback = function(event) drafts[event.buf] = nil end })
  vim.api.nvim_create_autocmd('BufReadPost', { group = group, pattern = 'code-*.md', callback = function(event)
    local name = vim.api.nvim_buf_get_name(event.buf)
    if vim.fn.filereadable(name .. '.sent') == 1 or vim.fn.filereadable(name .. '.pending') == 1 then
      vim.bo[event.buf].readonly, vim.bo[event.buf].modifiable = true, false
    end
  end })
end
return M
