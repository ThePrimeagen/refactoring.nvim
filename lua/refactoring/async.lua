-- `vim.async` on Neovim 0.13+, otherwise its polyfill from async.nvim.
--
-- async.nvim's module is called `async`, but other plugins ship a module with
-- the same name (e.g. promise-async, a dependency of nvim-ufo). Whichever comes
-- first in 'runtimepath' wins `require "async"`, so look for async.nvim's
-- module explicitly when `require "async"` returns something else.

if vim.async then return vim.async end

---@param module any
---@return boolean
local function is_async_nvim(module)
  return type(module) == "table"
    and type(module.run) == "function"
    and type(module.wrap) == "function"
    and type(module.await) == "function"
end

local ok, module = pcall(require, "async")
if ok and is_async_nvim(module) then return module end

for _, file in ipairs(vim.api.nvim_get_runtime_file("lua/async.lua", true)) do
  local file_ok, candidate = pcall(dofile, file)
  if file_ok and is_async_nvim(candidate) then return candidate end
end

error "refactoring.nvim: async.nvim is required on Neovim < 0.13 (https://github.com/lewis6991/async.nvim)"
