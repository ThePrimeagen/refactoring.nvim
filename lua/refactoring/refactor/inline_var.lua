local iter = vim.iter
local ts = vim.treesitter
local api = vim.api
local async = vim.async or require "async"
local pos = vim.pos
local range = vim.range

local M = {}

---@class refactor.inline_var.code_generation.group_expression.Opts
---@field expression string

---@class refactor.inline_var.CodeGeneration
---@field group_expression {[string]: nil|fun(opts: refactor.inline_var.code_generation.group_expression.Opts): string}

---@class refactor.inline_var.UserCodeGeneration
---@field group_expression? {[string]: nil|fun(opts: refactor.inline_var.code_generation.group_expression.Opts): string}

-- Lua patterns for node types that bind tighter than any operator, so they
-- never need to be grouped when inlined: names, literals, calls, member and
-- index access, already grouped expressions and collection literals. Unknown
-- types are grouped, which is always safe
local atomic_node_patterns = {
  "^identifier$",
  "_identifier$",
  "literal",
  "^string",
  "^number$",
  "^integer$",
  "^float$",
  "^true$",
  "^false$",
  "^nil$",
  "^none$",
  "^null$",
  "call",
  "invocation",
  "^attribute$",
  "member_expression$",
  "field_expression$",
  "field_access$",
  "selector_expression$",
  "subscript",
  "index_expression$",
  "element_access_expression$",
  "parenthesized_expression$",
  "^list$",
  "^tuple$",
  "^dictionary$",
  "^set$",
  "^array$",
  "^table_constructor$",
  "comprehension$",
  "^generator_expression$",
}

---@param node TSNode
---@return boolean
local function is_atomic(node)
  local type = node:type()
  return iter(atomic_node_patterns):any(
    ---@param pattern string
    function(pattern)
      return type:match(pattern) ~= nil
    end
  )
end

---@param lsp_definition vim.quickfix.entry
---@param variables refactor.Variable[]
---@return nil|refactor.ProcessedVariable
local function get_definition(lsp_definition, variables)
  local definition_buf = vim.fn.bufadd(lsp_definition.filename)

  -- TODO: add pos.vimscript
  local definition_start = pos(definition_buf, lsp_definition.lnum - 1, lsp_definition.col - 1)
  ---@type refactor.ProcessedVariable
  local definition = iter(variables)
    :map(
      ---@param variable refactor.Variable
      function(variable)
        ---@type refactor.ProcessedVariable|nil
        local maybe_definition = iter(ipairs(variable.identifier))
          :filter(
            ---@param _ integer
            ---@param identifier TSNode
            function(_, identifier)
              local identifier_range = range(definition_buf, identifier:range())
              return identifier_range:has(definition_start)
            end
          )
          :map(
            ---@param i integer
            ---@param identifier TSNode
            ---@return refactor.ProcessedVariable
            function(i, identifier)
              return {
                identifier = identifier,
                identifier_separator = variable.identifier_separator
                  and (variable.identifier_separator[i] or variable.identifier_separator[i - 1]),
                value = variable.value[i],
                value_separator = variable.value_separator
                  and (variable.value_separator[i] or variable.value_separator[i - 1]),
                -- NOTE: captures must only have one declaration
                declaration = variable.declaration[1],
              }
            end
          )
          :next()
        return maybe_definition
      end
    )
    :filter(
      ---@param variable refactor.ProcessedVariable
      function(variable)
        return variable ~= nil
      end
    )
    :next()

  return definition
end

---@class refactor.inline_var.Match
---@field variables refactor.Variable[]
---@field references refactor.Reference[]

--As a side effect, loads all the buffers for all of the definitions and references
---@param definitions vim.quickfix.entry[]
---@param references vim.quickfix.entry[]
---@param lang string
---@return nil|{[integer]: refactor.inline_var.Match}
local function get_match(definitions, references, lang)
  local get_references = require("refactoring.utils").get_references
  local get_variables = require("refactoring.utils").get_variables
  local query_error = require("refactoring.utils").query_error

  local reference_query = ts.query.get(lang, "refactor_reference")
  if not reference_query then return query_error("refactor_reference", lang) end
  local variable_query = ts.query.get(lang, "refactor_variable")
  if not variable_query then return query_error("refactor_variable", lang) end

  ---@type {[integer]: refactor.inline_var.Match}
  local match = iter({ definitions, references })
    :flatten(1)
    :map(
      ---@param item vim.quickfix.entry
      function(item)
        local buf = vim.fn.bufadd(item.filename)
        if not api.nvim_buf_is_loaded(buf) then vim.fn.bufload(buf) end
        return buf
      end
    )
    :unique()
    :map(
      ---@param buf integer
      function(buf)
        local lang_tree, err2 = ts.get_parser(buf, lang, { error = false })
        if not lang_tree then
          ---@cast err2 -nil
          vim.notify(err2, vim.log.levels.ERROR, { title = "refactoring.nvim" })
          return
        end
        lang_tree:parse(true)

        local variables = get_variables(buf, lang_tree, variable_query)
        local references = get_references(buf, lang_tree, reference_query)

        return buf, { variables = variables, references = references }
      end
    )
    :fold(
      {},
      ---@param acc {[integer]: refactor.inline_var.Match}
      ---@param k integer
      ---@param v nil|refactor.inline_var.Match
      function(acc, k, v)
        acc[k] = v
        return acc
      end
    )
  return match
