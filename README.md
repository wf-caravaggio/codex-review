# codex-review.nvim

在 Neovim 中选中代码、写反馈，并发送到指定的 Codex 会话。支持多个 Codex 任务并行，
通过完整会话 UUID 区分发送目标。

反馈在当前标签页的浮动窗口中编辑，草稿自动保存，可随时关闭、重新打开。
每轮只提交一次：成功入队后，旧文件冻结为只读历史；后续问题写入新文件，继续使用同一个 Codex 会话。

## 依赖与现有插件的关系

运行插件需要以下组件：

| 组件 | 是否必需 | 用途 |
|---|---|---|
| Neovim 0.10+ | 必需 | 编辑反馈、管理窗口和快捷键，调用外部进程 |
| Python 3 | 必需 | 连接本机 App Server；只使用标准库，无需安装 pip 包 |
| 支持 `codex queue` 的 Codex CLI | 必需 | 向指定会话投递反馈 |
| 已运行的共享 Codex App Server | 必需 | 查询现有会话，并接收 CLI 投递；插件不自行启动服务 |
| `nvim-telescope/telescope.nvim` | 可选 | 提供边输入边搜索的会话列表、历史列表和操作菜单 |
| `nvim-lua/plenary.nvim` | 使用 Telescope 时需要 | Telescope 的依赖；本插件不直接调用 Plenary |
| `folke/which-key.nvim` | 可选 | 显示快捷键说明；支持 `add()` 的版本还会显示 Codex 分组 |

**已有 Telescope、Plenary 或 which-key 时，直接复用，不必重复安装。**
本插件使用 Telescope 的现有通用排序器完成模糊匹配，在会话列表中再按所选字段排列匹配项。
排序快捷键只作用于该会话列表，不更改其他 Telescope 列表的按键。

没有 Telescope 时，插件使用 Neovim 的输入框和选择菜单：先选择会话排序规则，
再输入过滤词，最后选择匹配项。过滤词以空格分隔，各词都必须匹配，不区分英文大小写。
没有 which-key 时，快捷键和命令仍可使用，只是不提供该插件的提示界面。

已验证的环境为 Linux、Neovim 0.11.7、Codex CLI 0.170.0。
CLI 必须支持 `codex queue` 和 `--remote unix://...`；可用 `codex queue --help` 检查。
插件连接本机已有的 Unix socket，不负责模型或账号配置，也不读取 API key。

## 安装

### vim-plug

在现有 `plug#begin()` 和 `plug#end()` 之间加入以下声明；已有的依赖无需重复声明：

```vim
Plug 'nvim-lua/plenary.nvim'
Plug 'nvim-telescope/telescope.nvim'
Plug 'wf-caravaggio/codex-review'
" 可选：快捷键提示
Plug 'folke/which-key.nvim'
```

执行 `:PlugInstall`，然后在插件加载后的 Lua 配置中加入：

```lua
require('codex_review').setup()
```

若使用 which-key，先完成它的配置，再调用本插件的 `setup()`。

### lazy.nvim

在 lazy.nvim 的插件配置文件中加入：

```lua
return {
  {
    'wf-caravaggio/codex-review',
    dependencies = {
      'nvim-telescope/telescope.nvim',
      'nvim-lua/plenary.nvim',
    },
    config = function()
      require('codex_review').setup()
    end,
  },
}
```

这里展示包含 Telescope 的配置。若使用 Neovim 自带的输入框和菜单，可以去掉这两个依赖。
加载后，执行 `:echo exists(':CodexReviewSelect')`，返回 `2` 表示命令已注册。

## 开始使用

1. 在代码中用 `V` 选中相关行，按 `空格 a a`。普通模式下直接按该快捷键，则引用当前行。
2. 尚未选择会话时，插件自动弹出会话列表。输入名称、目录或 UUID，回车选择，
   插件随即打开反馈页，加入刚才的代码上下文并进入意见填写处，无需再次按命令。
   已选择会话时直接进入反馈页；取消选择则不创建反馈。
