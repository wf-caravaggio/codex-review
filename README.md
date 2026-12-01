# codex-review.nvim

在 Neovim 中向指定 Codex 任务发送代码反馈。每轮反馈是一份普通 Markdown 文件：
写好后提交，成功入队后冻结为只读历史；下次提问新建一轮，仍使用同一个 Codex 对话。
插件不比较增量、不生成修订版或 diff。

已在 Linux、Neovim 0.11.7、Codex CLI 0.170.0 上验证。
需要 Neovim 0.10+、Python 3、支持 `codex queue` 的 Codex CLI，以及已运行的共享 App Server。
插件连接现有服务，不启动或重启它，也不读取 API key。

## 安装

使用 vim-plug：

```vim
Plug 'nvim-lua/plenary.nvim'
Plug 'nvim-telescope/telescope.nvim'
Plug 'wf-caravaggio/codex-review'
" 可选：按前缀后显示快捷键提示
Plug 'folke/which-key.nvim'
```

安装后在 Lua 配置中加载：

```lua
require('codex_review').setup()
```

使用 lazy.nvim：

```lua
{
  'wf-caravaggio/codex-review',
  dependencies = { 'nvim-telescope/telescope.nvim', 'nvim-lua/plenary.nvim' },
  config = function()
    require('codex_review').setup()
  end,
}
```

Telescope 提供边输入边筛选的界面。没有 Telescope 时，插件先提示输入过滤词，
再从匹配项中选择；空格分隔的词都必须匹配，Esc 取消。

## 快捷键

默认前缀为 `空格 a`。安装 which-key 后，按前缀即可查看操作提示。
映射均为普通模式，代码选区意见另支持可视模式。

| 快捷键 | 操作 |
|---|---|
| `空格 a s` | 搜索、选择本 Neovim 进程的 Codex 会话 |
| `空格 a c` | 针对当前行提意见；可视模式下针对所选行 |
| `空格 a o` | 打开或收起独立反馈页；没有草稿时新建 |
| `空格 a Enter` | 提交本轮，仅在反馈窗口生效 |
| `空格 a h` | 搜索并打开本任务的反馈历史和草稿 |
| `空格 a i` | 查看当前反馈的固定目标和轮次状态；源代码窗口中查看所选会话 |
| `空格 a ?` | 辅助操作：新建独立轮次、旧稿恢复、解除绑定、明确重试 |

会话搜索覆盖全部分页，可匹配名称、工作目录、状态和 UUID。
同名会话按完整 UUID 区分；回车选择，Esc 取消。
已有用户映射不会被覆盖，冲突时给出提示。

反馈在独立标签页中编辑，不改变代码的分屏布局。
在反馈页按 `q` 或 `空格 a o` 可关闭并回到原代码窗口；再次打开继续编辑同一份草稿。
草稿自动保存，关闭窗口也会保存，不需要手动执行 `:w`。
关闭和保存均不发送消息，只有提交快捷键会发送。

会话列表内，`Ctrl-S` 循环切换最近更新、名称、目录和状态排序，
`Ctrl-R` 反向排列；插入模式和普通模式均可使用。
窗口标题显示当前规则，同一 Neovim 进程会记住所选规则。
默认最近更新优先；名称、目录和状态按文本顺序排列，同值时保持最近更新优先。
输入搜索词后，匹配项仍遵循所选排序；切换排序不会清空输入。
没有 Telescope 时，先从菜单选择排序规则，再输入过滤词。

## 日常操作

1. 按 `空格 a s`，搜索并选择任务。
2. 在源代码中用 `V` 选择相关行，按 `空格 a c`。
   插件加入固定的代码上下文，并把光标放到意见填写处，进入插入模式。
3. 写意见，也可以返回其他代码位置重复添加。一轮中可以收集多条意见。
4. 回到反馈文档，按 Esc，再按 `空格 a Enter` 提交。
   反馈窗口顶部显示固定会话、UUID 前缀、轮次和发送状态。
5. 查看 Codex 的回复和修改。再次选代码、按 `空格 a c`，进入新一轮。

草稿自动保存；`:w` 仍可使用，只保存、不发送。提交成功后旧文件只读保留，后续问题使用新文件。
命令入口仍然可用，适合自定义映射或脚本。

## 命令操作

1. 执行 `:CodexReviewSelect`，根据名称、目录和 UUID 选择 Codex 任务。
   用 `:CodexReviewStatus` 核对目标。
2. 在源文件中用 `V` 选中代码，执行：

   ```vim
   :'<,'>CodexReviewComment 第3条还有问题，请检查这里的错误处理
   ```

   插件打开本任务尚未提交的反馈文档，加入意见和代码上下文。
   可以对其他位置重复操作，在一轮中收集意见 1～5，再一起提交。
3. 在文档中继续编辑，草稿自动保存。可以随时关闭，再打开继续写。
4. 执行 `:CodexReviewSubmit`。插件先保存，再把整份本轮反馈投递到固定 UUID。
   发送期间禁止编辑；成功入队后，这份文档保持只读。
