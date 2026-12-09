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
---@param ... string
local function validate(lines, cursor, expected_lines, ...)
  set_lines(lines)
  set_cursor(cursor[1], cursor[2])
  child.type_keys(...)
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
  local lines = read_file "./tests/files/extract_func_works_before.lua"
  local expected_lines = read_file "./tests/files/extract_func_works_after.lua"
  child.cmd "edit tmp.lua"
  validate(lines, { 15, 0 }, expected_lines, " aeip", "bar<cr>")
end

T["lua"]["defaults to extracted location"] = function()
  local lines = read_file "./tests/files/extract_func_defaults_to_selected_location_before.lua"
  local expected_lines = read_file "./tests/files/extract_func_defaults_to_selected_location_after.lua"
  child.cmd "edit tmp.lua"
  validate(lines, { 1, 0 }, expected_lines, " aeip", "bar<cr>")
end

T["lua"]["identifies references outside extracted range scope"] = function()
  local lines = read_file "./tests/files/extract_func_identifies_references_outside_selected_range_scope_before.lua"
  local expected_lines =
    read_file "./tests/files/extract_func_identifies_references_outside_selected_range_scope_after.lua"
  child.cmd "edit tmp.lua"
  validate(lines, { 1, 0 }, expected_lines, " ae_", "foo2<cr>")
end

T["lua"]["chooses correct declaration"] = function()
  local lines = read_file "./tests/files/extract_func_chooses_correct_declaration_before.lua"
  local expected_lines = read_file "./tests/files/extract_func_chooses_correct_declaration_after.lua"
  child.cmd "edit tmp.lua"
  validate(lines, { 1, 0 }, expected_lines, " ae_", "foo2<cr>")
end

T["lua"]["to new file"] = function()
  local input_lines = read_file "./tests/files/extract_func_to_new_file_before.lua"
  local expected_input_lines = read_file "./tests/files/extract_func_to_new_file_after.lua"
  local new_file = "new.lua"
  child.cmd "edit tmp.lua"
  validate(input_lines, { 1, 0 }, expected_input_lines, " aE_", ("%s<cr>"):format(new_file), "foo<cr>")

  local expected_output_lines = read_file "./tests/files/extract_func_new_file.lua"
  child.cmd(("edit %s"):format(new_file))
  eq(get_lines(), vim.split(expected_output_lines, "\n"))
end

T["lua"]["to existing file"] = function()
  local input_lines = read_file "./tests/files/extract_func_to_existing_file_before.lua"
  local expected_input_lines = read_file "./tests/files/extract_func_to_existing_file_after.lua"
  local existing_file = "existing.lua"
  child.cmd(("edit %s"):format(existing_file))

  local output_lines = read_file "./tests/files/extract_func_existing_file_before.lua"
  set_lines(output_lines)

  child.cmd "edit tmp.lua"
  validate(input_lines, { 1, 0 }, expected_input_lines, " aE_", ("%s<cr>"):format(existing_file), "foo<cr>")

  local expected_output_lines = read_file "./tests/files/extract_func_existing_file_after.lua"
  child.cmd(("edit %s"):format(existing_file))
  eq(get_lines(), vim.split(expected_output_lines, "\n"))
end

local map_visual_extract_func = function()
  child.lua [[
vim.keymap.set("x", "<leader>ae", function()
  return require("refactoring").extract_func()
end, { expr = true })
]]
end

T["lua"]["returns extracted expression"] = function()
  child.cmd "edit tmp.lua"
  validate(
    [[
local function foo(a, b)
  return math.max(a, b) + 1
end]],
    { 2, 9 },
    [[
local function bar(a, b)
  return math.max(a, b) + 1
end

local function foo(a, b)
  return bar(a, b)
end]],
    " ae$",
    "bar<cr>"
  )
end

T["java"] = MiniTest.new_set {
  hooks = {
    pre_case = function()
      child.lua [[
vim.api.nvim_create_autocmd('Filetype', {
  pattern = 'java',
  command = 'setlocal expandtab shiftwidth=4'
})
]]
    end,
  },
}

T["java"]["works"] = function()
  local lines = read_file "./tests/files/extract_func_works_before.java"
  local expected_lines = read_file "./tests/files/extract_func_works_after.java"
  child.cmd "edit tmp.java"
  validate(lines, { 22, 0 }, expected_lines, " aeip", "bar<cr>")
end

T["kotlin"] = MiniTest.new_set {
  hooks = {
    pre_case = function()
      child.lua [[
vim.api.nvim_create_autocmd('Filetype', {
  pattern = 'kotlin',
  command = 'setlocal expandtab shiftwidth=4'
})
]]
    end,
  },
}

