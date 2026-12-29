local api = vim.api
local async = vim.async or require "async"
local range = vim.range
local pos = vim.pos
local lsp = vim.lsp
local iter = vim.iter
local ts = vim.treesitter

local M = {}

---@class refactor.TextEdit
---@field range vim.Range
---@field lines string[]

---@param text_edits_by_buf {[integer]: refactor.TextEdit[]}
function M.apply_text_edits(text_edits_by_buf)
  for buf, text_edits in pairs(text_edits_by_buf) do
    table.sort(text_edits, function(a, b)
      return a.range > b.range
    end)

    for _, text_edit in ipairs(text_edits) do
      local srow, scol, erow, ecol = text_edit.range:to_extmark()
      api.nvim_buf_set_text(buf, srow, scol, erow, ecol, text_edit.lines)
    end
  end
end

---@type async fun(opts: table): string
M.input = async.wrap(2, function(opts, cb)
  vim.ui.input(opts, cb)
end)

---@type async fun(items: any[], opts: table)
M.select = async.wrap(3, function(items, opts, on_choice)
  vim.ui.select(items, opts, on_choice)
end)

---@param missing_code_gen string
---@param lang string
function M.code_gen_error(missing_code_gen, lang)
  vim.notify(
    ("There's no `%s` code generation defined for language %s"):format(missing_code_gen, lang),
    vim.log.levels.ERROR,
    { title = "refactoring.nvim" }
  )
end

---@param missing_query string
---@param lang string
function M.query_error(missing_query, lang)
  vim.notify(
    ("There is no `%s` query file for language %s"):format(missing_query, lang),
    vim.log.levels.ERROR,
    { title = "refactoring.nvim" }
  )
end

---@param lang string
function M.commentstring_error(lang)
  vim.notify(
    ("Couldn't get the 'commentstring' for language %s"):format(lang),
    vim.log.levels.ERROR,
    { title = "refactoring.nvim" }
  )
end