5. 查看 Codex 的回复和代码修改。再提问题时，从源代码执行
   `:CodexReviewComment`，会自动打开下一轮。
   也可以用 `:CodexReviewOpen` 打开待写的一轮，或用 `:CodexReviewNew` 明确新建。

整个 Neovim 进程共用所选任务，因此同一任务可以使用多个窗口和标签页。
切换任务不会改变已经创建的反馈文档的目标。
不同 Neovim 进程分别选择各自的任务。

## 代码上下文

针对代码提问时，用选区命令自动提供：

- 文件绝对路径、所选行范围和原始行号。
- 默认前后各五行；`>` 标记所选行。
- 当时缓冲区文本的 SHA-256，以及是否存在未保存修改。

引用的代码固定在本轮文档中。源文件后来发生变化，不会改写旧反馈。
下一轮从重新选中的代码捕获上下文；不会把当前行号套用到旧代码上。
文本摘要按 Neovim 缓冲区的 UTF-8、LF 文本计算，不是 Git commit ID。

追加新问题时，应明确写“第 3 条仍有问题”或重新选中相关代码。
插件不会猜测“这里还不对”在语义上指哪条旧意见。
只用 `:CodexReviewOpen` 写通用问题时，不会自动附加任意源文件。

## 文件和恢复

文件名为 `code-会话UUID-0001.md`、`code-会话UUID-0002.md`，默认存放在
`stdpath('data')/codex-review/服务地址摘要/` 下。
用 `:echo expand('%:p')` 查看完整路径。

成功投递的文件带有同名 `.sent` 标记，重新打开也保持只读。
等待确认的投递带有 `.pending` 标记，重启后也不会自动重发。
重启 Neovim 后，重新选择任务，`:CodexReviewOpen` 打开未提交的一轮；
如果旧轮次都已提交，则创建下一轮。

旧版使用 `nofile` 缓冲区，`:w` 会报 E382。若还有未发送的旧稿，在该窗口执行：

```vim
:lua package.loaded['codex_review'] = nil; require('codex_review').setup()
:CodexReviewAdopt
```

看到 `Feedback recovered` 后，内容已导入并自动保存。恢复操作保留原缓冲区，
并导入独立文件，不覆盖其他反馈。已发送的旧稿应保留作历史，不要导入后重复提交。
自定义配置在重新加载时需重新传入。

## 命令和配置

| 命令 | 用途 |
|---|---|
| `:CodexReviewSelect` | 选择整个 Neovim 进程的任务 |
| `:CodexReviewBind UUID` | 按完整 UUID 选择任务 |
| `:CodexReviewStatus` | 查询当前反馈或选定任务 |
| `:CodexReviewOpen` | 打开未提交的一轮；没有时新建 |
| `:CodexReviewToggle` | 打开或关闭独立反馈页 |
| `:CodexReviewClose` | 保存草稿并关闭反馈页 |
| `:CodexReviewNew` | 明确新建一轮，保留其他草稿 |
| `:CodexReviewHistory` | 搜索本任务的反馈历史和草稿 |
| `:CodexReviewMenu` | 打开辅助操作菜单 |
| `:[range]CodexReviewComment [意见]` | 将意见和代码上下文加入本轮 |
| `:CodexReviewSubmit` | 保存、投递并冻结本轮 |
| `:CodexReviewAdopt` | 恢复旧版窗口或重新关联本插件的文件 |
| `:CodexReviewUnbind` | 清除进程的任务选择；不改变既有文档目标 |

```lua
require('codex_review').setup({
  codex = 'codex',
  python = 'python3',
  socket = vim.fn.expand('~/.codex/app-server-control/app-server-control.sock'),
  storage_dir = vim.fn.stdpath('data') .. '/codex-review',
  context_lines = 5,
  resume = true,
  keymaps = { prefix = '<Space>a' }, -- 设为 false 禁用所有默认映射
})
```

发送使用 `codex queue --thread UUID --message TEXT --remote unix://SOCKET --resume`。
入队回执不等于模型已经处理完成。失败时保留原稿；明确失败会恢复编辑，
状态不明的超时会保持冻结。先检查目标会话，确认未收到后才使用
`:CodexReviewSubmit!` 明确重试；不要盲目重复发送。

单条消息上限为 64 KiB。只支持本机 Unix socket。反馈以明文保存在本机数据目录。

## 测试

在插件目录执行以下命令，运行隔离的本地回归，不向实际会话发送消息：

```sh
python3 tests/run.py --report docs/test-results.json
```

`python3 tests/run.py --ui` 额外使用真实 Telescope 检查快捷键和搜索。
`python3 tests/live.py` 是显式运行的真实端到端测试：创建两个同名只读会话，
用 Neovim 的实际命令提交第一轮和新一轮问题，核对回复后归档测试会话。
不向已有工作会话投递测试消息。结果见 [validation.md](docs/validation.md)。
