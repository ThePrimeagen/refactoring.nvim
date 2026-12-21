---@module "mini.test"

local child = MiniTest.new_child_neovim()

local expect, eq = MiniTest.expect, MiniTest.expect.equality

---@type {[string]: any|{[string]: any}}
local T = MiniTest.new_set {
  hooks = {
    pre_case = function()
      child.restart { "-u", "scripts/minimal_init.lua" }
      child.bo.readonly = false
      -- NOTE: we use `vim.notify` to show warnings to users, this makes
      -- it easier to catch them with mini.test
      child.lua "vim.notify = function(msg, level) if level == vim.log.levels.ERROR then error(msg) end end"
    end,
    post_once = child.stop,
  },
}

---@param lines string
local set_lines = function(lines)
  child.api.nvim_buf_set_lines(0, 0, -1, true, vim.split(lines, "\n"))
end

local get_lines = function()
  return child.api.nvim_buf_get_lines(0, 0, -1, true)
end

---@param row integer
---@param col integer
local set_cursor = function(row, col)
  child.api.nvim_win_set_cursor(0, { row, col })
end

---@param lines string
---@param cursor {[1]: integer, [2]: integer}
---@param expected_lines string
local function validate(lines, cursor, expected_lines)
  set_lines(lines)
  set_cursor(cursor[1], cursor[2])
  child.lua [[vim.b.prev_changedtick = vim.b.changedtick]]
  child.lua [[vim.wait(60 * 1000, function()
    local client = vim.lsp.get_clients({ bufnr = 0 })[1]
    if not client then return false end

    local params = vim.lsp.util.make_position_params(0, client.offset_encoding)
    params.context = { includeDeclaration = false }
    local result, err = client:request_sync("textDocument/references", params)
    if not result or err then return false end
    if not result.result or #result.result == 0 or result.err then return false end

    return true
  end)]]
  child.type_keys " aI"
  child.lua [[vim.wait(1000, function() return vim.b.changedtick ~= vim.b.prev_changedtick end)]]
  eq(get_lines(), vim.split(expected_lines, "\n"))
end

---@param path string
---@return string
local function read_file(path)
  local file = io.open(path)
  assert(file)
  local lines = file:read "*a"
  -- NOTE: remove trailling newline to avoid issues when splitting by newlines
  lines = lines:gsub("\n$", "") ---@type string

  return lines
end

T["lua"] = MiniTest.new_set {
  hooks = {
    pre_case = function()
      child.lua [[
vim.api.nvim_create_autocmd('Filetype', {
  pattern = 'lua',
  command = 'setlocal expandtab shiftwidth=2'
})
]]
    end,
  },
}

T["lua"]["works"] = function()
  local lines = read_file "./tests/files/inline_func_works_before.lua"
  local expected_lines = read_file "./tests/files/inline_func_works_after.lua"
  child.cmd "edit tmp.lua"
  validate(lines, { 1, 15 }, expected_lines)
end

T["lua"]["anonymous function declaration"] = function()
  local lines = read_file "./tests/files/inline_func_anonymous_function_declaration_before.lua"
  local expected_lines = read_file "./tests/files/inline_func_anonymous_function_declaration_after.lua"

  child.cmd "edit tmp.lua"
  validate(lines, { 1, 6 }, expected_lines)
end

T["lua"]["removes redundant assignments"] = function()
  local lines = read_file "./tests/files/inline_func_removes_redundant_assignments_before.lua"
  local expected_lines = read_file "./tests/files/inline_func_removes_redundant_assignments_after.lua"

  child.cmd "edit tmp.lua"
  validate(lines, { 1, 15 }, expected_lines)
end

T["kotlin"] = MiniTest.new_set()

T["kotlin"]["inlines arguments and preserves the result type"] = function()
  local lines = read_file "./tests/files/inline_func_works_before.kt"
  local expected_lines = read_file "./tests/files/inline_func_works_after.kt"

  child.cmd "edit tests/files/kotlin_project/tmp.kt"
  validate(lines, { 1, 4 }, expected_lines)
end

return T