-- NOTE: the indent logic in `vim.text.indent` counts each char as 1 indent
-- level. the indent logic in `vim.fn.indent` takes into account `expandtab`,
-- `tabstop` and `shiftwidth`.
---@param expandtab boolean
---@param size integer
---@param text string
---@param opts {expandtab: number}?
function M.indent(expandtab, size, text, opts)
  local indented, previous_size = vim.text.indent(size, text, opts)

  if not expandtab then
    indented = indented:gsub("^( +)", function(spaces)
      return ("\t"):rep(#spaces)
    end)
    indented = indented:gsub("\n( +)", function(spaces)
      return "\n" .. ("\t"):rep(#spaces)
    end)
  end
  return indented, previous_size
end

local cached_definitions ---@type vim.quickfix.entry[]|nil
---@type async fun(): vim.quickfix.entry[]
M.get_lsp_definitions = async.wrap(2, function(is_preview, cb)
  if cached_definitions then return cb(cached_definitions) end

  lsp.buf.definition {
    on_list = function(args)
      if is_preview then cached_definitions = args.items end
      api.nvim_create_autocmd("CmdlineLeave", {
        group = api.nvim_create_augroup("refactoring-definitions-cache", { clear = true }),
        once = true,
        callback = function()
          cached_definitions = nil
        end,
      })

      cb(args.items)
    end,
  }
end)

local cached_references ---@type vim.quickfix.entry[]|nil
---@type async fun(): vim.quickfix.entry[]
M.get_lsp_references = async.wrap(2, function(is_preview, cb)
  if cached_references then return cb(cached_references) end

  lsp.buf.references({
    includeDeclaration = false,
  }, {
    on_list = function(args)
      if is_preview then cached_references = args.items end
      api.nvim_create_autocmd("CmdlineLeave", {
        group = api.nvim_create_augroup("refactoring-references-cache", { clear = true }),
        once = true,
        callback = function()
          cached_references = nil
        end,
      })

      cb(args.items)
    end,
  })
end)

-- TODO: maybe move all scope/reference related functions into a diferent file

---@class refactor.ScopeIndex
---@field buf integer
---@field n integer
---@field n_scopes integer
---@field has_multi_node boolean
---@field start_pos vim.Pos[]
---@field pmax_end vim.Pos[]
---@field scope_range vim.Range[]
---@field byte_len integer[]
---@field scope refactor.Scope[]
---@field scope_idx integer[]
---@field node_idx integer[]
---@field sort_row {[refactor.Scope]: integer}
---@field sort_col {[refactor.Scope]: integer}
---@field sort_col_plus_bytes {[refactor.Scope]: integer}

---@type {[refactor.Scope[]]: refactor.ScopeIndex}
local scope_index_cache = setmetatable({}, { __mode = "k" })

---@param buf integer
---@param scopes refactor.Scope[]
---@return refactor.ScopeIndex
local function get_scope_index(buf, scopes)
  local n_scopes = #scopes
  local cached = scope_index_cache[scopes]
  if cached and cached.buf == buf and cached.n_scopes == n_scopes then return cached end

  local raw = {}
  local sort_row = {}
  local sort_col = {}
  local sort_col_plus_bytes = {}
  local has_multi_node = false
  local count = 0

  for scope_idx = 1, n_scopes do
    local si = scopes[scope_idx]
    local nodes = si.scope
    if nodes and #nodes > 0 then
      if #nodes > 1 then has_multi_node = true end
      local sr, sc, sb = nodes[1]:start()
      sort_row[si] = sr
      sort_col[si] = sc
      sort_col_plus_bytes[si] = sc + sb

      for node_idx = 1, #nodes do
        local s = nodes[node_idx]
        local srow, scol, erow, ecol = s:range()
        local sp = pos(buf, srow, scol)
        local ep = pos(buf, erow, ecol)
        count = count + 1
        raw[count] = {
          scope = si,
          scope_idx = scope_idx,
          node_idx = node_idx,
          start_pos = sp,
          end_pos = ep,
          scope_range = range(sp, ep),
          byte_len = s:byte_length(),
        }
      end
    end
  end

  table.sort(raw, function(a, b)
    if a.start_pos ~= b.start_pos then return a.start_pos < b.start_pos end
    if a.scope_idx ~= b.scope_idx then return a.scope_idx < b.scope_idx end
    return a.node_idx < b.node_idx
  end)

  local start_pos = {}
  local pmax_end = {}
  local scope_range = {}
  local byte_len = {}
  local scope = {}
  local scope_idx = {}
  local node_idx = {}

  local max_end ---@type vim.Pos|nil
  for i = 1, count do
    local e = raw[i]
    start_pos[i] = e.start_pos
    scope_range[i] = e.scope_range
    byte_len[i] = e.byte_len
    scope[i] = e.scope
    scope_idx[i] = e.scope_idx
    node_idx[i] = e.node_idx

    if not max_end or e.end_pos > max_end then max_end = e.end_pos end
    pmax_end[i] = max_end
  end

  ---@type refactor.ScopeIndex
  local index = {
    buf = buf,
    n = count,
    n_scopes = n_scopes,
    has_multi_node = has_multi_node,
    start_pos = start_pos,
    pmax_end = pmax_end,
    scope_range = scope_range,
    byte_len = byte_len,
    scope = scope,
    scope_idx = scope_idx,
    node_idx = node_idx,
    sort_row = sort_row,
    sort_col = sort_col,
    sort_col_plus_bytes = sort_col_plus_bytes,
  }
  scope_index_cache[scopes] = index
  return index
end

---@param buf integer
---@param index refactor.ScopeIndex
---@param inner_range vim.Range
---@return refactor.Scope|nil
local function smaller_containing_scope_indexed(buf, index, inner_range)
  local n = index.n
  if n == 0 then return nil end

  local inner_start = pos(buf, inner_range.start_row, inner_range.start_col)
  local inner_end = pos(buf, inner_range.end_row, inner_range.end_col)
  local lo = vim.list.bisect(index.pmax_end, inner_end)
  local hi = vim.list.bisect(index.start_pos, inner_start, { bound = "upper" })
  if lo >= hi then return nil end

  local scope_range = index.scope_range
  local byte_len = index.byte_len
  local scope = index.scope
  local scope_idx = index.scope_idx

  if not index.has_multi_node then
    local best_scope = nil
    local best_len = nil
    local best_idx = nil
    for i = lo, hi - 1 do
      if scope_range[i]:has(inner_range) then
        local len = byte_len[i]
        local idx = scope_idx[i]
        if not best_scope or len < best_len or (len == best_len and idx < best_idx) then
          best_scope = scope[i]
          best_len = len
          best_idx = idx
        end
      end
    end
    return best_scope
  end

  local node_idx = index.node_idx
  local matched_node_idx = {}
  local matched_len = {}
  local matched_scopes = {}
  local matched_scope_idx = {}
  local matched_count = 0

  for i = lo, hi - 1 do
    if scope_range[i]:has(inner_range) then
      local si = scope[i]
      local nidx = node_idx[i]
      local prev_nidx = matched_node_idx[si]
      if not prev_nidx then
        matched_count = matched_count + 1
        matched_scopes[matched_count] = si
        matched_scope_idx[matched_count] = scope_idx[i]
        matched_node_idx[si] = nidx
        matched_len[si] = byte_len[i]
      elseif nidx < prev_nidx then
        matched_node_idx[si] = nidx
        matched_len[si] = byte_len[i]
      end
    end
  end

  local best_scope = nil
  local best_len = nil
  local best_idx = nil
  for i = 1, matched_count do
    local si = matched_scopes[i]
    local len = matched_len[si]
    local idx = matched_scope_idx[i]
    if not best_scope or len < best_len or (len == best_len and idx < best_idx) then
      best_scope = si
      best_len = len
      best_idx = idx
    end
  end
  return best_scope
end

---@alias refactor.declarations_by_scope {[refactor.Scope]: {[string]: refactor.Reference[]}}

---@param references refactor.Reference[]
---@param scopes refactor.Scope[]
---@param buf integer
---@return refactor.declarations_by_scope
function M.get_declarations_by_scope(references, scopes, buf)
  local index = get_scope_index(buf, scopes)
  ---@type refactor.declarations_by_scope
  local declarations_by_scope = {}

  for i = 1, #references do
    local d = references[i]
    if d.declaration then
      local d_range = range(buf, d.identifier:range())
      local scope = smaller_containing_scope_indexed(buf, index, d_range)
      local identifier = ts.get_node_text(d.identifier, buf)
      assert(scope)
      local scope_declarations = declarations_by_scope[scope]
      if not scope_declarations then
        scope_declarations = {}
        declarations_by_scope[scope] = scope_declarations
      end
      local identifier_declarations = scope_declarations[identifier]
      if not identifier_declarations then
        identifier_declarations = {}
        scope_declarations[identifier] = identifier_declarations
      end
      table.insert(identifier_declarations, d)
    end
  end

  return declarations_by_scope
end

---@param declarations_by_scope refactor.declarations_by_scope
---@param all_scopes refactor.Scope[]
---@param reference refactor.Reference
---@param buf integer
---@return refactor.Scope|nil
function M.get_declaration_scope(declarations_by_scope, all_scopes, reference, buf)
  local index = get_scope_index(buf, all_scopes)
  if index.n == 0 then return nil end

  local reference_range = range(buf, reference.identifier:range())
  local reference_start = pos(buf, reference_range.start_row, reference_range.start_col)
  local reference_end = pos(buf, reference_range.end_row, reference_range.end_col)
  local lo_pos, hi_pos = reference_start, reference_end
  if reference_end < reference_start then lo_pos, hi_pos = reference_end, reference_start end

  local lo = vim.list.bisect(index.pmax_end, lo_pos)
  local hi = vim.list.bisect(index.start_pos, hi_pos, { bound = "upper" })
  if lo >= hi then return nil end

  local identifier = ts.get_node_text(reference.identifier, buf)
  local scope_range = index.scope_range
  local scope = index.scope
  local has_multi_node = index.has_multi_node
  local seen = has_multi_node and {} or nil
  local scopes_for_reference = nil
  local match_count = 0

  for i = lo, hi - 1 do
    local si = scope[i]
    local scope_declarations = declarations_by_scope[si]
    if scope_declarations and scope_declarations[identifier] and (not seen or not seen[si]) then
      local sr = scope_range[i]
      if sr:has(reference_start) or sr:has(reference_end) or reference_range:has(sr) then
        if seen then seen[si] = true end
        match_count = match_count + 1
        if not scopes_for_reference then
          scopes_for_reference = { si }
        else
          scopes_for_reference[match_count] = si
        end
      end
    end
  end

  if not scopes_for_reference then return nil end

  if match_count > 1 then
    local sort_row = index.sort_row
    local sort_col = index.sort_col
    local sort_col_plus_bytes = index.sort_col_plus_bytes
    table.sort(scopes_for_reference, function(a, b)
      local a_row = sort_row[a]
      local b_row = sort_row[b]
      if a_row ~= b_row then return a_row > b_row end

      return (sort_col[a] > sort_col[b] or sort_col_plus_bytes[a] > sort_col_plus_bytes[b])
    end)
  end

  return iter(scopes_for_reference):find(
    ---@param si refactor.Scope
    function(si)
      local scope_declarations = declarations_by_scope[si]
      if not scope_declarations then return end
      local identifier_declarations = scope_declarations[identifier]
      if not identifier_declarations then return end

      return iter(identifier_declarations)
        :filter(
          ---@param d refactor.Reference
          function(d)
            local d_start = pos(buf, d.identifier:start())
            return reference_start >= d_start
          end
        )
        :fold(
          nil,
          ---@param acc refactor.Reference|nil
          ---@param d refactor.Reference
          function(acc, d)
            if not acc then return d end

            local d_start = pos(buf, d.identifier:start())
            local acc_start = pos(buf, d.identifier:start())

            local is_d_closer = M.is_first_closer(d_start, acc_start, reference_start)
            if is_d_closer then return d end
            return acc
          end
        )
    end
  )
end

---@param first vim.Pos
---@param second vim.Pos
---@param position vim.Pos
---@return boolean
function M.is_first_closer(first, second, position)
  local first_row_distance = math.abs(first.row - position.row)
  local second_row_distance = math.abs(second.row - position.row)
  if second_row_distance < first_row_distance then return false end

  local first_col_distance = math.abs(first.col - position.col)
  local second_col_distance = math.abs(second.col - position.col)
  if second_row_distance == first_row_distance and second_col_distance < first_col_distance then return false end
  return true
end

---@param buf integer
---@param all_scopes refactor.Scope[]
---@param reference_range vim.Range
---@return refactor.Scope[]
function M.scopes_for_range(buf, all_scopes, reference_range)
  local index = get_scope_index(buf, all_scopes)
  if index.n == 0 then return {} end

  local reference_start = pos(buf, reference_range.start_row, reference_range.start_col)
  local reference_end = pos(buf, reference_range.end_row, reference_range.end_col)
  local lo_pos, hi_pos = reference_start, reference_end
  if reference_end < reference_start then lo_pos, hi_pos = reference_end, reference_start end

  local lo = vim.list.bisect(index.pmax_end, lo_pos)
  local hi = vim.list.bisect(index.start_pos, hi_pos, { bound = "upper" })
  if lo >= hi then return {} end

  local scope_range = index.scope_range
  local scope = index.scope
  local scope_idx = index.scope_idx
  local has_multi_node = index.has_multi_node
  local seen = has_multi_node and {} or nil
  local matched_indices = {}
  local count = 0

  for i = lo, hi - 1 do
    local si = scope[i]
    if not seen or not seen[si] then
      local sr = scope_range[i]
      if sr:has(reference_start) or sr:has(reference_end) or reference_range:has(sr) then
        if seen then seen[si] = true end
        count = count + 1
        matched_indices[count] = scope_idx[i]
      end
    end
  end

  if count > 1 then table.sort(matched_indices) end
  local result = {}
  for i = 1, count do
    result[i] = all_scopes[matched_indices[i]]
  end
  return result
end

---@param buf integer
---@param range_type 'v' | 'V' | ''
---@return vim.Range
function M.get_selected_range(buf, range_type)
  local range_start = api.nvim_buf_get_mark(buf, "[")
  range_start[1] = range_start[1] - 1
  local range_end = api.nvim_buf_get_mark(buf, "]")
  range_end[1] = range_end[1] - 1
  range_end[2] = range_end[2] + 1
  if range_type == "V" then
    range_start[2] = 0
    range_end[2] = #api.nvim_buf_get_lines(buf, range_end[1], range_end[1] + 1, true)[1]
  end

  return range(buf, range_start[1], range_start[2], range_end[1], range_end[2])
end

---@param buf integer
---@param nested_lang_tree vim.treesitter.LanguageTree
---@param query vim.treesitter.Query
---@return refactor.DebugPathSegment[]
function M.get_debug_path_segments(buf, nested_lang_tree, query)
  ---@type refactor.DebugPathSegment[]
  local debug_path_segments = {}

  for _, tree in ipairs(nested_lang_tree:trees()) do
    for _, match, metadata in query:iter_matches(tree:root(), buf) do
      for capture_id, nodes in pairs(match) do
        local name = query.captures[capture_id]
        if name == "debug_path_segment" then
          for i, node in ipairs(nodes) do
            local text = type(metadata.text) == "string" and metadata.text
              or ts.get_node_text(match[metadata.text][i], buf)
            table.insert(
              debug_path_segments,
              { debug_path_segment = node, text = text, metadata = metadata[capture_id] }
            )
          end
        end
      end
    end
  end

  return debug_path_segments
end

---@param buf integer
---@param nested_lang_tree vim.treesitter.LanguageTree
---@param query vim.treesitter.Query
---@return refactor.OutputStatement[]
function M.get_output_statements(buf, nested_lang_tree, query)
  ---@type refactor.OutputStatement[]
  local output_statements = {}

  for _, tree in ipairs(nested_lang_tree:trees()) do
    for _, match, metadata in query:iter_matches(tree:root(), buf) do
      local output_statement ---@type nil|refactor.OutputStatement
      if metadata then
        output_statement = output_statement or {}
        output_statement.inside_only = metadata.inside_only
      end
      for capture_id, nodes in pairs(match) do
        local name = query.captures[capture_id]

        if name == "output_statement" then
          output_statement = output_statement or {}
          output_statement.output_statement = nodes[1]
        elseif name == "output_statement.inside" then
          output_statement = output_statement or {}
          output_statement.inside = nodes[1]
        end
      end

      if output_statement then table.insert(output_statements, output_statement) end
    end
  end

  return output_statements
end

---@param buf integer
---@param nested_lang_tree vim.treesitter.LanguageTree
---@param query vim.treesitter.Query
---@return refactor.Reference[]
function M.get_references(buf, nested_lang_tree, query)
  ---@type refactor.Reference[]
  local references = {}

  for _, tree in ipairs(nested_lang_tree:trees()) do
    for _, match, metadata in query:iter_matches(tree:root(), buf) do
      for capture_id, nodes in pairs(match) do
        local name = query.captures[capture_id]

        if name == "reference.identifier" then
          for i, node in ipairs(nodes) do
            table.insert(references, {
              identifier = node,
              reference_type = metadata.reference_type,
              type = metadata.types and metadata.types[i],
              declaration = metadata.declaration,
              field = metadata.field,
              function_call_identifier = metadata.function_call_identifier,
            })
          end
        end
      end
    end
  end

  return references
end

---@param buf integer
---@param nested_lang_tree vim.treesitter.LanguageTree
---@param query vim.treesitter.Query
---@return refactor.Scope[]
function M.get_scopes(buf, nested_lang_tree, query)
  ---@type refactor.Scope[]
  local scopes = {}

  for _, tree in ipairs(nested_lang_tree:trees()) do
    for _, match in query:iter_matches(tree:root(), buf) do
      local scope ---@type refactor.Scope|nil
      for capture_id, nodes in pairs(match) do
        local name = query.captures[capture_id]

        if name == "scope" then
          scope = scope or {}
          scope.scope = nodes
        elseif name == "scope.inside" then
          scope = scope or {}
          scope.inside = nodes
        end
      end
      if scope then table.insert(scopes, scope) end
    end
  end

  return scopes
end

---@param buf integer
---@param nested_lang_tree vim.treesitter.LanguageTree
---@param query vim.treesitter.Query
---@return TSNode[]
function M.get_comments(buf, nested_lang_tree, query)
  ---@type TSNode[]
  local comments = {}

  for _, tree in ipairs(nested_lang_tree:trees()) do
    for _, match in query:iter_matches(tree:root(), buf) do
      for capture_id, nodes in pairs(match) do
        local name = query.captures[capture_id]

        if name == "comment" then table.insert(comments, nodes[1]) end
      end
    end
  end

  return comments
end

---@param buf integer
---@param nested_lang_tree vim.treesitter.LanguageTree
---@param query vim.treesitter.Query
---@return refactor.OutputFunction[]
function M.get_output_functions(buf, nested_lang_tree, query)
  ---@type refactor.OutputFunction[]
  local output_functions = {}

  for _, tree in ipairs(nested_lang_tree:trees()) do
    for _, match in query:iter_matches(tree:root(), buf) do
      local output_function ---@type refactor.OutputFunction|nil
      for capture_id, nodes in pairs(match) do
        local name = query.captures[capture_id]

        if name == "output_function.comment" then
          output_function = output_function or {}
          output_function.comment = nodes
        elseif name == "output_function" then
          output_function = output_function or {}
          output_function.fn = nodes[1]
        end
      end
      if output_function then table.insert(output_functions, output_function) end
    end
  end

  return output_functions
end

---@param buf integer
---@param nested_lang_tree vim.treesitter.LanguageTree
---@param query vim.treesitter.Query
---@return refactor.InputFunction[]
function M.get_input_functions(buf, nested_lang_tree, query)
  ---@type refactor.InputFunction[]
  local input_functions = {}

  for _, tree in ipairs(nested_lang_tree:trees()) do
    for _, match, metadata in query:iter_matches(tree:root(), buf) do
      local input_function ---@type refactor.InputFunction|nil
      for capture_id, nodes in pairs(match) do
        local name = query.captures[capture_id]

        if name == "input_function" then
          input_function = input_function or {}
          input_function.fn = nodes[1]
          input_function.method = metadata.method
          input_function.singleton = metadata.singleton

          local struct_name = metadata.struct_name
          if struct_name then input_function.struct_name = ts.get_node_text(match[struct_name][1], buf) end
          local struct_var_name = metadata.struct_var_name
          if struct_var_name then input_function.struct_var_name = ts.get_node_text(match[struct_var_name][1], buf) end
        end
      end
      if input_function then table.insert(input_functions, input_function) end
    end
  end

  return input_functions
end

---@param buf integer
---@param nested_lang_tree vim.treesitter.LanguageTree
---@param query vim.treesitter.Query
---@return refactor.Variable[]
function M.get_variables(buf, nested_lang_tree, query)
  ---@type refactor.Variable[]
  local variables = {}

  for _, tree in ipairs(nested_lang_tree:trees()) do
    for _, match in query:iter_matches(tree:root(), buf) do
      local variable ---@type refactor.Variable|nil
      for capture_id, nodes in pairs(match) do
        local name = query.captures[capture_id]

        if name == "variable.identifier" then
          variable = variable or {}
          variable.identifier = nodes
        elseif name == "variable.identifier_separator" then
          variable = variable or {}
          variable.identifier_separator = nodes
        elseif name == "variable.value_separator" then
          variable = variable or {}
          variable.value_separator = nodes
        elseif name == "variable.value" then
          variable = variable or {}
          variable.value = nodes
        elseif name == "variable.declaration" then
          variable = variable or {}
          variable.declaration = nodes
        end
      end
      if variable then table.insert(variables, variable) end
    end
  end

  return variables
end

---@param buf integer
---@param nested_lang_tree vim.treesitter.LanguageTree
---@param query vim.treesitter.Query
---@return refactor.Function[]
---@return refactor.Return[]
function M.get_functions(buf, nested_lang_tree, query)
  ---@type refactor.Function[]
  local functions = {}
  ---@type refactor.Return[]
  local returns = {}

  for _, tree in ipairs(nested_lang_tree:trees()) do
    for _, match in query:iter_matches(tree:root(), buf) do
      local function_ ---@type nil|refactor.Function
      local return_ ---@type nil|refactor.Return
      for capture_id, nodes in pairs(match) do
        local name = query.captures[capture_id]

        if name == "function" then
          function_ = function_ or {}
          function_["function"] = nodes[1]
        elseif name == "function.outside" then
          function_ = function_ or {}
          function_.outside = nodes[1]
        elseif name == "function.body" then
          function_ = function_ or {}
          function_.body = nodes
        elseif name == "function.comment" then
          function_ = function_ or {}
          function_.comments = nodes
        elseif name == "function.arg" then
          function_ = function_ or {}
          function_.args = nodes
        end

        if name == "return" then
          return_ = return_ or {}
          return_["return"] = nodes[1]
        elseif name == "return.value" then
          return_ = return_ or {}
          return_.values = nodes
        end
      end
      if function_ then table.insert(functions, function_) end
      if return_ then table.insert(returns, return_) end
    end
  end

  return functions, returns
end

---@param buf integer
---@param nested_lang_tree vim.treesitter.LanguageTree
---@param query vim.treesitter.Query
---@return refactor.FunctionCall[]
function M.get_function_calls(buf, nested_lang_tree, query)
  ---@type refactor.FunctionCall[]
  local function_calls = {}

  for _, tree in ipairs(nested_lang_tree:trees()) do
    for _, match in query:iter_matches(tree:root(), buf) do
      local function_call ---@type nil|refactor.FunctionCall
      for capture_id, nodes in pairs(match) do
        local name = query.captures[capture_id]

        if name == "function_call" then
          function_call = function_call or {}
          function_call.function_call = nodes[1]
        elseif name == "function_call.name" then
          function_call = function_call or {}
          function_call.name = nodes[1]
        elseif name == "function_call.arg" then
          function_call = function_call or {}
          function_call.args = nodes
        elseif name == "function_call.return_value" then
          function_call = function_call or {}
          function_call.return_values = nodes
        elseif name == "function_call.outside" then
          function_call = function_call or {}
          function_call.outside = nodes[1]
        end
      end
      if function_call then table.insert(function_calls, function_call) end
    end
  end

  return function_calls
end

---@param buf integer
---@param lang_tree vim.treesitter.LanguageTree
---@param output_range vim.Range
function M.get_debug_path_for_range(buf, lang_tree, output_range)
  local lang = lang_tree:lang()
  local query = ts.query.get(lang, "refactor_debug_path")
  if not query then return M.query_error("refactor_debug_path", lang) end

  local debug_path_segments = M.get_debug_path_segments(buf, lang_tree, query)
  ---@type refactor.DebugPathSegment[]
  local debug_path_segments_for_range = iter(debug_path_segments)
    :filter(
      ---@param dp refactor.DebugPathSegment
      function(dp)
        ---@type integer, integer, integer, integer, integer
        local dp_srow, dp_scol, _, dp_erow, dp_ecol = unpack(ts.get_range(dp.debug_path_segment, buf, dp.metadata))
        local dp_range = range(buf, dp_srow, dp_scol, dp_erow, dp_ecol)

        return dp_range:has(output_range)
      end
    )
    :totable()

  table.sort(debug_path_segments_for_range, function(a, b)
    local a_start_pos = pos(buf, a.debug_path_segment:range())
    local b_start_pos = pos(buf, b.debug_path_segment:range())
    return a_start_pos < b_start_pos
  end)

  local debug_path_for_range = iter(debug_path_segments_for_range)
    :map(
      ---@param dp refactor.DebugPathSegment
      function(dp)
        return dp.text
      end
    )
    :join "#"
  return debug_path_for_range
end

return M
