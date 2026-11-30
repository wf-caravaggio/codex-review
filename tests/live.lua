local case=vim.json.decode(table.concat(vim.fn.readfile(assert(vim.env.CODEX_REVIEW_LIVE_CASE)),'\n'))
vim.opt.runtimepath:prepend(case.root)
local plugin=require('codex_review');local notes={}
vim.notify=function(text) notes[#notes+1]=text end
plugin.setup({storage_dir=case.directory..'/feedback',context_lines=2})
local function wait_note(start,text)
 assert(vim.wait(25000,function()
  for i=start+1,#notes do if notes[i]:find(text,1,true) then return true end end
  return false
 end),table.concat(notes,'\n'))
end
local function bind(id) local start=#notes;vim.cmd('CodexReviewBind '..id);wait_note(start,'Selected for this Neovim process') end
local function submit() local start=#notes;vim.cmd('CodexReviewSubmit');wait_note(start,'Queued to') end
local function signal(name) vim.fn.writefile({'ready'},case.directory..'/'..name) end
local function await(name) assert(vim.wait(90000,function() return vim.fn.filereadable(case.directory..'/'..name)==1 end,50),'timeout: '..name) end
vim.cmd('edit '..vim.fn.fnameescape(case.source));local source=vim.api.nvim_get_current_buf()
bind(case.a)
vim.cmd('8,10CodexReviewComment Interface test only; do not implement any changes.')
local first=vim.api.nvim_get_current_buf()
vim.api.nvim_buf_set_lines(first,-1,-1,false,{
 '1. Keep the return value.','2. Preserve permissions.','3. Check the timeout.',
 '4. Keep the error branch.','5. Explain the check.','Literal text: $(touch '..case.directory..'/must-not-exist) 中文',
})
submit()
local first_path=vim.api.nvim_buf_get_name(first);local original=vim.fn.readfile(first_path)
assert(not vim.bo[first].modifiable and vim.fn.filereadable(first_path..'.sent')==1)
bind(case.b);vim.api.nvim_set_current_buf(source)
vim.cmd('1,2CodexReviewComment Interface test B only; do not implement changes.')
local other=vim.api.nvim_get_current_buf();submit();signal('initial-ready')
await('followup')
bind(case.a);vim.api.nvim_set_current_buf(source);vim.cmd('edit!')
vim.cmd('8,10CodexReviewComment FOLLOWUP_NOTE: Point 3 still needs clarification. Do not change code.')
local second=vim.api.nvim_get_current_buf()
assert(second~=first and vim.bo[second].modifiable)
submit();signal('followup-ready');await('finish')
assert(vim.fn.filereadable(case.directory..'/must-not-exist')==0)
assert(vim.deep_equal(original,vim.fn.readfile(first_path)) and not vim.bo[first].modifiable,'old round changed')
assert(not vim.bo[second].modifiable and vim.fn.filereadable(vim.api.nvim_buf_get_name(second)..'.sent')==1)
vim.fn.writefile({vim.json.encode({messages=notes,first=first_path,second=vim.api.nvim_buf_get_name(second),other=vim.api.nvim_buf_get_name(other)})},case.directory..'/nvim-result.json')
print('PASS: real commands, batched first round, frozen history, fresh follow-up with updated source context')
vim.cmd('qa!')