T["kotlin"]["works"] = function()
  local lines = read_file "./tests/files/extract_func_works_before.kt"
  local expected_lines = read_file "./tests/files/extract_func_works_after.kt"
  child.cmd "edit tmp.kt"
  validate(lines, { 7, 0 }, expected_lines, " aeip", "bar<cr>")
end

T["php"] = MiniTest.new_set {
  hooks = {
    pre_case = function()
      child.lua [[
vim.api.nvim_create_autocmd('Filetype', {
  pattern = 'php',
  command = 'setlocal expandtab shiftwidth=4'
})
]]
    end,
  },
}

T["php"]["works"] = function()
  local lines = read_file "./tests/files/extract_func_works_before.php"
  local expected_lines = read_file "./tests/files/extract_func_works_after.php"
  child.cmd "edit tmp.php"
  validate(lines, { 21, 0 }, expected_lines, " aeip", "bar<cr>")
end

T["go"] = MiniTest.new_set {
  hooks = {
    pre_case = function()
      child.lua [[
vim.api.nvim_create_autocmd('Filetype', {
  pattern = 'go',
  command = 'setlocal noexpandtab'
})
]]
    end,
  },
}

T["go"]["works"] = function()
  local lines = read_file "./tests/files/extract_func_works_before.go"
  local expected_lines = read_file "./tests/files/extract_func_works_after.go"
  child.cmd "edit tmp.go"
  validate(lines, { 21, 0 }, expected_lines, " aeip", "bar<cr>")
end

T["go"]["method"] = function()
  local lines = read_file "./tests/files/extract_func_method_before.go"
  local expected_lines = read_file "./tests/files/extract_func_method_after.go"
  child.cmd "edit tmp.go"
  validate(lines, { 8, 0 }, expected_lines, " ae_", "foo<cr>")
end

T["powershell"] = MiniTest.new_set {
  hooks = {
    pre_case = function()
      child.lua [[
vim.api.nvim_create_autocmd('Filetype', {
  pattern = 'ps1',
  command = 'setlocal expandtab shiftwidth=4'
})
]]
    end,
  },
}

T["powershell"]["works"] = function()
  local lines = read_file "./tests/files/extract_func_works_before.ps1"
  local expected_lines = read_file "./tests/files/extract_func_works_after.ps1"
  child.cmd "edit tmp.ps1"
  validate(lines, { 21, 0 }, expected_lines, " aeip", "bar<cr>")
end

T["python"] = MiniTest.new_set {
  hooks = {
    pre_case = function()
      child.lua [[
vim.api.nvim_create_autocmd('Filetype', {
  pattern = 'python',
  command = 'setlocal expandtab shiftwidth=4'
})
]]
    end,
  },
}

T["python"]["works"] = function()
  local lines = read_file "./tests/files/extract_func_works_before.py"
  local expected_lines = read_file "./tests/files/extract_func_works_after.py"
  child.cmd "edit tmp.py"
  validate(lines, { 18, 8 }, expected_lines, " aeip", "bar<cr>")
end

T["python"]["returns extracted expression"] = function()
  child.cmd "edit tmp.py"
  validate(
    [[
def foo(a, b):
    return len(str(a + b))]],
    { 2, 11 },
    [[
def bar(a, b):
    return len(str(a + b))

def foo(a, b):
    return bar(a, b)]],
    " ae$",
    "bar<cr>"
  )
end

T["python"]["returns extracted multiline expression"] = function()
  map_visual_extract_func()
  child.cmd "edit tmp.py"
  validate(
    [[
def foo(a, b):
    return max(
        a,
        b,
    )]],
    { 2, 11 },
    [[
def bar(a, b):
    return max(
        a,
        b,
    )

def foo(a, b):
    return bar(a, b)]],
    "v3j$",
    " ae",
    "bar<cr>"
  )
end

T["python"]["does not return charwise selected assignment"] = function()
  map_visual_extract_func()
  child.cmd "edit tmp.py"
  validate(
    [[
def foo(a, b):
    x = a + b
    return x]],
    { 2, 4 },
    [[
def bar(a, b):
    x = a + b

    return x

def foo(a, b):
    x = bar(a, b)
    return x]],
    "v$",
    " ae",
    "bar<cr>"
  )
end

T["python"]["passes generator expression variables"] = function()
  map_visual_extract_func()
  child.cmd "edit tmp.py"
  validate(
    [=[
def foo(xs):
    return sum(len(str(x)) for x in xs)]=],
    { 2, 15 },
    [=[
def bar(x):
    return len(str(x))

def foo(xs):
    return sum(bar(x) for x in xs)]=],
    "v10l",
    " ae",
    "bar<cr>"
  )
