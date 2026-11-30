local M = {}
local saved_sorts = {}

-- Keep values separate from display text: equal names must retain distinct UUIDs.
function M.select(items, opts, callback)
  local order = opts.sort_id and saved_sorts[opts.sort_id] or nil
  order = order or { index = 1, reverse = false }
  local original_rank = {}
  for index, item in ipairs(items) do original_rank[item] = index end
  local function sorted()
    local result = vim.list_extend({}, items)
    if opts.sorts then
      local key = opts.sorts[order.index].key or function(item) return original_rank[item] end
      table.sort(result, function(a, b)
        local left, right = key(a), key(b)
        if left == right then return original_rank[a] < original_rank[b] end
        if order.reverse then return left > right end
        return left < right
      end)
    end
    return result
  end
  local function title()
    if not opts.sorts then return opts.prompt end
    local sort = opts.sorts[order.index]
    return string.format('%s | %s: %s | Ctrl-S sort / Ctrl-R reverse', opts.prompt, sort.label,
      order.reverse and (sort.reverse_order or 'Z-A') or (sort.order or 'A-Z'))
  end
  local function remember()
    if opts.sort_id then saved_sorts[opts.sort_id] = { index = order.index, reverse = order.reverse } end
  end
  local ok, pickers = pcall(require, 'telescope.pickers')
  if ok then
    local actions = require('telescope.actions')
    local state = require('telescope.actions.state')
    local function finder()
      local entries, ranks = sorted(), {}
      for index, item in ipairs(entries) do ranks[item] = index end
      return require('telescope.finders').new_table({
        results = entries,
        entry_maker = function(item)
          local text = opts.format_item(item):gsub('[\r\n]', ' ')
          return { value = item, display = text, ordinal = text, sort_rank = ranks[item] }
        end,
      })
    end
    local sorter = require('telescope.config').values.generic_sorter({})
    if opts.sorts then
      -- Use fuzzy matching to filter, but retain the requested order among matches.
      local score = sorter.scoring_function
      sorter.scoring_function = function(self, prompt, line, entry)
        if score(self, prompt, line, entry) == -1 then return -1 end
        return entry.sort_rank / (#items + 1)
      end
    end
    pickers.new({}, {
      prompt_title = title(),
      finder = finder(),
      sorter = sorter,
      attach_mappings = function(buf, map)
        actions.select_default:replace(function()
          local entry = state.get_selected_entry()
          actions.close(buf)
          if entry then callback(entry.value) end
        end)
        if opts.sorts then
          local function refresh()
            remember()
            local picker = state.get_current_picker(buf)
            picker.prompt_title = title()
            if picker.prompt_border then picker.prompt_border:change_title(picker.prompt_title) end
            picker:refresh(finder(), { reset_prompt = false })
          end
          for _, mode in ipairs({ 'i', 'n' }) do
            map(mode, '<C-s>', function()
              order.index, order.reverse = order.index % #opts.sorts + 1, false
              refresh()
            end, { desc = 'Codex: change sort field' })
            map(mode, '<C-r>', function() order.reverse = not order.reverse; refresh() end,
              { desc = 'Codex: reverse sort order' })
          end
        end
        return true
      end,
    }):find()
    return
  end
  -- A searchable fallback for installations without Telescope.
  local function filter()
    vim.ui.input({ prompt = opts.prompt .. ' Filter (name/path/UUID): ' }, function(query)
      if query == nil then return end
      local matches = {}
      for _, item in ipairs(sorted()) do
        local text, matched = opts.format_item(item):lower(), true
        for word in query:lower():gmatch('%S+') do
          if not text:find(word, 1, true) then matched = false; break end
        end
        if matched then matches[#matches + 1] = item end
      end
      if #matches == 0 then vim.notify('No matching Codex entries'); return end
      vim.ui.select(matches, opts, callback)
    end)
  end
  if opts.sorts then
    local choices = {}
    for index, sort in ipairs(opts.sorts) do
      for _, reverse in ipairs({ false, true }) do
        choices[#choices + 1] = { index = index, reverse = reverse,
          label = sort.label .. ': ' .. (reverse and (sort.reverse_order or 'Z-A') or (sort.order or 'A-Z')) }
      end
    end
    vim.ui.select(choices, { prompt = 'Sort Codex conversations', format_item = function(item) return item.label end }, function(choice)
      if choice then order = choice; remember(); filter() end
    end)
  else filter() end
end

return M