3. 写意见。按 Esc，再按 `q` 或 `空格 a o` 返回代码；草稿自动保存，不需要执行 `:w`。
   可以继续选择其他代码位置，向同一轮添加多条意见。
4. 按 `空格 a o` 返回反馈页，核对顶部显示的目标、轮次和状态。
   在反馈浮窗的普通模式下按 `Enter` 提交本轮反馈。
5. 在 Codex CLI 中查看回复和代码修改。后续再提意见时，选择相关代码、按 `空格 a a`，
   插件会打开新一轮；旧反馈保持只读。

保存、关闭和重新打开都不会发送消息。只有显式提交才会发送。
若写入失败，插件会提示错误；通过 `q` 或切换快捷键关闭时，会保留反馈窗口以便处理。
打开反馈、查看历史、查看会话状态和新建一轮，也会在缺少会话时自动引导选择并继续。
需要切换任务时，再按 `空格 a s` 主动选择。

## 快捷键

以下按键以默认前缀 `空格 a` 为例。除代码选区外，均在普通模式下操作。
已有映射冲突时，插件保留原映射并给出提示；对应命令仍可调用。

| 快捷键 | 操作 |
|---|---|
| `空格 a s` | 搜索、选择当前 Neovim 进程的 Codex 会话 |
| `空格 a a` | 针对当前行提意见；可视模式下引用所选行 |
| `空格 a o` | 打开或关闭反馈页；没有待写的一轮时新建 |
| `Enter` | 在反馈浮窗的普通模式下提交当前一轮，确认入队后关闭浮窗 |
| `空格 a h` | 搜索并打开本任务的反馈历史和草稿 |
| `空格 a i` | 查看当前反馈的固定目标和状态；代码窗口中查看所选会话 |
| `空格 a ?` | 辅助操作：新建独立轮次、恢复旧稿、解除绑定或明确重试 |
| `q` | 关闭反馈页并返回原代码窗口，仅在反馈缓冲区生效 |

反馈页保留代码原有的分屏布局，同一反馈窗口可用于后续轮次。
多个代码标签页可以给同一个任务提意见：会话选择属于整个 Neovim 进程，不属于某个标签页。
切换所选会话不会改变已创建反馈的固定目标。不同 Neovim 进程分别选择目标。

## 会话搜索与排序

会话搜索覆盖全部分页，匹配名称、工作目录、状态和 UUID。
同名会话仍按完整 UUID 选择；回车确认，Esc 取消。
列表包含已保存的会话，不等同于当前运行的 CLI 进程列表。

在 Telescope 会话列表中，插入模式和普通模式都支持以下按键：

| 快捷键 | 操作 |
|---|---|
| `Ctrl-S` | 循环切换最近更新、名称、目录、状态排序 |
| `Ctrl-R` | 反向排列 |

默认最近更新优先；名称、目录和状态按文本顺序排列，同值时保持最近更新优先。
窗口标题显示当前规则，同一 Neovim 进程会记住所选规则。
搜索结果仍遵循所选排序，切换排序不会清空输入。

## 代码上下文与后续意见

每次针对代码提意见，插件都会记录：

- 文件绝对路径、所选行范围和原始行号。
- 默认前后各五行代码，`>` 标记所选行。
- 当时缓冲区文本的 SHA-256，以及是否有未保存修改。

引用的代码固定在本轮文件中。源文件后来发生变化，不会改写旧反馈。
下一轮重新选代码时，插件捕获新的上下文。
文本摘要按 Neovim 缓冲区的 UTF-8、LF 文本计算，不是 Git commit ID。

后续意见可以写“上一轮第 3 条仍有问题”，并重新选中相关代码。
每轮发送完整的本轮文档，不比较旧稿、不生成修订 diff，也不会重新发送旧轮次。
只打开反馈页写通用问题时，不会自动附加源代码。

## 配置

下面是默认配置。使用其他可执行文件、服务地址或快捷键前缀时，修改对应选项：