end

T["python"]["passes list comprehension variables"] = function()
  map_visual_extract_func()
  child.cmd "edit tmp.py"
  validate(
    [=[
def foo(xs, n):
    return [x * n for x in xs]]=],
    { 2, 12 },
    [=[
def bar(x, n):
    return x * n

def foo(xs, n):
    return [bar(x, n) for x in xs]]=],
    "v4l",
    " ae",
    "bar<cr>"
  )
end

T["python"]["passes dict comprehension pattern variables"] = function()
  map_visual_extract_func()
  child.cmd "edit tmp.py"
  validate(
    [=[
def foo(d):
    return {k: str(v) for k, v in d.items()}]=],
    { 2, 15 },
    [=[
def bar(v):
    return str(v)

def foo(d):
    return {k: bar(v) for k, v in d.items()}]=],
    "v5l",
    " ae",
    "bar<cr>"
  )
end

T["python"]["passes variables of nested for clauses"] = function()
  map_visual_extract_func()
  child.cmd "edit tmp.py"
  validate(
    [=[
def foo(xs, ys):
    return [x * y for x in xs for y in ys]]=],
    { 2, 12 },
    [=[
def bar(x, y):
    return x * y

def foo(xs, ys):
    return [bar(x, y) for x in xs for y in ys]]=],
    "v4l",
    " ae",
    "bar<cr>"
  )
end

T["python"]["does not pass variables declared in the selected comprehension"] = function()
  map_visual_extract_func()
  child.cmd "edit tmp.py"
  validate(
    [=[
def foo(xs):
    return [len(x) for x in xs]]=],
    { 2, 11 },
    [=[
def bar(xs):
    return [len(x) for x in xs]

def foo(xs):
    return bar(xs)]=],
    "v19l",
    " ae",
    "bar<cr>"
  )
end

T["ruby"] = MiniTest.new_set {
  hooks = {
    pre_case = function()
      child.lua [[
vim.api.nvim_create_autocmd('Filetype', {
  pattern = 'ruby',
  command = 'setlocal expandtab shiftwidth=2'
})
]]
    end,
  },
}

T["ruby"]["works"] = function()
  local lines = read_file "./tests/files/extract_func_works_before.rb"
  local expected_lines = read_file "./tests/files/extract_func_works_after.rb"
  child.cmd "edit tmp.rb"
  validate(lines, { 19, 4 }, expected_lines, " aeip", "bar<cr>")
end

T["vimscript"] = MiniTest.new_set {
  hooks = {
    pre_case = function()
      child.lua [[
vim.api.nvim_create_autocmd('Filetype', {
  pattern = 'vim',
  command = 'setlocal expandtab shiftwidth=4'
})
]]
    end,
  },
}

T["vimscript"]["works"] = function()
  local lines = read_file "./tests/files/extract_func_works_before.vim"
  local expected_lines = read_file "./tests/files/extract_func_works_after.vim"
  child.cmd "edit tmp.vim"
  validate(lines, { 16, 8 }, expected_lines, " aeip", "bar<cr>")
end

T["rust"] = MiniTest.new_set {
  hooks = {
    pre_case = function()
      child.lua [[
vim.api.nvim_create_autocmd('Filetype', {
  pattern = 'rust',
  command = 'setlocal expandtab shiftwidth=4'
})
]]
    end,
  },
}

T["rust"]["works"] = function()
  local lines = read_file "./tests/files/extract_func_works_before.rs"
  local expected_lines = read_file "./tests/files/extract_func_works_after.rs"
  child.cmd "edit tmp.rs"
  validate(lines, { 10, 0 }, expected_lines, " aeip", "bar<cr>")
end

T["javascript"] = MiniTest.new_set {
  hooks = {
    pre_case = function()
      child.lua [[
vim.api.nvim_create_autocmd('Filetype', {
  pattern = 'javascript',
  command = 'setlocal expandtab shiftwidth=2'
})
]]
    end,
  },
}

T["javascript"]["returns extracted expression without semicolon"] = function()
  map_visual_extract_func()
  child.cmd "edit tmp.js"
  validate(
    [[
function foo(a, b) {
  return Math.max(a, b) + 1;
}]],
    { 2, 9 },
    [[
function bar(a, b){
  return Math.max(a, b);
}

function foo(a, b) {
  return bar(a, b) + 1;
}]],
    "v13l",
    " ae",
    "bar<cr>"
  )
end

return T
