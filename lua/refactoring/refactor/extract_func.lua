local async = vim.async or require "async"
local pos = vim.pos
local range = vim.range
local iter = vim.iter
local ts = vim.treesitter
local api = vim.api

local M = {}

---@class refactor.extract_func.code_generation.function_declaration.Opts
---@field args refactor.Variable[]
---@field name string
---@field body string
---@field return_values refactor.Variable[]
---@field method boolean?
---@field singleton boolean?
---@field struct_var_name string?
---@field struct_name string?

---@class refactor.extract_func.code_generation.function_call.Opts
---@field args string[]
---@field name string
---@field return_values refactor.Variable[]
---@field method boolean?
---@field struct_var_name string?

---@class refactor.extract_func.code_generation.return_statement.Opts
---@field return_values refactor.Variable[]

---@class refactor.extract_func.CodeGeneration
---@field function_declaration {[string]: nil|fun(opts: refactor.extract_func.code_generation.function_declaration.Opts): string}
---@field function_call {[string]: nil|fun(opts: refactor.extract_func.code_generation.function_call.Opts): string}
---@field return_statement {[string]: nil|fun(opts: refactor.extract_func.code_generation.return_statement.Opts): string}

---@class refactor.extract_func.UserCodeGeneration
---@field function_declaration? {[string]: nil|fun(opts: refactor.extract_func.code_generation.function_declaration.Opts): string}
---@field function_call? {[string]: nil|fun(opts: refactor.extract_func.code_generation.function_call.Opts): string}
---@field return_statement? {[string]: nil|fun(opts: refactor.extract_func.code_generation.return_statement.Opts): string}

---@class refactor.OutputFunction
---@field comment TSNode[]?
---@field fn TSNode

---@class refactor.InputFunction
---@field fn TSNode
---@field method boolean?
---@field singleton boolean?
---@field struct_name string?
---@field struct_var_name string?

---@param o refactor.OutputFunction
---@return TSNode
local function choose_output(o)
  return o.comment and o.comment[1] or o.fn
end

