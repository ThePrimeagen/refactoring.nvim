local api = vim.api
local indent = require("refactoring.utils").indent

local function node_texts(buf, nodes)
  if not nodes then return end
  return vim.tbl_map(function(node)
    return vim.treesitter.get_node_text(node, buf)
  end, nodes)
end

-- Bind parameters, copy the body, then bind the return values.
---@param opts refactor.inline_func.PrepareOpts
---@param assignment refactor.inline_func.Assignment
---@return refactor.inline_func.GenerateCall
return function(opts, assignment)
  local buf, fn = opts.buf, opts.function_
  local ret = fn.returns and fn.returns[1]
  local first, col = fn.body[1]:start()
  local last, end_col = fn.body[#fn.body]:end_()
  if ret then
    last, end_col = ret["return"]:start()
  end
  local body = api.nvim_buf_get_text(buf, first, col, last, end_col, {})
  local dedented = vim
    .iter(body)
    :map(function(line)
      return (line:gsub("^%s*", ""))
    end)
    :join "\n"
  local args = node_texts(buf, fn.args)
  local values = node_texts(buf, ret and ret.values)

  local function generate_call(out_buf, call)
    local lines = {}
    local function assign(left, right)
      if not left and not right then return end
      -- Removing redundant assignments must not change subsequent calls.
      left, right = vim.list_slice(left or {}), vim.list_slice(right or {})
      for i = math.min(#left, #right), 1, -1 do
        if left[i] == right[i] then
          table.remove(left, i)
          table.remove(right, i)
        end
      end
      vim.list_extend(lines, vim.split(assignment { left = left, right = right }, "\n"))
    end

    assign(args, node_texts(out_buf, call.args))
    local start_row, _, end_row = (call.outside or call.function_call):range()
    local source = table.concat(api.nvim_buf_get_lines(out_buf, start_row, end_row, true), "\n")
    local expandtab = vim.bo[out_buf].expandtab
    local _, amount = indent(expandtab, 0, source)
    local indented = indent(expandtab, amount, dedented)
    vim.list_extend(lines, vim.split(indented, "\n"))
    assign(node_texts(out_buf, call.return_values), values)
    return lines
  end

  return generate_call
end
