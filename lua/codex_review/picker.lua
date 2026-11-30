local M = {}

-- Keep values separate from display text: equal names must retain distinct UUIDs.
function M.select(items, opts, callback)
  local ok, pickers = pcall(require, 'telescope.pickers')
  if ok then
    local actions = require('telescope.actions')
    local state = require('telescope.actions.state')
    pickers.new({}, {
      prompt_title = opts.prompt,
      finder = require('telescope.finders').new_table({
        results = items,
        entry_maker = function(item)
          local text = opts.format_item(item):gsub('[\r\n]', ' ')
          return { value = item, display = text, ordinal = text }
        end,
      }),
      sorter = require('telescope.config').values.generic_sorter({}),
      attach_mappings = function(buf)
        actions.select_default:replace(function()
          local entry = state.get_selected_entry()
          actions.close(buf)
          if entry then callback(entry.value) end
        end)
        return true
      end,
    }):find()
    return
  end
  -- A searchable fallback for installations without Telescope.
  vim.ui.input({ prompt = opts.prompt .. ' Filter (name/path/UUID): ' }, function(query)
    if query == nil then return end
    local matches = {}
    for _, item in ipairs(items) do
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

return M
