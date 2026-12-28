---@module "mini.test"

local child = MiniTest.new_child_neovim()

local eq = MiniTest.expect.equality

---@type {[string]: any|{[string]: any}}
local T = MiniTest.new_set {
  hooks = {
    pre_case = function()
      child.restart { "-u", "scripts/minimal_init.lua" }
      child.bo.readonly = false
      child.lua "vim.notify = function(msg, level) if level == vim.log.levels.ERROR then error(msg) end end"
    end,
    post_once = child.stop,
  },
}

T["scope_lookup"] = MiniTest.new_set()

T["scope_lookup"]["nested and sibling lua scopes match full scan"] = function()
  local ok = child.lua_get [[(function()
    local ts = vim.treesitter
    local utils = require "refactoring.utils"
    local lines = {
      "local top = 1",
      "local function first(a)",
      "  local x = a + top",
      "  if x > 0 then",
      "    local y = x * 2",
      "    x = x + y",
      "  end",
      "  return x",
      "end",
      "local function second(a)",
      "  local x = a + 10",
      "  for i = 1, 3 do",
      "    local z = x + i",
      "    x = z",
      "  end",
      "  return x + top",
      "end",
    }
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, true, lines)
    local parser = ts.get_parser(buf, "lua")
    parser:parse(true)
    local refs = utils.get_references(buf, parser, ts.query.get("lua", "refactor_reference"))
    local scopes = utils.get_scopes(buf, parser, ts.query.get("lua", "refactor_scope"))
    local decls_by_scope = utils.get_declarations_by_scope(refs, scopes, buf)

    local scope_id = {}
    for i, si in ipairs(scopes) do
      scope_id[si] = i
    end

    -- Naive reference implementations matching original full scan
    local function naive_smaller(inner_range)
      local best_si, best_len
      for _, si in ipairs(scopes) do
        for _, s in ipairs(si.scope) do
          if vim.range(buf, s:range()):has(inner_range) then
            local len = s:byte_length()
            if not best_si or len < best_len then
              best_si = si
              best_len = len
            end
            break
          end
        end
      end
      return best_si
    end

    local function naive_scopes_for_range(ref_range)
      local rs = vim.pos(buf, ref_range.start_row, ref_range.start_col)
      local re = vim.pos(buf, ref_range.end_row, ref_range.end_col)
      local out = {}
      for _, si in ipairs(scopes) do
        for _, s in ipairs(si.scope) do
          local sr = vim.range(buf, s:range())
          if sr:has(rs) or sr:has(re) or ref_range:has(sr) then
            out[#out + 1] = si
            break
          end
        end
      end
      return out
    end

    for _, r in ipairs(refs) do
      local rr = vim.range(buf, r.identifier:range())
      local got_s = utils.scopes_for_range(buf, scopes, rr)
      local exp_s = naive_scopes_for_range(rr)
      assert(#got_s == #exp_s, "scopes_for_range count mismatch")
      for i = 1, #got_s do
        assert(got_s[i] == exp_s[i], "scopes_for_range order/element mismatch")
      end

      if r.declaration then
        local exp_sc = naive_smaller(rr)
        local ident = ts.get_node_text(r.identifier, buf)
        assert(decls_by_scope[exp_sc] and decls_by_scope[exp_sc][ident], "declaration scope mismatch")
      end

      local got_ds = utils.get_declaration_scope(decls_by_scope, scopes, r, buf)
      local sorted = {}
      for i = 1, #exp_s do
        sorted[i] = exp_s[i]
      end
      table.sort(sorted, function(a, b)
        local a_row, a_col, a_bytes = a.scope[1]:start()
        local b_row, b_col, b_bytes = b.scope[1]:start()
        if a_row ~= b_row then return a_row > b_row end
        return (a_col > b_col or a_col + a_bytes > b_col + b_bytes)
      end)
      local ident = ts.get_node_text(r.identifier, buf)
      local rstart = vim.pos(buf, rr.start_row, rr.start_col)
      local exp_ds = nil
      for _, si in ipairs(sorted) do
        local sd = decls_by_scope[si]
        if sd and sd[ident] then
          for _, d in ipairs(sd[ident]) do
            if rstart >= vim.pos(buf, d.identifier:start()) then
              exp_ds = si
              break
            end
          end
          if exp_ds then break end
        end
      end
      assert(scope_id[got_ds] == scope_id[exp_ds], "get_declaration_scope mismatch")
    end

    return true
  end)()]]
  eq(ok, true)
end

T["scope_lookup"]["disjoint multi-node scopes in go deduplicate and preserve order"] = function()
  local ok = child.lua_get [[(function()
    local ts = vim.treesitter
    local utils = require "refactoring.utils"
    local lines = {
      "package main",
      "func foo(a int, b int) int {",
      "  c := a + b",
      "  if c > 0 {",
      "    c = c + 1",
      "  }",
      "  return c",
      "}",
      "func bar(a int) int {",
      "  return a * 2",
      "}",
    }
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, true, lines)
    local parser = ts.get_parser(buf, "go")
    parser:parse(true)
    local refs = utils.get_references(buf, parser, ts.query.get("go", "refactor_reference"))
    local scopes = utils.get_scopes(buf, parser, ts.query.get("go", "refactor_scope"))

    local has_multi = false
    for _, si in ipairs(scopes) do
      if #si.scope > 1 then has_multi = true end
    end
    assert(has_multi, "expected multi-node go function scope")

    local decls_by_scope = utils.get_declarations_by_scope(refs, scopes, buf)

    -- Span across parameters and body of foo so both nodes of foo's scope overlap
    local span = vim.range(buf, 1, 0, 7, 1)
    local matched = utils.scopes_for_range(buf, scopes, span)
    local seen = {}
    for _, si in ipairs(matched) do
      assert(not seen[si], "duplicate scope returned for multi-node range")
      seen[si] = true
    end

    -- Parameter `a` inside foo body resolves to foo's scope, not bar's
    local body_a_ref = nil
    for _, r in ipairs(refs) do
      local sr = r.identifier:range()
      if sr == 2 and ts.get_node_text(r.identifier, buf) == "a" then
        body_a_ref = r
        break
      end
    end
    assert(body_a_ref, "expected reference to parameter a in foo body")
    local decl_scope = utils.get_declaration_scope(decls_by_scope, scopes, body_a_ref, buf)
    assert(decl_scope ~= nil and #decl_scope.scope == 2, "expected multi-node function scope for parameter a")
    return true
  end)()]]
  eq(ok, true)
end

T["scope_lookup"]["tie-breaking preserves first matching scope on equal byte length"] = function()
  local ok = child.lua_get [[(function()
    local utils = require "refactoring.utils"
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, true, { "local alpha = 1" })

    local function fake_node(sr, sc, er, ec, blen, sb)
      return {
        range = function()
          return sr, sc, er, ec
        end,
        start = function()
          return sr, sc, sb or sc
        end,
        byte_length = function()
          return blen
        end,
      }
    end

    -- Two distinct scopes with identical byte_length (15) containing the declaration.
    -- s2 starts later than s1 (different sort position) so index order != original order.
    local s_later = { scope = { fake_node(0, 2, 0, 15, 13, 2) } }
    local s_earlier = { scope = { fake_node(0, 0, 0, 13, 13, 0) } }
    local scopes = { s_later, s_earlier }
    local decl = {
      identifier = fake_node(0, 6, 0, 11, 5, 6),
      declaration = true,
    }
    -- Stub get_node_text for fake node
    local orig_get_node_text = vim.treesitter.get_node_text
    vim.treesitter.get_node_text = function()
      return "alpha"
    end
    local ok_call, decls_by_scope = pcall(utils.get_declarations_by_scope, { decl }, scopes, buf)
    vim.treesitter.get_node_text = orig_get_node_text
    assert(ok_call, tostring(decls_by_scope))

    -- s_later appears first in `scopes`, so strict `<` tie-breaking must pick s_later
    assert(decls_by_scope[s_later] and decls_by_scope[s_later].alpha, "tie-break must prefer earlier scope in input")
    assert(decls_by_scope[s_earlier] == nil, "later tied scope should not win")
    return true
  end)()]]
  eq(ok, true)
