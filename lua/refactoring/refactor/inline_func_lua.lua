---@param opts refactor.inline_func.code_generation.assignment.Opts
---@return string
local function assignment(opts)
  if #opts.left == 0 then return "" end

  if #opts.left < #opts.right then
    for _ = #opts.left + 1, #opts.right do
      table.remove(opts.right)
    end
  elseif #opts.right < #opts.left then
    for _ = #opts.right + 1, #opts.left do
      table.insert(opts.right, "nil")
    end
  end

  local left = table.concat(opts.left, ", ")
  local right = table.concat(opts.right, ", ")
  return ("local %s = %s"):format(left, right)
end

---@type refactor.inline_func.Prepare
return function(opts)
  local default = require "refactoring.refactor.inline_func_default"
  return default(opts, assignment)
end
