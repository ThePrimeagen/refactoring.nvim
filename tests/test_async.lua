---@module "mini.test"

local child = MiniTest.new_child_neovim()

local eq = MiniTest.expect.equality

---@type {[string]: any|{[string]: any}}
local T = MiniTest.new_set {
  hooks = {
    pre_case = function()
      child.restart { "-u", "scripts/minimal_init.lua" }
    end,
    post_once = child.stop,
  },
}

T["finds async.nvim when another `async` module shadows it"] = function()
  if child.lua_get "vim.async ~= nil" then MiniTest.skip "`vim.async` is built in" end

  child.lua [[vim.opt.runtimepath:prepend "tests/files/shadowing_async"]]
  eq(child.lua_get [[require("async").shadowing]], true)

  child.lua [[
local async = require "refactoring.async"
_G.result = async.run(function()
  return "done"
end):wait()
]]
  eq(child.lua_get "_G.result", "done")
  -- the other plugin's module is left in place
  eq(child.lua_get [[require("async").shadowing]], true)
end

return T
