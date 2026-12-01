local root = assert(vim.env.CODEX_REVIEW_ROOT)
vim.opt.runtimepath:prepend(root)
local a = '11111111-1111-7111-8111-111111111111'
local b = '22222222-2222-7222-8222-222222222222'
local failures, passed = {}, 0
local original_system = vim.system
local original_select = vim.ui.select
local original_input = vim.ui.input
local active_fixture
local function fixture(defer_reads)
  package.loaded.codex_review = nil
  local plugin = require('codex_review')
  local storage = vim.fn.tempname()
  local env = { reads = {}, requests = {}, sends = {}, notes = {}, storage = storage }
  active_fixture = env
  vim.ui.input = function(_, callback) callback('') end
  vim.notify = function(text) env.notes[#env.notes + 1] = text end
  vim.system = function(argv, opts, callback)
    if argv[2] == 'queue' then
      if env.spawn_error then error('executable missing') end
      env.sends[#env.sends + 1] = { argv = argv, callback = callback }
    else
      local input = vim.json.decode(opts.stdin)
      env.requests[#env.requests + 1] = input
      local function reply()
        local data = env.response and env.response(input) or { thread = {
          id = input.threadId, name = 'same name', cwd = '/same/path', status = { type = 'idle' },
        } }
        callback({ code = 0, stdout = vim.json.encode(data), stderr = '' })
      end
      if env.read_error then error('python missing') end
      env.reads[#env.reads + 1] = reply
      if not defer_reads then reply() end
    end
  end
  plugin.setup({ storage_dir = storage })
  env.plugin = plugin
  function env.flush() vim.wait(30, function() return false end) end
  function env.bind(id) plugin.bind(id); env.flush() end
  function env.open(id) env.bind(id); plugin.open(); return vim.api.nvim_get_current_buf() end
  function env.cleanup()
    for _, buf in ipairs(vim.api.nvim_list_bufs()) do
      local path = vim.api.nvim_buf_get_name(buf)
      if path:find(storage, 1, true) or vim.bo[buf].buftype == 'nofile' then
        pcall(vim.api.nvim_buf_delete, buf, { force = true })
      end
    end
    vim.fn.delete(storage, 'rf')
  end
  return env
end
local function case(name, fn)
  local env
  local ok, err = pcall(function() env = fn() end)
  -- Each scenario owns its isolated files and process-boundary substitutes.
  if active_fixture then active_fixture.cleanup(); active_fixture = nil end
  vim.ui.select = original_select
  vim.ui.input = original_input
  if ok then passed = passed + 1; print('PASS: ' .. name)
  else failures[#failures + 1] = name .. ': ' .. tostring(err); print('FAIL: ' .. failures[#failures]) end
end
case('latest explicit task selection wins', function()
  local e = fixture(true)
  e.plugin.bind(a); e.plugin.bind(b)
  e.reads[2](); e.reads[1](); e.flush(); e.plugin.open()
  assert(vim.b.codex_review_thread_id == b, 'a stale read replaced the newer task')
  return e
end)
case('unbind invalidates a pending task selection', function()
  local e = fixture(true)
  e.plugin.bind(a); vim.cmd('CodexReviewUnbind'); e.reads[1](); e.flush(); e.plugin.open()
  assert(#e.reads == 2 and e.requests[2].action == 'list', 'late response restored an unbound task')
  return e
end)
case('missing executable is reported without leaving a stuck send', function()
  local e = fixture(false)
  e.open(a); vim.api.nvim_buf_set_lines(0, -1, -1, false, { 'Feedback' })
  e.spawn_error = true
  assert(pcall(e.plugin.submit), 'spawn error escaped into the editor')
  e.spawn_error = false; e.plugin.submit()
  assert(#e.sends == 1, 'spawn failure left sending set forever')
  return e
end)
case('missing Python is reported without a Lua exception', function()
  local e = fixture(false); e.read_error = true
  assert(pcall(e.plugin.bind, a), 'read process spawn error escaped into the editor')
  return e
end)
case('queue timeout does not blindly duplicate a possible delivery', function()
  local e = fixture(false)
  e.open(a); vim.api.nvim_buf_set_lines(0, -1, -1, false, { 'Feedback' }); e.plugin.submit()
  e.sends[1].callback({ code = 124, stdout = '', stderr = 'timeout' }); e.flush()
  assert(vim.wo.winbar:find('delivery unknown', 1, true), 'timeout title still claimed the round was sending')
  e.plugin.submit()
  assert(#e.sends == 1, 'timeout allowed a blind duplicate send')
  vim.cmd('CodexReviewSubmit!')
  assert(#e.sends == 2, 'explicit retry did not work')
  return e
end)
case('late recovery never overwrites a file created in the meantime', function()
  local e = fixture(true)
  vim.cmd('new'); vim.bo.buftype = 'nofile'
  vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'Target thread: ' .. a, 'original unsaved feedback' })
  local source = vim.api.nvim_get_current_buf()
  e.plugin.adopt()
  local directory = e.storage .. '/' .. vim.fn.sha256(vim.fn.expand('~/.codex/app-server-control/app-server-control.sock')):sub(1,12)
  vim.fn.mkdir(directory, 'p'); local file=directory..'/code-'..a..'-0001.md'
  vim.fn.writefile({'existing feedback must stay'},file)
  e.reads[1](); e.flush()
  assert(vim.api.nvim_get_current_buf()~=source and vim.api.nvim_buf_get_name(0):find('-0002.md',1,true), 'recovery did not use a separate round')
  assert(vim.api.nvim_buf_get_lines(source,0,-1,false)[2]=='original unsaved feedback','recovery changed the old buffer')
  assert(vim.fn.readfile(file)[1]=='existing feedback must stay')
  return e
end)
case('queue receipt survives a later resume failure', function()
  local e=fixture(false);e.open(a);vim.api.nvim_buf_set_lines(0,-1,-1,false,{'Feedback'});e.plugin.submit()
  e.sends[1].callback({code=124,stdout='Queued message 99999999-9999-7999-8999-999999999999 for thread '..a..'.',stderr='resume timed out'})
  e.flush();e.plugin.submit()
  assert(#e.sends==1,'a confirmed queued message was sent twice')
  return e
end)
case('configuration change invalidates an old selection response', function()
  local e=fixture(true);e.plugin.bind(a)
  e.plugin.setup({storage_dir=e.storage,socket='/tmp/another-codex.sock'})
  e.reads[1]();e.flush();e.plugin.open()
  assert(#e.reads == 2 and e.requests[2].action == 'list' and e.requests[2].socket == '/tmp/another-codex.sock')
  return e
end)
case('an existing draft keeps its endpoint when configuration changes', function()
  local e=fixture(false);e.open(a)
  local original_socket=vim.fn.expand('~/.codex/app-server-control/app-server-control.sock')
  e.plugin.setup({storage_dir=e.storage,socket='/tmp/another-codex.sock'})
  vim.api.nvim_buf_set_lines(0,-1,-1,false,{'Feedback'})
  e.plugin.submit()
  assert(e.sends[1].argv[8]=='unix://'..original_socket,'draft changed server endpoint')
  return e
end)
case('feedback storage errors are reported without a Lua exception', function()
  local e=fixture(false);vim.fn.writefile({'not a directory'},e.storage)
  e.bind(a)
  assert(pcall(e.plugin.open),'storage error escaped into the editor')
  return e
end)
case('empty and oversized feedback never reaches the process boundary', function()
  local e=fixture(false);e.open(a)
  vim.api.nvim_buf_set_lines(0,0,-1,false,{''});e.plugin.submit();assert(#e.sends==0)
  vim.api.nvim_buf_set_lines(0,0,-1,false,{string.rep('中',22000)});e.plugin.submit();assert(#e.sends==0)
  vim.api.nvim_buf_set_lines(0,0,-1,false,{string.rep('a',60000)});e.plugin.submit();assert(#e.sends==1 and #e.sends[1].argv[6]<=65536)
  return e
end)
case('last picker page has no phantom next page and unnamed threads use preview', function()
  local e=fixture(false)
  e.response=function()
    return {data={{id=a,name=vim.NIL,preview='unnamed task preview',cwd='/tmp',status={type='idle'}}},nextCursor=vim.NIL}
  end
  local choices, settings
  vim.ui.select=function(items,opts,callback)
    if opts.prompt == 'Sort Codex conversations' then callback(items[1])
    else choices,settings=items,opts end
  end
  e.plugin.select();e.flush()
  assert(#choices==1,'JSON null cursor created a phantom next page')
  assert(settings.format_item(choices[1]):find('unnamed task preview',1,true),'JSON null title hid the preview')
  return e
end)
case('a read returning another UUID cannot change the selected task', function()
  local e=fixture(false)
  e.response=function() return {thread={id=b,name='wrong thread'}} end
  e.bind(a);e.plugin.open()
  assert(e.requests[#e.requests].action == 'list', 'wrong UUID became the selected conversation')
  return e
end)
case('closing a sent round opens a new draft and never resends history', function()
  local e = fixture(false)
  e.open(a); vim.api.nvim_buf_set_lines(0, -1, -1, false, { 'Feedback' }); vim.cmd('silent write')
  local path=vim.api.nvim_buf_get_name(0)
  e.plugin.submit(); e.sends[1].callback({ code = 0, stdout = 'queued', stderr = '' }); e.flush()
  e.plugin.open()
  assert(vim.api.nvim_buf_get_name(0)~=path and vim.api.nvim_buf_get_name(0):find('-0002.md',1,true))
  e.plugin.submit()
  assert(#e.sends == 1, 'empty new round sent a message')
  vim.cmd('edit '..vim.fn.fnameescape(path))
  assert(not vim.bo.modifiable and vim.bo.readonly,'old sent file did not remain frozen')
  e.plugin.submit();assert(#e.sends==1,'history was resent')
  return e
end)
case('a late submit receipt leaves the next draft open', function()
  local e = fixture(false)
  local first = e.open(a)
  vim.api.nvim_buf_set_lines(first, -1, -1, false, { 'Feedback' })
  e.plugin.submit()
  e.plugin.new()
  local next_draft = vim.api.nvim_get_current_buf()
  assert(next_draft ~= first, 'the next draft did not open')
  e.sends[1].callback({ code = 0, stdout = 'queued', stderr = '' })
  e.flush()
  assert(vim.api.nvim_get_current_buf() == next_draft and vim.bo[next_draft].modifiable,
    'the earlier receipt closed or froze the next draft')
  return e
end)
case('recovery preserves edits made while metadata is loading', function()
  local e = fixture(true)
  vim.cmd('new'); vim.bo.buftype = 'nofile'
  local source = vim.api.nvim_get_current_buf()
  vim.api.nvim_buf_set_lines(source, 0, -1, false, { 'Target thread: ' .. a, 'earlier text' })
  e.plugin.adopt()
  vim.api.nvim_buf_set_lines(source, -1, -1, false, { 'latest edit' })
  e.reads[1](); e.flush()
  assert(table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), '\n'):find('latest edit', 1, true), 'recovery used a stale copy')
  return e
end)
case('pending delivery remains protected after module reload', function()
  local e=fixture(false);e.open(a);vim.api.nvim_buf_set_lines(0,-1,-1,false,{'Feedback'})
  local path=vim.api.nvim_buf_get_name(0);e.plugin.submit()
  e.sends[1].callback({code=124,stdout='',stderr='timeout'});e.flush()
  package.loaded.codex_review=nil
  local reloaded=require('codex_review');reloaded.setup({storage_dir=e.storage})
  reloaded.bind(a);e.flush();reloaded.open();reloaded.submit()
  assert(vim.api.nvim_buf_get_name(0)==path and not vim.bo.modifiable and #e.sends==1)
  reloaded.new()
  assert(vim.api.nvim_buf_get_name(0)~=path and vim.bo.modifiable and #e.sends==1)
  return e
end)
case('a save failure never queues unsaved feedback', function()
  local e=fixture(false);e.open(a);vim.api.nvim_buf_set_lines(0,-1,-1,false,{'Feedback'})
  vim.bo.buftype='nofile';e.plugin.submit()
  assert(#e.sends==0 and e.notes[#e.notes]:find('Cannot save feedback',1,true))
  return e
end)
case('failure to persist delivery state stops before queueing', function()
  local e=fixture(false);e.open(a);vim.api.nvim_buf_set_lines(0,-1,-1,false,{'Feedback'})
  local original=vim.fn.writefile
  vim.fn.writefile=function(lines,path,...)
    if path:sub(-8)=='.pending' then error('test storage failure') end
    return original(lines,path,...)
  end
  local ok=pcall(e.plugin.submit)
  vim.fn.writefile=original
  assert(ok and #e.sends==0 and vim.bo.modifiable)
  assert(e.notes[#e.notes]:find('Cannot record pending delivery',1,true))
  return e
end)
case('automatic save failure keeps feedback open and never submits it', function()
  local e = fixture(false); e.open(a)
  local buf, win = vim.api.nvim_get_current_buf(), vim.api.nvim_get_current_win()
  vim.api.nvim_buf_set_lines(buf, -1, -1, false, { 'Keep this unsaved opinion' })
  local path = vim.api.nvim_buf_get_name(buf)
  vim.fn.delete(path); vim.fn.mkdir(path, 'p')
  e.plugin.close()
  assert(vim.api.nvim_get_current_win() == win and vim.api.nvim_get_current_buf() == buf and vim.bo[buf].modified)
  assert(#e.sends == 0 and e.notes[#e.notes]:find('Cannot automatically save feedback', 1, true))
  vim.fn.delete(path, 'd')
  return e
end)
case('repeated pagination cursor stops without presenting incomplete search', function()
  local e = fixture(false)
  e.response = function() return { data = { { id = a, name = 'task' } }, nextCursor = 'repeated' } end
  local opened = false
  vim.ui.select = function() opened = true end
  e.plugin.select(); e.flush()
  assert(#e.reads == 2 and not opened, 'cyclic paging was not rejected')
  assert(e.notes[#e.notes]:find('Repeated conversation cursor', 1, true))
  return e
end)
case('a late page cannot replace a newer explicit selection', function()
  local e = fixture(true)
  e.response = function(input)
    if input.action == 'read' then return { thread = { id = b, name = 'new task' } } end
    return { data = { { id = a, name = 'old task' } }, nextCursor = input.cursor and vim.NIL or 'page2' }
  end
  local opened = false
  vim.ui.select = function() opened = true end
  e.plugin.select(); e.reads[1](); e.flush()
  e.plugin.bind(b); e.reads[3](); e.reads[2](); e.flush(); e.plugin.open()
  assert(vim.b.codex_review_thread_id == b and not opened)
  return e
end)
case('fallback search filters name path and UUID and cancellation is harmless', function()
  local e = fixture(false)
  local picker = require('codex_review.picker')
  local selected, matches
  vim.ui.input = function(_, callback) callback('TASK /Second 2222') end
  vim.ui.select = function(items, _, callback) matches = items; callback(items[1]) end
  local items = { { id = a, text = 'task /first ' .. a }, { id = b, text = 'Task /Second ' .. b } }
  picker.select(items, { prompt = 'test', format_item = function(item) return item.text end }, function(item) selected = item end)
  assert(#matches == 1 and selected.id == b)
  vim.ui.input = function(_, callback) callback('') end
  vim.ui.select = function(entries, options, callback)
    if options.prompt == 'Sort Codex conversations' then callback(entries[4])
    else matches = entries; callback(entries[1]) end
  end
  picker.select(items, { prompt = 'test', format_item = function(item) return item.text end,
    sorts = { { label = 'Recent' }, { label = 'Name', key = function(item) return item.text:lower() end } },
  }, function(item) selected = item end)
  assert(#matches == 2 and matches[1].id == b and matches[2].id == a and selected.id == b,
    'fallback did not apply the chosen reverse order')
  selected = nil
  vim.ui.input = function(_, callback) callback(nil) end
  picker.select(items, { prompt = 'test', format_item = function(item) return item.text end }, function(item) selected = item end)
  assert(selected == nil)
  return e
end)
case('unbound actions select a conversation and resume automatically', function()
  for _, action in ipairs({ 'open', 'new', 'history', 'status' }) do
    local e = fixture(false)
    local selections = 0
    e.response = function(input)
      if input.action == 'list' then return { data = { { id = b, name = 'selected task' } } } end
      return { thread = { id = b, name = 'selected task' } }
    end
    vim.ui.select = function(items, settings, callback)
      if settings.prompt ~= 'Sort Codex conversations' then selections = selections + 1 end
      callback(items[1])
    end
    e.plugin[action](); e.flush()
    assert(selections == 1 and #e.sends == 0, action .. ' did not select exactly once')
    if action == 'open' or action == 'new' then assert(vim.b.codex_review_thread_id == b)
    elseif action == 'history' then assert(e.notes[#e.notes]:find('No feedback history', 1, true))
    else assert(e.requests[#e.requests].action == 'read' and e.requests[#e.requests].threadId == b) end
    e.cleanup(); active_fixture = nil
  end
end)
case('automatic selection keeps captured code and cancellation has no side effects', function()
  local e = fixture(false)
  e.response = function() return { data = { { id = b, name = 'selected task' } } } end
  local choose
  vim.ui.select = function(items, settings, callback)
    if settings.prompt == 'Sort Codex conversations' then callback(items[1]) else choose = function(cancel) callback(not cancel and items[1] or nil) end end
  end
  vim.cmd('enew')
  vim.api.nvim_buf_set_name(0, e.storage .. '/source.c')
  vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'original line one', 'original line two' })
  local source = vim.api.nvim_get_current_buf()
  local args = { line1 = 2, line2 = 2, args = 'Check this location' }
  e.plugin.comment(args); e.flush()
  assert(choose and vim.fn.isdirectory(e.storage) == 0)
  choose(true)
  assert(vim.api.nvim_get_current_buf() == source and vim.fn.isdirectory(e.storage) == 0 and #e.sends == 0)
  e.plugin.comment(args); e.flush()
  vim.api.nvim_buf_set_lines(source, 1, 2, false, { 'later source edit' })
  choose(false)
  local text = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), '\n')
  assert(vim.b.codex_review_thread_id == b and text:find('Selected lines: 2-2', 1, true))
  assert(text:find('original line two', 1, true) and not text:find('later source edit', 1, true) and #e.sends == 0)
  return e
end)
case('obsolete automatic selection cannot resume an action', function()
  local e = fixture(false)
  e.response = function() return { data = { { id = b, name = 'selected task' } } } end
  local choose
  vim.ui.select = function(items, settings, callback)
    if settings.prompt == 'Sort Codex conversations' then callback(items[1]) else choose = function() callback(items[1]) end end
  end
  e.plugin.open(); e.flush(); e.plugin.unbind(); choose()
  assert(vim.fn.isdirectory(e.storage) == 0 and #e.sends == 0)
  vim.cmd('new')
  local sourcewin = vim.api.nvim_get_current_win()
  e.plugin.open(); e.flush(); vim.api.nvim_win_close(sourcewin, true); choose()
  assert(vim.fn.isdirectory(e.storage) == 0 and #e.sends == 0)
  assert(e.notes[#e.notes]:find('original window changed', 1, true))
  return e
end)
vim.system = original_system
print(string.format('RESULT: %d passed, %d failed', passed, #failures))
if #failures > 0 then vim.cmd('cquit 1') else vim.cmd('qa!') end