end

T["scope_lookup"]["exact boundary touch includes scopes at start and end"] = function()
  local ok = child.lua_get [[(function()
    local utils = require "refactoring.utils"
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, true, { "local x = 1" })

    local function fake_node(sr, sc, er, ec, blen, sb)
      return {
        range = function()
          return sr, sc, er, ec
        end,
        start = function()
          return sr, sc, sb or sc
        end,
        byte_length = function()
          return blen
        end,
      }
    end

    -- s_left ends right at query start (0, 5); s_right starts right at query end (0, 8)
    local s_left = { scope = { fake_node(0, 0, 0, 5, 5, 0) } }
    local s_right = { scope = { fake_node(0, 8, 0, 11, 3, 8) } }
    local scopes = { s_left, s_right }

    local q = vim.range(buf, 0, 5, 0, 8)
    local matched = utils.scopes_for_range(buf, scopes, q)
    assert(#matched == 2 and matched[1] == s_left and matched[2] == s_right, "boundary-touching scopes must match")

    local decl = { identifier = fake_node(0, 0, 0, 1, 1, 0), declaration = true }
    local ref = { identifier = fake_node(0, 5, 0, 8, 3, 5), declaration = false }
    local decls_by_scope = { [s_right] = { x = { decl } } }
    local orig_get_node_text = vim.treesitter.get_node_text
    vim.treesitter.get_node_text = function()
      return "x"
    end
    local ok_call, found = pcall(utils.get_declaration_scope, decls_by_scope, scopes, ref, buf)
    vim.treesitter.get_node_text = orig_get_node_text
    assert(ok_call, tostring(found))
    assert(found == s_right, "scope starting at reference end must be included")
    return true
  end)()]]
  eq(ok, true)
end

return T
