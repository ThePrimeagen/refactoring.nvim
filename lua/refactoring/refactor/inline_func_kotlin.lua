local text = vim.treesitter.get_node_text

-- Only duplicate a name if it is an ordinary local val. A property could
-- invoke a getter on every read, and a delegated val can do the same.
local function is_local_val(buf, statement, name)
  local prev = statement:prev_named_sibling()
  while prev do
    if prev:type() == "property_declaration" and text(prev:named_child(0), buf) == "val" then
      local variable = prev:named_child(1)
      if variable and variable:type() == "variable_declaration" and text(variable:named_child(0), buf) == name then
        local binding = variable:next_sibling()
        return binding and binding:type() == "="
      end
    end
    prev = prev:prev_named_sibling()
  end
  return false
end

-- Keep substitutions atomic. A more complex argument may need parentheses
-- or a temporary to preserve the order and number of evaluations.
local literals = {
  integer_literal = "Int",
  long_literal = "Long",
  boolean_literal = "Boolean",
  character_literal = "Char",
}

local function bindings(buf, params, call)
  if call:has_error() then return end
  local args = call:named_child(1):named_child(0)
  if params:named_child_count() ~= args:named_child_count() then return end
  local values = {}
  for i = 0, params:named_child_count() - 1 do
    local param, arg = params:named_child(i), args:named_child(i)
    if param:type() ~= "parameter" or arg:type() ~= "value_argument" or arg:child_count() ~= 1 then return end
    local value = arg:named_child(0)
    local name = text(value, buf)
    local param_type = text(param:named_child(1), buf)
    if not vim.tbl_contains(literals, param_type) then return end
    if value:type() == "simple_identifier" then
      if not is_local_val(buf, call:parent(), name) then return end
    elseif literals[value:type()] ~= param_type then
      return
    end
    values[text(param:named_child(0), buf)] = { name, param_type }
  end
  return values
end

-- Reject free names, calls and nested scopes. Substitute identifier nodes
-- in one pass so a replacement can never be substituted a second time.
local function substitute(buf, node, values)
  local kind = node:type()
  if kind == "simple_identifier" then return unpack(values[text(node, buf)] or {}) end
  if literals[kind] then return text(node, buf), literals[kind] end
  if kind ~= "additive_expression" and kind ~= "multiplicative_expression" and kind ~= "parenthesized_expression" then
    return
  end

  local result, result_type = text(node, buf), nil
  local _, _, start = node:start()
  for i = node:named_child_count() - 1, 0, -1 do
    local child = node:named_child(i)
    local replacement, child_type = substitute(buf, child, values)
    if not replacement then return end
    if kind ~= "parenthesized_expression" and child_type ~= "Int" and child_type ~= "Long" then return end
    if result_type ~= "Long" then result_type = child_type end
    local _, _, first = child:start()
    local _, _, last = child:end_()
    result = result:sub(1, first - start) .. replacement .. result:sub(last - start + 1)
  end
  return result, result_type
end

---@type refactor.inline_func.Prepare
return function(opts)
  if not opts.all_references_matched then return nil, "Cannot inline all references to this function" end
  local buf, fn = opts.buf, opts.function_
  local name, declaration = fn["function"], fn.outside
  local params = name:next_named_sibling()
  local modifier = name:prev_named_sibling()
  if params:type() ~= "function_value_parameters" or declaration:has_error() then
    return nil, "Invalid Kotlin function"
  end
  if modifier and not vim.tbl_contains({ "private", "public", "internal" }, text(modifier, buf)) then
    return nil, "Cannot inline this Kotlin function declaration"
  end
  local return_type = params:next_named_sibling()

  local function generate_call(out_buf, match)
    if out_buf ~= buf then return nil, "Cannot inline calls in other files" end
    local call = match.outside
    local values = bindings(buf, params, call)
    if not values then return nil, "Cannot inline these Kotlin arguments" end
    local expression, inferred = substitute(buf, fn.body[1], values)
    if not expression then return nil, "Cannot inline this Kotlin expression" end
    -- Removing an explicit return type can change the type inferred at the call site.
    if return_type:type() ~= "function_body" and text(return_type, buf) ~= inferred then
      return nil, "Cannot preserve the Kotlin return type"
    end
    return vim.split(expression, "\n")
  end

  return generate_call
end