```lua
require('codex_review').setup({
  codex = 'codex',
  python = 'python3',
  socket = vim.fn.expand('~/.codex/app-server-control/app-server-control.sock'),
  storage_dir = vim.fn.stdpath('data') .. '/codex-review',
  context_lines = 5,
  resume = true,
  keymaps = { prefix = '<Space>a' },
})
```

将 `keymaps` 设为 `false` 可禁用全部默认映射，包括反馈页中的 `q`，再自行绑定下面的命令。
`resume = false` 表示投递时不附加 `--resume`。

## 命令参考

这些命令适合自定义映射和脚本；日常操作可以使用快捷键。

| 命令 | 用途 |
|---|---|
| `:CodexReviewSelect` | 搜索并选择进程共用的 Codex 会话 |
| `:CodexReviewBind UUID` | 按完整 UUID 选择会话 |
| `:CodexReviewStatus` | 查询当前反馈或选定会话的目标与状态 |
| `:CodexReviewToggle` | 打开或关闭反馈页 |
| `:CodexReviewOpen` | 打开未提交的一轮；没有时新建 |
| `:CodexReviewClose` | 保存草稿并关闭反馈页 |
| `:CodexReviewNew` | 明确新建一轮，保留其他草稿 |
| `:CodexReviewHistory` | 搜索本任务的反馈历史和草稿 |
| `:CodexReviewMenu` | 打开辅助操作菜单 |
| `:[range]CodexReviewComment [意见]` | 引用代码行并将意见加入本轮 |
| `:CodexReviewSubmit` | 保存并投递本轮，成功入队后冻结 |
| `:CodexReviewSubmit!` | 确认上次未入队后，明确重试结果不明的投递 |
| `:CodexReviewAdopt` | 恢复旧稿或关联本插件的反馈文件 |
| `:CodexReviewUnbind` | 清除所选会话；不改变已有反馈的目标 |

例如，对第 20～30 行添加意见：

```vim
:20,30CodexReviewComment 请检查这段错误处理
```

## 文件、恢复与投递失败

反馈以普通 Markdown 文件保存在本机，文件名为 `code-会话UUID-0001.md`、
`code-会话UUID-0002.md`。默认目录为 `stdpath('data')/codex-review/服务地址摘要/`。
在反馈页执行 `:echo expand('%:p')` 可查看完整路径。
草稿在编辑期间自动保存，离开、关闭和正常退出前也会保存；反馈内容以明文存储。

重启 Neovim 后，重新选择会话、打开反馈页，即可继续未提交的一轮。
成功入队的文件带有同名 `.sent` 标记，重新打开也只读；
等待确认的投递带有 `.pending` 标记，重启后不会自动重发。
入队成功只表示消息已投递，不表示模型已经处理完成。

明确投递失败时，保留原稿并恢复编辑。
超时等结果不明的情况会保持冻结：先检查 Codex 是否收到，确认未收到后，
再从辅助菜单明确重试，或执行 `:CodexReviewSubmit!`。
单条消息上限为 64 KiB，超出时应缩小代码选区或拆分意见。

旧版特殊缓冲区若遇到 E382，在加载本插件后，切到未提交的旧稿，执行
`:CodexReviewAdopt`。插件保留原缓冲区，将内容导入独立文件并自动保存。
若重开的是本插件已有文件，该命令会重新关联原文件。
已发送的旧稿只保留作历史，勿导入为新稿后重复提交。

## 测试

在仓库目录运行本地回归，不向实际会话发送消息：

```sh
python3 tests/run.py --report /tmp/codex-review-tests.json
```

加入 `--ui` 可使用真实 Telescope 检查搜索、排序、快捷键、反馈页开关和自动保存。
`python3 tests/live.py` 则创建专用会话，通过实际 CLI 检查投递并调用模型，结束后归档测试会话。
依赖配置、覆盖范围和复现方式见[验证与开发](docs/validation.md)。