end

---@class refactor.Variable
---@field identifier TSNode[]
---@field identifier_separator TSNode[]|nil
---@field value TSNode[]
---@field value_separator TSNode[]|nil
---@field declaration TSNode[]

---@class refactor.ProcessedVariable
---@field identifier TSNode
---@field identifier_separator TSNode|nil
---@field value TSNode
---@field value_separator TSNode|nil
---@field declaration TSNode

---@param config refactor.Config
function M.inline_var(_, config)
  local apply_text_edits = require("refactoring.utils").apply_text_edits
  local select = require("refactoring.utils").select
  local get_lsp_definitions = require("refactoring.utils").get_lsp_definitions
  local get_lsp_references = require("refactoring.utils").get_lsp_references
  local code_gen_error = require("refactoring.utils").code_gen_error

  local opts = config.refactor.inline_var
  local code_generation = opts.code_generation

  local lang_tree, err1 = ts.get_parser(nil, nil, { error = false })
  if not lang_tree then
    ---@cast err1 -nil
    vim.notify(err1, vim.log.levels.ERROR, { title = "refactoring.nvim" })
    return
  end
  -- TODO: use async parsing
  lang_tree:parse(true)
  local cursor = api.nvim_win_get_cursor(0)
  local nested_lang_tree = lang_tree:language_for_range {
    cursor[1] - 1,
    cursor[2],
    cursor[1] - 1,
    cursor[2],
  }
  local lang = nested_lang_tree:lang()

  local is_preview = opts.preview_ns ~= nil
  local task = async.run(function()
    local definitions_task = async.run(get_lsp_definitions, is_preview)
    local references_task = async.run(get_lsp_references, is_preview)
    local lsp_definitions = async.await(definitions_task) ---@type vim.quickfix.entry[]
    local lsp_references = async.await(references_task) ---@type vim.quickfix.entry[]

    local match_by_buf = get_match(lsp_definitions, lsp_references, lang)
    if not match_by_buf then return end

    local get_grouped_expression = code_generation.group_expression[lang]
    if not get_grouped_expression then return code_gen_error("group_expression", lang) end

    ---@type {lsp: vim.quickfix.entry, ts: refactor.ProcessedVariable}[]
    local processed_definitions = iter(lsp_definitions)
      :map(
        ---@param d vim.quickfix.entry
        function(d)
          local definition_buf = vim.fn.bufadd(d.filename)
          local variables = match_by_buf[definition_buf].variables
          local definition = get_definition(d, variables)
          return { lsp = d, ts = definition }
        end
      )
      :filter(
        ---@param dwi {lsp: vim.quickfix.entry, ts: refactor.ProcessedVariable|nil}
        function(dwi)
          return dwi.ts ~= nil
        end
      )
      :totable()

    if #processed_definitions == 0 then
      vim.notify(
        "Couldn't find the definition of the symbol under cursor using treesitter",
        vim.log.levels.ERROR,
        { title = "refactoring.nvim" }
      )
      return
    end
    local processed_definition = #processed_definitions == 1 and processed_definitions[1]
      or select(processed_definitions, {
        prompt = "Mutliple definitions found, select one",
        format_item =
          ---@param item {lsp: vim.quickfix.entry, ts: refactor.ProcessedVariable}
          function(item)
            local buf = vim.fn.bufadd(item.lsp.filename)
            return ts.get_node_text(item.ts.declaration, buf)
          end,
      })
    if not processed_definition then return end

    local lsp_definition, definition = processed_definition.lsp, processed_definition.ts
    local definition_buf = vim.fn.bufadd(lsp_definition.filename)
    -- TODO: add pos.vimscript
    local definition_start = pos(definition_buf, lsp_definition.lnum - 1, lsp_definition.col - 1)

    ---@type {lsp: vim.quickfix.entry, ts: refactor.Reference|nil}[]
    local processed_references = iter(lsp_references)
      :unique(
        ---@param r vim.quickfix.entry
        function(r)
          return ("%d-%d-%d-%d"):format(r.lnum, r.col, r.end_lnum, r.end_col)
        end
      )
      :filter(
        ---@param r vim.quickfix.entry
        function(r)
          local r_buf = vim.fn.bufadd(r.filename)
          if r_buf ~= definition_buf then return true end

          -- TODO: add range.vimscript
          local r_range = range(r_buf, r.lnum - 1, r.col - 1, r.end_lnum - 1, r.end_col - 1)
          return not r_range:has(definition_start)
        end
      )
      :map(
        ---@param r vim.quickfix.entry
        function(r)
          local reference_buf = vim.fn.bufadd(r.filename)
          -- TODO: add range.vimscript
          local reference_range = range(reference_buf, r.lnum - 1, r.col - 1, r.end_lnum - 1, r.end_col - 1)

          local buf_references = match_by_buf[reference_buf].references
          local buf_reference = iter(buf_references)
            :filter(
              ---@param ri refactor.Reference
              function(ri)
                local identifier_range = range(reference_buf, ri.identifier:range())
                return identifier_range:has(reference_range)
              end
            )
            :fold(
              nil,
              ---@param acc nil|refactor.Reference
              ---@param ri refactor.Reference
              function(acc, ri)
                if not acc then return ri end
                if ri.identifier:byte_length() < acc.identifier:byte_length() then return ri end
                return acc
              end
            )

          return { lsp = r, ts = buf_reference }
        end
      )
      :filter(
        ---@param rwi {lsp: vim.quickfix.entry, ts: refactor.Reference|nil}
        function(rwi)
          return rwi.ts ~= nil
        end
      )
      :totable()

    local declaration_node = definition.declaration
    local identifier_node = definition.identifier
    local value_node = definition.value

    local value_text = ts.get_node_text(value_node, definition_buf)
    local grouped_value_text = is_atomic(value_node) and value_text
      or get_grouped_expression { expression = value_text }

    ---@type {[integer]: refactor.TextEdit[]}
    local text_edits_by_buf = {}
    iter(processed_references):each(
      ---@param rwi {lsp: vim.quickfix.entry, ts: refactor.Reference|nil}
      function(rwi)
        local reference = rwi.lsp
        local buf = vim.fn.bufadd(reference.filename)
        local identifier_range = range(buf, rwi.ts.identifier:range())

        text_edits_by_buf[buf] = text_edits_by_buf[buf] or {}
        table.insert(text_edits_by_buf[buf], {
          range = identifier_range,
          lines = vim.split(grouped_value_text, "\n"),
        })
      end
    )

    if definition.value_separator or definition.identifier_separator then
      iter({
          definition.value_separator,
          value_node,
          definition.identifier_separator,
          identifier_node,
        })
        :filter(function(n)
          return n ~= nil
        end)
        :map(
          ---@param n TSNode
          function(n)
            return range(definition_buf, n:range())
          end
        )
        :each(
          ---@param r vim.Range
          function(r)
            text_edits_by_buf[definition_buf] = text_edits_by_buf[definition_buf] or {}
            table.insert(text_edits_by_buf[definition_buf], { range = r, lines = {} })
          end
        )
    else
      local srow, scol, erow, ecol = declaration_node:range()
      local declaration_line = api.nvim_buf_get_lines(0, erow, erow + 1, true)[1]

      local should_delete_trailling_newline = ecol > 0 and ecol == #declaration_line
      if should_delete_trailling_newline then
        erow = erow + 1
        ecol = 0
      end
      local should_delete_leading_whitespace = scol > 0 and declaration_line:sub(1, scol):match "^%s+$" ~= nil
      if should_delete_leading_whitespace then scol = 0 end

      local declaration_range = range(definition_buf, srow, scol, erow, ecol)
      text_edits_by_buf[definition_buf] = text_edits_by_buf[definition_buf] or {}
      table.insert(text_edits_by_buf[definition_buf], { range = declaration_range, lines = {} })
    end

    apply_text_edits(text_edits_by_buf)
    if config.show_success_message then
      vim.notify(
        ("Inlined %d variable occurrences"):format(#processed_references),
        vim.log.levels.INFO,
        { title = "refactoring.nvim" }
      )
    end
  end)
  task:raise_on_error()
  if is_preview then task:wait() end
end

return M
