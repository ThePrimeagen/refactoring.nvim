local T = MiniTest.new_set()
local api = vim.api

T["same-buffer Python extraction keeps the helper in the selected block on request"] = function()
  local buf = api.nvim_create_buf(false, true)
  api.nvim_set_current_buf(buf)
  vim.bo[buf].filetype = "python"
  vim.bo[buf].shiftwidth = 4
  vim.bo[buf].expandtab = true
  local last = "    b = a * 2"
  api.nvim_buf_set_lines(buf, 0, -1, false, { "def demo(x):", "    a = x + 1", last, "    return b" })
  api.nvim_buf_set_mark(buf, "[", 2, 0, {})
  api.nvim_buf_set_mark(buf, "]", 3, #last, {})
  local range = require("refactoring.utils").get_selected_range(buf, "v")
  MiniTest.expect.equality(range.end_col, #last)
  local config = vim.deepcopy(require("refactoring.config").get_config(buf))
  local opts = config.refactor.extract_func
  opts.python_local_helper = true
  opts.input = { "helper" }
  opts.preview_ns = api.nvim_create_namespace "test_python_block"
  require("refactoring.refactor.extract_func").extract_func("v", config)
  local lines = api.nvim_buf_get_lines(buf, 0, -1, false)
  api.nvim_buf_delete(buf, { force = true })
  MiniTest.expect.equality(lines, {
    "def demo(x):",
    "    def helper():",
    "        a = x + 1",
    "        b = a * 2",
    "",
    "        return b",
    "",
    "    b = helper()",
    "    return b",
  })
end

return T
