local async = vim.async or require "async"
local range = vim.range
local ts = vim.treesitter
local api = vim.api
local iter = vim.iter

local M = {}

-- TODO: support type inference?
---@class refactor.inline_func.code_generation.assignment.Opts
---@field left string[]
---@field right string[]

---@alias refactor.inline_func.Assignment fun(opts: refactor.inline_func.code_generation.assignment.Opts): string

---@class refactor.inline_func.PrepareOpts
---@field buf integer
---@field function_ refactor.ProcessedFunction
---@field all_references_matched boolean

---@alias refactor.inline_func.GenerateCall fun(buf: integer, call: refactor.FunctionCall): string[]?, string?

---@alias refactor.inline_func.Prepare fun(opts: refactor.inline_func.PrepareOpts): refactor.inline_func.GenerateCall?, string?

---@class refactor.inline_func.CodeGeneration
---@field prepare table<string, refactor.inline_func.Prepare>

---@class refactor.inline_func.UserCodeGeneration
---@field prepare? table<string, refactor.inline_func.Prepare>
---@field assignment? table<string, refactor.inline_func.Assignment>

--As a side effect, loads all the buffers for all of the definitions and references
---@param definitions vim.quickfix.entry[]
---@param references vim.quickfix.entry[]
---@param lang string
---@return nil|{[integer]: refactor.inline_func.ProcessedMatch}
local function get_processed_match(definitions, references, lang)
  local get_functions = require("refactoring.utils").get_functions
  local get_function_calls = require("refactoring.utils").get_function_calls
  local query_error = require("refactoring.utils").query_error

  local function_query = ts.query.get(lang, "refactor_function")
  if not function_query then return query_error("refactor_function", lang) end
  local function_call_query = ts.query.get(lang, "refactor_function_call")
  if not function_call_query then return query_error("refactor_function_call", lang) end

  ---@type {[integer]: refactor.inline_func.Match}
  local match_by_buf = iter({ definitions, references })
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

        local functions, returns = get_functions(buf, lang_tree, function_query)
        local function_calls = get_function_calls(buf, lang_tree, function_call_query)

        return buf,
          {
            functions = functions,
            function_calls = function_calls,
            returns = returns,
          }
      end
    )
    :fold(
      {},
      ---@param acc {[integer]: refactor.inline_func.Match}
      ---@param k integer
      ---@param v nil|refactor.inline_func.Match
      function(acc, k, v)
        acc[k] = v
        return acc
      end
    )

  iter(pairs(match_by_buf)):each(
    ---@param buf integer
    ---@param match refactor.inline_func.Match
    function(buf, match)
      iter(match.returns):each(
        ---@param return_ refactor.Return
        function(return_)
          local return_range = range(buf, return_["return"]:range())

          ---@type nil|refactor.ProcessedFunction
          local function_for_return = iter(match.functions)
            :filter(
              ---@param function_ refactor.Function
              function(function_)
                local function_range = range(buf, function_["function"]:range())
                return function_range:has(return_range)
              end
            )
            :fold(
              nil,
              ---@param acc nil|refactor.Function
              ---@param function_ refactor.Function
              function(acc, function_)
                if not acc then return function_ end
                if function_["function"]:byte_length() < acc["function"]:byte_length() then return function_ end
                return acc
              end
            )
          if not function_for_return then return end

          function_for_return.returns = function_for_return.returns or {}
          table.insert(function_for_return.returns, return_)
        end
      )
    end
  )
  ---@diagnostic disable-next-line: cast-type-mismatch
  ---@cast match_by_buf {[integer]: refactor.inline_func.ProcessedMatch}

  return match_by_buf
end

-- TODO: be consistent about what is singular/plural ins this kind of classes.
-- Captures will be singular, but lua structures plural
---@class refactor.Return
---@field return TSNode
---@field values TSNode[]?

---@class refactor.Function
---@field function TSNode
---@field outside TSNode?
---@field body TSNode[]
---@field comments TSNode[]?
---@field args TSNode[]?

