local root=assert(vim.env.CODEX_REVIEW_ROOT);vim.opt.runtimepath:prepend(root)
local plugin=require('codex_review')
local id='11111111-1111-7111-8111-111111111111'
local storage,notes,sent,pending=vim.fn.tempname(),{},{},nil
vim.notify=function(text) notes[#notes+1]=text end
vim.system=function(argv,opts,callback)
 if argv[2]=='queue' then sent[#sent+1]=argv[6];pending=callback
 else callback({code=0,stdout=vim.json.encode({thread={id=id,name='test',cwd='/tmp'}}),stderr=''}) end
end
plugin.setup({storage_dir=storage,context_lines=2});vim.cmd('CodexReviewBind '..id)
assert(vim.wait(1000,function() return #notes>0 end))
vim.api.nvim_buf_set_name(0,'/tmp/source with spaces.c')
local source=vim.api.nvim_get_current_buf();local lines={}
for i=1,20 do lines[i]='source line '..i end
lines[9]='code with ``` and 中文';vim.api.nvim_buf_set_lines(source,0,-1,false,lines)
local hash=vim.fn.sha256(table.concat(lines,'\n')..'\n')
vim.cmd('8,10CodexReviewComment Point 3: check this code')
local first=vim.api.nvim_get_current_buf();local text=table.concat(vim.api.nvim_buf_get_lines(first,0,-1,false),'\n')
assert(text:find('File: /tmp/source with spaces.c',1,true))
assert(text:find('Selected lines: 8-10',1,true) and text:find('Context lines: 6-12',1,true))
assert(text:find('>     8 | source line 8',1,true) and text:find('      6 | source line 6',1,true))
assert(text:find(hash,1,true) and text:find('Unsaved buffer changes: yes',1,true))
assert(not text:find('source line 5',1,true) and not text:find('source line 13',1,true))
assert(text:find('````',1,true))
vim.cmd('CodexReviewSubmit');assert(#sent==1)
pending({code=0,stdout='queued first',stderr=''})
assert(vim.wait(1000,function() return notes[#notes]:find('queued first',1,true)~=nil end))
vim.api.nvim_buf_set_lines(source,0,-1,false,{'new source version'})
assert(text==table.concat(vim.api.nvim_buf_get_lines(first,0,-1,false),'\n'),'old captured context changed')
vim.api.nvim_set_current_buf(source)
vim.cmd('1CodexReviewComment Point 3 still needs explanation')
local second=vim.api.nvim_get_current_buf()
assert(second~=first and vim.bo.modifiable and not vim.bo[first].modifiable)
vim.cmd('CodexReviewSubmit');assert(#sent==2)
assert(sent[2]:find('Selected lines: 1-1',1,true) and sent[2]:find('new source version',1,true))
assert(not sent[2]:find('source line 8',1,true) and not sent[2]:find('Revised',1,true) and not sent[2]:find('@@',1,true))
assert(vim.fn.filereadable(vim.api.nvim_buf_get_name(second))==1,'submit did not save normal feedback file')
print('PASS: absolute path, numbered context, source fingerprint, immutable old round, fresh context for new question; no revisions or diff')
vim.fn.delete(storage,'rf');vim.cmd('qa!')