---@param in_buf integer
---@param out_buf integer
---@param lang string
---@param selected_range vim.Range
---@return TSNode?
local function get_output_node(in_buf, out_buf, lang, selected_range)
  local is_first_closer = require("refactoring.utils").is_first_closer
  local query_error = require("refactoring.utils").query_error
  local get_output_functions = require("refactoring.utils").get_output_functions

  local lang_tree, err1 = ts.get_parser(out_buf, nil, { error = false })
  if not lang_tree then
    ---@cast err1 -nil
    vim.notify(err1, vim.log.levels.ERROR, { title = "refactoring.nvim" })
    return
  end
  if in_buf ~= out_buf then
    -- TODO: use async parsing
    lang_tree:parse(true)
  end

  local nested_lang_tree ---@type vim.treesitter.LanguageTree?
  if in_buf == out_buf then
    local selected_range_ts =
      { selected_range.start_row, selected_range.start_col, selected_range.end_row, selected_range.end_col }
    nested_lang_tree = lang_tree:language_for_range(selected_range_ts)
  elseif lang_tree:lang() == lang then
    nested_lang_tree = lang_tree
  else
    nested_lang_tree = iter(lang_tree:children()):find(
      ---@param l string
      function(l)
        return l == lang
      end
    )
  end
  if not nested_lang_tree then return end

  local output_function_query = ts.query.get(lang, "refactor_output_function")
  if not output_function_query then return query_error("refactor_output_function", lang) end

  local output_fns = get_output_functions(out_buf, nested_lang_tree, output_function_query)

  if in_buf ~= out_buf and output_fns[#output_fns] then return choose_output(output_fns[#output_fns]) end
  if in_buf ~= out_buf then return end

  local selected_start_pos = pos(selected_range.buf, selected_range.start_row, selected_range.start_col)
  ---@type refactor.OutputFunction|nil
  local selected_output = iter(output_fns)
    :filter(
      ---@param o refactor.OutputFunction
      function(o)
        local n = choose_output(o)
        local n_start = pos(out_buf, n:start())
        return n_start < selected_start_pos
      end
    )
    :fold(
      nil,
      ---@param acc refactor.OutputFunction|nil
      ---@param o refactor.OutputFunction
      function(acc, o)
        if not acc then return o end

        local n = choose_output(o)
        local o_start = pos(out_buf, n:start())
        local acc_n = choose_output(acc)
        local acc_start = pos(out_buf, acc_n:start())

        local is_o_closer = is_first_closer(o_start, acc_start, selected_start_pos)
        if is_o_closer then return o end
        return acc
      end
    )

  if not selected_output then return end

  return choose_output(selected_output)
end

---@param buf integer
---@param nested_lang_tree vim.treesitter.LanguageTree
---@param selected_range vim.Range
---@return refactor.InputFunction?
local function get_input_fn(buf, nested_lang_tree, selected_range)
  local query_error = require("refactoring.utils").query_error
  local get_input_functions = require("refactoring.utils").get_input_functions
  local is_first_closer = require("refactoring.utils").is_first_closer

  local lang = nested_lang_tree:lang()
  local output_function_query = ts.query.get(lang, "refactor_input_function")
  if not output_function_query then return query_error("refactor_input_function", lang) end

  local input_fns = get_input_functions(buf, nested_lang_tree, output_function_query)

  ---@type refactor.InputFunction|nil
  local surrounding_input = iter(input_fns)
    :filter(
      ---@param i refactor.InputFunction
      function(i)
        local n_range = range(buf, i.fn:range())
        return n_range:has(selected_range)
      end
    )
    :fold(
      nil,
      ---@param acc refactor.InputFunction|nil
      ---@param i refactor.InputFunction
      function(acc, i)
        if not acc then return i end

        if i.fn:byte_length() < acc.fn:byte_length() then return i end
        return acc
      end
    )

  if surrounding_input then return surrounding_input end

  local selected_start_pos = pos(selected_range.buf, selected_range.start_row, selected_range.start_col)
  ---@type refactor.InputFunction|nil
  local previous_input = iter(input_fns)
    :filter(
      ---@param i refactor.InputFunction
      function(i)
        local n_start = pos(buf, i.fn:start())
        return n_start < selected_start_pos
      end
    )
    :fold(
      nil,
      ---@param acc refactor.InputFunction|nil
      ---@param i refactor.InputFunction
      function(acc, i)
        if not acc then return i end

        local i_start = pos(buf, i.fn:start())
        local acc_start = pos(buf, acc.fn:start())

        local is_i_closer = is_first_closer(i_start, acc_start, selected_start_pos)
        if is_i_closer then return i end
        return acc
      end
    )
  if not previous_input then return end

  -- We discard this because these information is only correct if input found is surrounding `selected_range`
  previous_input.method = nil
  previous_input.singleton = nil
  previous_input.struct_name = nil
  previous_input.struct_var_name = nil
  return previous_input
end

---@class refactor.Reference
---@field identifier TSNode
---@field type string|{identifier: string}|vim.NIL|nil
---@field reference_type 'read'|'write'
---@field declaration boolean
---@field field boolean
---@field function_call_identifier boolean

---@class refactor.Variable
---@field identifier string
---@field type string|nil

---@class refactor.extract_func.Opts
---@field selected_range vim.Range
---@field in_buf integer
---@field lines string[]
---@field out_buf integer
---@field fn_name string
---@field config refactor.Config

---@param r1 integer
---@param c1 integer
---@param r2 integer
---@param c2 integer
---@return integer
local function cmp_pos(r1, c1, r2, c2)
  if r1 ~= r2 then return r1 > r2 and 1 or -1 end
  if c1 ~= c2 then return c1 > c2 and 1 or -1 end
  return 0
end

---@param buf integer
---@param row integer
---@param col integer
---@return integer, integer
local function to_inclusive_pos(buf, row, col)
  if col > 0 then
    return row, col - 1
  elseif col == 0 and row > 0 then
    local prev_row = row - 1
    return prev_row, #api.nvim_buf_get_lines(buf, prev_row, prev_row + 1, true)[1]
  end
  return row, col
end

---@param buf integer
---@param sr integer
---@param sc integer
---@param er integer
---@param ec integer
---@param target_sr integer
---@param target_sc integer
---@return boolean
local function range_lt_start(buf, sr, sc, er, ec, target_sr, target_sc)
  if cmp_pos(sr, sc, er, ec) ~= -1 then return cmp_pos(er, ec, target_sr, target_sc) ~= 1 end
  local ier, iec = to_inclusive_pos(buf, er, ec)
  return cmp_pos(ier, iec, target_sr, target_sc) == -1
end

---@param buf integer
---@param sr integer
---@param sc integer
---@param er integer
---@param ec integer
---@param target_sr integer
---@param target_sc integer
---@return boolean
local function range_le_start(buf, sr, sc, er, ec, target_sr, target_sc)
  if cmp_pos(sr, sc, er, ec) ~= -1 then return cmp_pos(er, ec, target_sr, target_sc) ~= 1 end
  local ier, iec = to_inclusive_pos(buf, er, ec)
  return cmp_pos(ier, iec, target_sr, target_sc) ~= 1
end

---@param osr integer
---@param osc integer
---@param oer integer
---@param oec integer
---@param outer_empty boolean
---@param isr integer
---@param isc integer
---@param ier integer
---@param iec integer
---@return boolean
local function range_has_range(osr, osc, oer, oec, outer_empty, isr, isc, ier, iec)
  if outer_empty then return false end
  if cmp_pos(isr, isc, ier, iec) ~= -1 then
    if cmp_pos(osr, osc, ier, iec) ~= -1 or cmp_pos(oer, oec, isr, isc) ~= 1 then return false end
  end
  return cmp_pos(osr, osc, isr, isc) ~= 1 and cmp_pos(oer, oec, ier, iec) ~= -1
end

---@param opts refactor.extract_func.Opts
local function extract_func(opts)
  local apply_text_edits = require("refactoring.utils").apply_text_edits
  local code_gen_error = require("refactoring.utils").code_gen_error
  local indent = require("refactoring.utils").indent
  local get_declarations_by_scope = require("refactoring.utils").get_declarations_by_scope
  local scopes_for_range = require("refactoring.utils").scopes_for_range
  local get_declaration_scope = require("refactoring.utils").get_declaration_scope
  local get_references = require("refactoring.utils").get_references
  local get_scopes = require("refactoring.utils").get_scopes
  local query_error = require("refactoring.utils").query_error

  local code_generation = opts.config.refactor.extract_func.code_generation

  local selected_range = opts.selected_range
  local in_buf = opts.in_buf
  local lines = opts.lines
  local out_buf = opts.out_buf
  local fn_name = opts.fn_name

  local lang_tree, err1 = ts.get_parser(in_buf, nil, { error = false })
  if not lang_tree then
    ---@cast err1 -nil
    vim.notify(err1, vim.log.levels.ERROR, { title = "refactoring.nvim" })
    return
  end
  -- TODO: use async parsing
  lang_tree:parse(true)
  local selected_range_ts =
    { selected_range.start_row, selected_range.start_col, selected_range.end_row, selected_range.end_col }
  local nested_lang_tree = lang_tree:language_for_range(selected_range_ts)
  local lang = nested_lang_tree:lang()
  local reference_query = ts.query.get(lang, "refactor_reference")
  if not reference_query then return query_error("refactor_reference", lang) end
  local scope_query = ts.query.get(lang, "refactor_scope")
  if not scope_query then return query_error("refactor_scope", lang) end

  local input_fn = get_input_fn(in_buf, nested_lang_tree, selected_range)
  -- TODO: maybe use a different type? `input_fn.fn` is no needed after `get_input_fn`
  if not input_fn then input_fn = {} end
  local output_node = get_output_node(in_buf, out_buf, lang, selected_range)

  local output_range ---@type vim.Range
  if output_node then
    local output_start = pos(in_buf, output_node:start())
    local row, col = output_start:to_extmark()
    output_range = range.extmark(out_buf, row, col, row, col)
  elseif in_buf == out_buf then
    -- TODO: Is this a good default possition when in_buf == out_buf? Which could be a better one?
    output_range = range(
      selected_range.buf,
      selected_range.start_row,
      selected_range.start_col,
      selected_range.start_row,
      selected_range.start_col
    )
  else
    -- TODO: Is this a good default possition when in_buf ~= out_buf? Which could be a better one?
    output_range = range.extmark(out_buf, 0, 0, 0, 0)
  end

  local references = get_references(in_buf, nested_lang_tree, reference_query)
  local scopes = get_scopes(in_buf, nested_lang_tree, scope_query)

  local scopes_for_selected_range = scopes_for_range(in_buf, scopes, selected_range)
  ---@type {[refactor.Scope]: boolean}
  local scopes_for_selected_range_set = {}
  for i = 1, #scopes_for_selected_range do
    scopes_for_selected_range_set[scopes_for_selected_range[i]] = true
  end

  local declarations = {}
  local typed_references = {}
  for i = 1, #references do
    local r = references[i]
    if r.declaration then declarations[#declarations + 1] = r end
    if r.type ~= nil and r.type ~= vim.NIL then typed_references[#typed_references + 1] = r end
  end

  local declarations_by_scope = get_declarations_by_scope(references, scopes, in_buf)

  local sel_srow = selected_range.start_row
  local sel_scol = selected_range.start_col
  local sel_erow = selected_range.end_row
  local sel_ecol = selected_range.end_col
  local sel_empty = cmp_pos(sel_srow, sel_scol, sel_erow, sel_ecol) ~= -1
  local sel_inc_erow, sel_inc_ecol = sel_erow, sel_ecol
  if not sel_empty then sel_inc_erow, sel_inc_ecol = to_inclusive_pos(selected_range.buf, sel_erow, sel_ecol) end
  local out_srow = output_range.start_row
  local out_scol = output_range.start_col

  ---@type {[refactor.Reference]: string}
  local ref_text_cache = {}
  ---@param r refactor.Reference
  ---@return string
  local function get_ref_text(r)
    local text = ref_text_cache[r]
    if text == nil then
      text = ts.get_node_text(r.identifier, in_buf)
      ref_text_cache[r] = text
    end
    return text
  end

  if #typed_references > 1 then
    table.sort(
      typed_references,
      ---@param a refactor.Reference
      ---@param b refactor.Reference
      function(a, b)
        local a_range = range(in_buf, a.identifier:range())
        local b_range = range(in_buf, b.identifier:range())

        return a_range < b_range
      end
    )
  end

  ---@type {[refactor.Scope]: {scope: refactor.Scope, types: {[string]: string|{identifier: string}}}}
  local types_by_scope_up_to_selected_range_end = {}
  for i = 1, #typed_references do
    local r = typed_references[i]
    local srow, scol, erow, ecol = r.identifier:range()
    if cmp_pos(srow, scol, sel_erow, sel_ecol) <= 0 and cmp_pos(erow, ecol, sel_erow, sel_ecol) <= 0 then
      local declaration_scope = get_declaration_scope(declarations_by_scope, scopes, r, in_buf)
      if declaration_scope and scopes_for_selected_range_set[declaration_scope] then
        local entry = types_by_scope_up_to_selected_range_end[declaration_scope]
        if not entry then
          entry = { scope = declaration_scope, types = {} }
          types_by_scope_up_to_selected_range_end[declaration_scope] = entry
        end
        entry.types[get_ref_text(r)] = r.type
      end
    end
  end

  ---@type {scope: refactor.Scope, types: {[string]: string|{identifier: string}}}[]
  local types_with_scope_up_to_selected_range_end = vim.tbl_values(types_by_scope_up_to_selected_range_end)
  table.sort(types_with_scope_up_to_selected_range_end, function(a, b)
    local a_range = range(in_buf, a.scope.scope[1]:range())
    local b_range = range(in_buf, b.scope.scope[1]:range())

    return a_range < b_range
  end)
  ---@type {[string]: string|{identifier: string}}[]
  local scoped_types_up_to_selected_range_end = iter(types_with_scope_up_to_selected_range_end)
    :map(
      ---@param a {scope: refactor.Scope, types: {[string]: string|{identifier: string}}}
      function(a)
        return a.types
      end
    )
    :totable()
  -- TODO: check if this should rev or not. In either case, remove it and
  -- change the sorting above. But I'm using oposite sorting orders here and
  -- below, so double check this logic
  iter(scoped_types_up_to_selected_range_end):rev():each(
    ---@param t {[string]: string|{identifier: string}}
    function(t)
      for identifier, identifier_type in pairs(t) do
        if type(identifier_type) == "table" then
          ---@type {[string]: string|{identifier: string}}
          local types = iter(scoped_types_up_to_selected_range_end):find(
            ---@param types {[string]: string|{identifier: string}}
            function(types)
              return types[identifier_type.identifier] ~= nil
            end
          )
          local type = types and types[identifier_type.identifier]
          -- TODO: check for recursive variable references or
          -- something like that?
          t[identifier] = type
        end
      end
    end
  )
  -- TODO: actually, not all types will be string at this point.
  -- Actuallyx2, they will be if I resolve the types in the correct order
  ---@cast scoped_types_up_to_selected_range_end{[string]: string}[]

  ---@param identifier string
  ---@return refactor.Variable
  local function identifier_to_variable(identifier)
    local var_type = nil
    for i = 1, #scoped_types_up_to_selected_range_end do
      local t = scoped_types_up_to_selected_range_end[i][identifier]
      if t ~= nil then
        var_type = t
        break
      end
    end
    return {
      identifier = identifier,
      type = var_type,
    }
  end

  ---@type refactor.Variable[]
  local variables_inside_selected_range = {}
  ---@type {[string]: boolean}
  local seen_vars_inside = {}
  ---@type {[string]: boolean}
  local write_identifiers_inside_selected_range = {}
  for i = 1, #references do
    local r = references[i]
    local srow, scol, erow, ecol = r.identifier:range()
    if range_has_range(sel_srow, sel_scol, sel_erow, sel_ecol, sel_empty, srow, scol, erow, ecol) then
      local identifier = get_ref_text(r)
      if not seen_vars_inside[identifier] then
        seen_vars_inside[identifier] = true
        variables_inside_selected_range[#variables_inside_selected_range + 1] = identifier_to_variable(identifier)
      end
      if r.reference_type == "write" then write_identifiers_inside_selected_range[identifier] = true end
    end
  end

  ---@type {[string]: boolean}
  local declarations_inside_selected_range = {}
  ---@type {[string]: boolean}
  local declarations_after_selected_range = {}
  for i = 1, #declarations do
    local d = declarations[i]
    local srow, scol, erow, ecol = d.identifier:range()
    if range_has_range(sel_srow, sel_scol, sel_erow, sel_ecol, sel_empty, srow, scol, erow, ecol) then
      declarations_inside_selected_range[get_ref_text(d)] = true
    end
    if cmp_pos(sel_inc_erow, sel_inc_ecol, srow, scol) ~= 1 then
      declarations_after_selected_range[get_ref_text(d)] = true
    end
  end

  ---@type {[string]: boolean}
  local candidate_arg_identifiers = {}
  local has_candidate_args = false
  for i = 1, #variables_inside_selected_range do
    local identifier = variables_inside_selected_range[i].identifier
    if not declarations_inside_selected_range[identifier] then
      candidate_arg_identifiers[identifier] = true
      has_candidate_args = true
    end
  end

  ---@type {[string]: boolean}
  local declarations_before_output_range = {}
  ---@type {[string]: boolean}
  local declarations_before_selected_range = {}
  if has_candidate_args then
    for i = 1, #declarations do
      local d = declarations[i]
      local srow, scol, erow, ecol = d.identifier:range()
      local before_output = range_le_start(in_buf, srow, scol, erow, ecol, out_srow, out_scol)
      local before_selected = range_lt_start(in_buf, srow, scol, erow, ecol, sel_srow, sel_scol)
      if before_output or before_selected then
        local identifier = get_ref_text(d)
        if candidate_arg_identifiers[identifier] then
          local declaration_scope = get_declaration_scope(declarations_by_scope, scopes, d, in_buf)
          if declaration_scope and scopes_for_selected_range_set[declaration_scope] then
            if before_output then declarations_before_output_range[identifier] = true end
            if before_selected then declarations_before_selected_range[identifier] = true end
          end
        end
      end
    end
  end

  ---@type refactor.Variable[]
  local args = {}
  for i = 1, #variables_inside_selected_range do
    local v = variables_inside_selected_range[i]
    -- TODO: not only check if there are declarations inside the extracted
    -- range. Check if the first usage of the identifier is after the end
    -- of the first declaration inside the extracted range
    if
      not declarations_inside_selected_range[v.identifier]
      and not declarations_before_output_range[v.identifier]
      and declarations_before_selected_range[v.identifier]
    then
      args[#args + 1] = v
    end
  end

  ---@type refactor.Variable[]
  local return_values = {}
  if next(write_identifiers_inside_selected_range) ~= nil then
    ---@type {[string]: boolean}
    local seen_returns = {}
    for i = 1, #references do
      local r = references[i]
      local srow, scol = r.identifier:start()
      local is_after
      if sel_empty then
        is_after = cmp_pos(sel_erow, sel_ecol, srow, scol) ~= 1
      else
        is_after = cmp_pos(sel_inc_erow, sel_inc_ecol, srow, scol) == -1
      end
      if is_after then
        local identifier = get_ref_text(r)
        if
          write_identifiers_inside_selected_range[identifier]
          and not declarations_after_selected_range[identifier]
          and not seen_returns[identifier]
        then
          local declaration_scope = get_declaration_scope(declarations_by_scope, scopes, r, in_buf)
          if declaration_scope and scopes_for_selected_range_set[declaration_scope] then
            -- TODO: I should actually check if the declaration if before and has
            -- the same scope as the write_declaration before taking it into
            -- account
            seen_returns[identifier] = true
            return_values[#return_values + 1] = identifier_to_variable(identifier)
          end
        end
      end
    end
  end

  local expandtab = vim.bo[out_buf].expandtab

  local body = table.concat(lines, "\n")
  local body_indent ---@type integer
  body, body_indent = indent(expandtab, 0, body)
  local get_return_statement = code_generation.return_statement[lang]
  if not get_return_statement then return code_gen_error("return_statement", lang) end
  local get_function_declaration = code_generation.function_declaration[lang]
  if not get_function_declaration then return code_gen_error("function_declaration", lang) end
  local get_function_call = code_generation.function_call[lang]
  if not get_function_call then return code_gen_error("function_call", lang) end
  if #return_values > 0 then
    -- TODO: instead, create two statements: one to declare all variables
    -- declared inside on the body of the function and also returned, a second
    -- one to call the function **without** declaring any of the variables,
    -- only assigning to them
    local return_statement = get_return_statement {
      return_values = return_values,
    }
    body = body .. return_statement
  end
  local indent_width = vim.bo[in_buf].shiftwidth > 0 and vim.bo[in_buf].shiftwidth or vim.bo[in_buf].tabstop
  body = indent(expandtab, expandtab and 1 * indent_width or 1, body)
  local function_declaration = get_function_declaration {
    args = args,
    body = body,
    name = fn_name,
    return_values = return_values,
    method = input_fn.method,
    singleton = input_fn.singleton,
    struct_name = input_fn.struct_name,
    struct_var_name = input_fn.struct_var_name,
  } .. "\n\n"
  function_declaration = vim.text.indent((input_fn.method and 1 or 0) * indent_width, function_declaration)
  if not expandtab then function_declaration:gsub("^(%s+)", function(spaces)
    return ("\t"):rep(#spaces)
  end) end
  local function_call = get_function_call {
    args = args,
    name = fn_name,
    return_values = return_values,
    method = input_fn.method,
    struct_var_name = input_fn.struct_var_name,
  }
  function_call = indent(expandtab, body_indent, function_call)

  ---@type {[integer]: refactor.TextEdit[]}
  local text_edits_by_buf = {}
  text_edits_by_buf[in_buf] = {}
  table.insert(text_edits_by_buf[in_buf], { range = selected_range, lines = vim.split(function_call, "\n") })

  local function_definition_lines = vim.split(function_declaration, "\n")
  if input_fn.method then
    -- NOTE: treesitter nodes don't include whitespace. So, output region's
    -- first line it's (probably) already indented
    function_definition_lines[1] = indent(expandtab, 0, function_definition_lines[1])

    -- NOTE: `vim.text.indent` doesn't add indent for empty lines, but we are
    -- inserting text before already indented lines, so we'll remove their
    -- indentation if we don't do it manually
    local last_line_indent = expandtab and (" "):rep(indent_width) or "\t"
    local length = #function_definition_lines
    function_definition_lines[length] = function_definition_lines[length] .. last_line_indent
  end
  text_edits_by_buf[out_buf] = text_edits_by_buf[out_buf] or {}
  table.insert(text_edits_by_buf[out_buf], {
    range = output_range,
    lines = function_definition_lines,
  })
  apply_text_edits(text_edits_by_buf)

  if opts.config.show_success_message then
    vim.notify("Function extracted", vim.log.levels.INFO, { title = "refactoring.nvim" })
  end

  -- TODO: maybe use snippets to expand the generated function and navigate
  -- through type placeholders? Although, that won't work for multiple text
  -- edits, snippets work for a single text edit. So, maybe use set the qf list
  -- (optionally) to the locations that should be edited?
end

---@param range_type 'v' | 'V' | ''
---@param config refactor.Config
M.extract_func = function(range_type, config)
  local get_selected_range = require("refactoring.utils").get_selected_range
  local input = require("refactoring.utils").input

  local opts = config.refactor.extract_func

  local buf = api.nvim_get_current_buf()
  local selected_range = get_selected_range(buf, range_type)
  local lines = vim.fn.getregion(vim.fn.getpos "'[", vim.fn.getpos "']", { type = range_type })

  local task = async.run(function()
    local fn_name = opts.input and table.remove(opts.input, 1) or input { prompt = "Function name: " }
    if not fn_name then return end

    extract_func {
      in_buf = buf,
      out_buf = buf,
      selected_range = selected_range,
      lines = lines,
      fn_name = fn_name,
      config = config,
    }
  end)
  task:raise_on_error()
  if opts.preview_ns then task:wait() end
end

---@param range_type 'v' | 'V' | ''
---@param config refactor.Config
M.extract_func_to_file = function(range_type, config)
  local get_selected_range = require("refactoring.utils").get_selected_range
  local input = require("refactoring.utils").input

  local opts = config.refactor.extract_func

  local buf = api.nvim_get_current_buf()
  local selected_range = get_selected_range(buf, range_type)
  local lines = vim.fn.getregion(vim.fn.getpos "'[", vim.fn.getpos "']", { type = range_type })

  local task = async.run(function()
    local file_name = opts.input and table.remove(opts.input)
      or input {
        prompt = "New file name: ",
        completion = "file",
        default = vim.fn.expand "%:.:h" .. "/",
      }
    if not file_name then return end
    local fn_name = opts.input and table.remove(opts.input) or input { prompt = "Function name: " }
    if not fn_name then return end

    -- TODO: open the buffer somehow (configurable?) or give feedback to the
    -- user somehow?
    local out_buf = vim.fn.bufadd(file_name)
    if not api.nvim_buf_is_loaded(out_buf) then vim.fn.bufload(out_buf) end
    if not vim.bo[out_buf].buflisted then vim.bo[out_buf].buflisted = true end

    extract_func {
      in_buf = buf,
      out_buf = out_buf,
      selected_range = selected_range,
      lines = lines,
      fn_name = fn_name,
      config = config,
    }
  end)
  task:raise_on_error()
  if opts.preview_ns then task:wait() end
end

return M