---@class refactor.FunctionCall
---@field function_call TSNode
---@field name TSNode
---@field args TSNode[]?
---@field return_values TSNode[]?
---@field outside TSNode?

---@class refactor.ProcessedFunction
---@field function TSNode
---@field outside TSNode?
---@field body TSNode[]
---@field comments TSNode[]?
---@field args TSNode[]?
---@field returns nil|refactor.Return[]

---@class refactor.inline_func.Match
---@field functions refactor.Function[]
---@field function_calls refactor.FunctionCall[]
---@field returns refactor.Return[]

---@class refactor.inline_func.ProcessedMatch
---@field functions refactor.ProcessedFunction[]
---@field function_calls refactor.FunctionCall[]
---@field returns refactor.Return[]

---@param buf integer
---@param fn refactor.ProcessedFunction
local function deletion_range(buf, fn)
  local first, col, last, end_col = (fn.outside or fn["function"]):range()
  if fn.comments then
    first, col = fn.comments[1]:start()
  end
  -- Only remove whole lines if the declaration is on its own.
  local prefix = api.nvim_buf_get_lines(buf, first, first + 1, true)[1]:sub(1, col)
  local line, following = unpack(api.nvim_buf_get_lines(buf, last, last + 2, false))
  if end_col == 0 or prefix:find "%S" or line:sub(end_col + 1):find "%S" then
    return range(buf, first, col, last, end_col)
  end

  -- Include one blank separator. At EOF take it from above the declaration.
  if following then return range(buf, first, 0, last + (following:find "%S" and 1 or 2), 0) end
  if first == 0 then return range(buf, 0, 0, last, #line) end
  local before = api.nvim_buf_get_lines(buf, math.max(0, first - 2), first, true)
  if #before == 2 and not before[2]:find "%S" then return range(buf, first - 2, #before[1], last, #line) end
  return range(buf, first - 1, #before[#before], last, #line)
end

---@param config refactor.Config
function M.inline_func(_, config)
  local apply_text_edits = require("refactoring.utils").apply_text_edits
  local code_gen_error = require("refactoring.utils").code_gen_error
  local select = require("refactoring.utils").select
  local get_lsp_definitions = require("refactoring.utils").get_lsp_definitions
  local get_lsp_references = require("refactoring.utils").get_lsp_references

  local opts = config.refactor.inline_func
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

  local prepare = code_generation.prepare[lang]
  if not prepare then return code_gen_error("prepare", lang) end

  local is_preview = opts.preview_ns ~= nil
  local task = async.run(function()
    local definitions_task = async.run(get_lsp_definitions, is_preview)
    local references_task = async.run(get_lsp_references, is_preview)
    local lsp_definitions = async.await(definitions_task) ---@type vim.quickfix.entry[]
    local lsp_references = async.await(references_task) ---@type vim.quickfix.entry[]

    local match_by_buf = get_processed_match(lsp_definitions, lsp_references, lang)
    if not match_by_buf then return end

    ---@class refactor.inline_func.DefinitionWithFunction
    ---@field definition vim.quickfix.entry
    ---@field function_ refactor.ProcessedFunction

    ---@type refactor.inline_func.DefinitionWithFunction[]
    local definitions_with_function = iter(lsp_definitions)
      :map(
        ---@param d vim.quickfix.entry
        function(d)
          local buf = vim.fn.bufadd(d.filename)

          local match = match_by_buf[buf]
          -- TODO: add range.vimscript
          local d_range = range(buf, d.lnum - 1, d.col - 1, d.end_lnum - 1, d.end_col - 1)
          local function_ = iter(match.functions):find(
            ---@param function_ refactor.Function
            function(function_)
              local function_range = range(buf, function_["function"]:range())
              return function_range:has(d_range)
            end
          )

          return { definition = d, function_ = function_ }
        end
      )
      :filter(
        ---@param definition_with_function refactor.inline_func.DefinitionWithFunction
        function(definition_with_function)
          return definition_with_function.function_ ~= nil
        end
      )
      :totable()

    if #definitions_with_function == 0 then
      vim.notify(
        "Couldn't find the definition of the symbol under cursor using treesitter",
        vim.log.levels.ERROR,
        { title = "refactoring.nvim" }
      )
      return
    end
    local definition_with_function = #definitions_with_function == 1 and definitions_with_function[1]
      or select(definitions_with_function, {
        prompt = "Multiple definitions found, select one",
        format_item =
          ---@param item refactor.inline_func.DefinitionWithFunction
          function(item)
            local buf = vim.fn.bufadd(item.definition.filename)
            return ts.get_node_text(item.function_["function"], buf)
          end,
      })
    if not definition_with_function then return end

    local definition, function_ = definition_with_function.definition, definition_with_function.function_
    local in_buf = vim.fn.bufadd(definition.filename)
    if function_.returns and #function_.returns > 1 then
      vim.notify("The function has multiple return statements", vim.log.levels.ERROR, { title = "refactoring.nvim" })
      return
    end

    ---@class refactor.inline_func.ReferenceWithFunctionCall
    ---@field reference vim.quickfix.entry
    ---@field function_call refactor.FunctionCall

    -- TODO: some LSPs (like lua_ls) may give a reference to a symbol that is
    -- not a function_call (i.e. the variable declaration on `require`). Maybe
    -- give a warning and do nothing if there are no
    -- `references_with_function_call` (?
    ---@type refactor.inline_func.ReferenceWithFunctionCall[]
    local references_with_function_call = iter(lsp_references)
      :map(
        ---@param r vim.quickfix.entry
        function(r)
          local buf = vim.fn.bufadd(r.filename)

          local match = match_by_buf[buf]
          -- TODO: add range.vimscript
          local r_range = range(buf, r.lnum - 1, r.col - 1, r.end_lnum - 1, r.end_col - 1)
          local function_call = iter(match.function_calls):find(
            ---@param function_call refactor.FunctionCall
            function(function_call)
              local function_call_range = range(buf, function_call.function_call:range())
              return function_call_range:has(r_range)
            end
          )

          return { reference = r, function_call = function_call }
        end
      )
      :filter(
        ---@param reference_with_function_call refactor.inline_func.ReferenceWithFunctionCall
        function(reference_with_function_call)
          return reference_with_function_call.function_call ~= nil
        end
      )
      :totable()

    local generate_call, reason = prepare {
      buf = in_buf,
      function_ = function_,
      all_references_matched = #lsp_references > 0 and #references_with_function_call == #lsp_references,
    }
    if not generate_call then return vim.notify(reason, vim.log.levels.WARN) end

    -- Plan every replacement before changing any buffer.
    local text_edits_by_buf = {} ---@type table<integer, refactor.TextEdit[]>
    for _, ref in ipairs(references_with_function_call) do
      local out_buf = vim.fn.bufadd(ref.reference.filename)
      local call = ref.function_call
      local lines, err = generate_call(out_buf, call)
      if not lines then return vim.notify(err, vim.log.levels.WARN) end

      text_edits_by_buf[out_buf] = text_edits_by_buf[out_buf] or {}
      table.insert(text_edits_by_buf[out_buf], {
        range = range(out_buf, (call.outside or call.function_call):range()),
        lines = lines,
      })
    end

    text_edits_by_buf[in_buf] = text_edits_by_buf[in_buf] or {}
    table.insert(text_edits_by_buf[in_buf], {
      range = deletion_range(in_buf, function_),
      lines = {},
    })

    apply_text_edits(text_edits_by_buf)
    if config.show_success_message then
      vim.notify(
        ("Inlined %d function occurrences"):format(#references_with_function_call),
        vim.log.levels.INFO,
        { title = "refactoring.nvim" }
      )
    end
  end)
  task:raise_on_error()
  if is_preview then task:wait() end
end

return M
