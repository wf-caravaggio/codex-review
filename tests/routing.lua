local root = assert(vim.env.CODEX_REVIEW_ROOT)
vim.opt.runtimepath:prepend(root)
local plugin = require('codex_review')
local a, b = '11111111-1111-7111-8111-111111111111', '22222222-2222-7222-8222-222222222222'
local storage, calls, pending, notes = vim.fn.tempname(), {}, nil, {}
vim.notify = function(text) notes[#notes + 1] = text end
vim.system = function(argv, opts, callback)
  if argv[2] == 'queue' then calls[#calls+1]=vim.deepcopy(argv);pending=callback
  else local input=vim.json.decode(opts.stdin);callback({code=0,stdout=vim.json.encode({thread={id=input.threadId,name='same name',cwd='/same/project'}}),stderr=''}) end
end
local function bind(id)
  local start=#notes;vim.cmd('CodexReviewBind '..id)
  assert(vim.wait(1000,function() return #notes>start end))
end
local function finish(code)
  local start=#notes;pending({code=code,stdout=code==0 and 'queued' or '',stderr=code~=0 and 'test rejection' or ''})
  assert(vim.wait(1000,function() return #notes>start end))
end
plugin.setup({storage_dir=storage})
vim.api.nvim_buf_set_name(0,'/tmp/codex-review-source.lua')
vim.api.nvim_buf_set_lines(0,0,-1,false,{'local value="WRITE_YOUR_FEEDBACK_HERE"','local other=2'})
local source=vim.api.nvim_get_current_buf()
bind(a)
vim.cmd('1CodexReviewComment 1. Keep literal $(touch /tmp/not-created), `code`, 中文')
local first=vim.api.nvim_get_current_buf()
vim.api.nvim_set_current_buf(source)
vim.cmd('2CodexReviewComment 2. Second code location')
assert(vim.api.nvim_get_current_buf()==first,'one draft round split into multiple documents')
vim.api.nvim_buf_set_lines(first,-1,-1,false,{'3. Check timeout.','4. Keep permissions.','5. Explain the check.'})
plugin.open()
assert(table.concat(vim.api.nvim_buf_get_lines(first,0,-1,false),'\n'):find('1. Keep literal',1,true),'reopening erased unsaved feedback')
local first_path=vim.api.nvim_buf_get_name(first)
assert(vim.fn.fnamemodify(first_path,':t')=='code-'..a..'-0001.md')
vim.cmd('silent write');assert(#calls==0,':w sent a message')
bind(b)
plugin.submit();plugin.submit()
assert(#calls==1 and calls[1][4]==a,'draft followed changed task or submitted twice')
assert(calls[1][6]:find('5. Explain the check.',1,true) and calls[1][6]:find('WRITE_YOUR_FEEDBACK_HERE',1,true))
assert(not vim.bo[first].modifiable,'sending round remained editable')
assert(not pcall(vim.api.nvim_buf_set_lines,first,-1,-1,false,{'must not edit while sending'}))
finish(0)
assert(vim.fn.filereadable(first_path..'.sent')==1 and not vim.bo[first].modifiable)
assert(vim.fn.filereadable(first_path..'.pending')==0)
plugin.submit();assert(#calls==1,'frozen history was submitted twice')

-- Another task keeps its own draft and known failure leaves it editable.
vim.api.nvim_set_current_buf(source)
vim.cmd('1CodexReviewComment Task B question')
local draft_b=vim.api.nvim_get_current_buf();plugin.submit();assert(calls[2][4]==b)
finish(1);assert(vim.bo[draft_b].modifiable and vim.fn.filereadable(vim.api.nvim_buf_get_name(draft_b)..'.pending')==0)
plugin.submit();finish(0);assert(#calls==3)

-- Same task, different tabs: next question is a new round, not an edit of history.
bind(a);vim.cmd('tabnew');vim.api.nvim_set_current_buf(source)
vim.cmd('1CodexReviewComment New question about point 3')
local second=vim.api.nvim_get_current_buf();local second_path=vim.api.nvim_buf_get_name(second)
assert(second~=first and vim.b.codex_review_thread_id==a and second_path:find('-0002.md',1,true))
assert(not table.concat(vim.api.nvim_buf_get_lines(second,0,-1,false),'\n'):find('1. Keep literal',1,true),'new round copied old instructions')
vim.cmd('silent write');local saved=vim.api.nvim_buf_get_lines(second,0,-1,false)
vim.cmd('bwipeout');plugin.open()
assert(vim.deep_equal(saved,vim.api.nvim_buf_get_lines(0,0,-1,false)),'draft did not reopen intact')
plugin.submit();assert(#calls==4 and calls[4][4]==a and calls[4][6]:find('New feedback round 2.',1,true));finish(0)

-- Module reload keeps sent files frozen and selects a fresh round.
package.loaded.codex_review=nil;plugin=require('codex_review');plugin.setup({storage_dir=storage});bind(a)
plugin.open();assert(vim.api.nvim_buf_get_name(0):find('-0003.md',1,true))
vim.cmd('edit '..vim.fn.fnameescape(first_path))
assert(not vim.bo.modifiable and vim.bo.readonly,'reloaded sent file was not frozen')
plugin.adopt();assert(vim.wait(1000,function() return notes[#notes]:find('Feedback recovered',1,true)~=nil end))
plugin.submit();assert(#calls==4,'restoring history created a duplicate delivery')

-- Old nofile feedback is recovered without retyping or overwriting it.
local c='33333333-3333-7333-8333-333333333333'
vim.cmd('new');vim.bo.buftype='nofile'
local legacy=vim.api.nvim_get_current_buf();local original={'Target thread: '..c,'','Feedback already written.'}
vim.api.nvim_buf_set_lines(legacy,0,-1,false,original);plugin.adopt()
assert(vim.wait(1000,function() return notes[#notes]:find('Feedback recovered',1,true)~=nil end))
assert(vim.bo.buftype=='' and vim.deep_equal(original,vim.api.nvim_buf_get_lines(0,0,-1,false)))
assert(vim.deep_equal(original,vim.api.nvim_buf_get_lines(legacy,0,-1,false)))
vim.cmd('silent write');assert(#calls==4)
assert(vim.fn.filereadable('/tmp/not-created')==0)
print('PASS: batching, saving, UUID routing, pending lock, frozen history, new rounds, shared tabs, reload, legacy recovery')
vim.fn.delete(storage,'rf');vim.cmd('qa!')
