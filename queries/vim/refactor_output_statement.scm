;;; Ported to the tree-sitter-vim v2 grammar (tree-sitter-grammars/tree-sitter-vim,
;;; revision 70521bc): the old per-statement nodes (echo_statement,
;;; unlet_statement, normal_statement, ...) no longer exist. Only a few real
;;; statement nodes remain; everything else parses as
;;; (command name: (command_name) arguments: ...), so those are matched by
;;; command name via #any-of?.
;;; Known limitation: command-name abbreviations (e.g. `:ec`, `:s`) are not
;;; matched and are not treated as output statements.

[
  (augroup_statement)
  (autocmd_statement)
  (highlight_statement)
  (let_statement)
  (map_statement)
  (menu_statement)
  (range_statement)
  (set_statement)
  (syntax_statement)
  (try_statement)
  (command_statement)
  (command
    name: (command_name) @_cmd)
  (user_command)
] @output_statement
(#any-of? @_cmd
  "echo" "echon" "echohl" "echomsg" "echoerr"
  "execute" "call" "unlet" "return" "throw"
  "normal" "lua" "python" "perl" "ruby"
  "break" "continue" "cnext" "cprevious"
  "silent" "vertical" "belowright" "aboveleft" "topleft" "botright"
  "startinsert" "stopinsert" "scriptencoding"
  "colorscheme" "comclear" "delcommand" "filetype" "runtime"
  "wincmd" "sign" "edit" "enew" "find" "ex" "visual" "view"
  "eval" "substitute" "global" "source" "register" "options" "setfiletype" "setlocal")

(function_definition
  (body) @output_statement.inside) @output_statement

(for_loop
  (body) @output_statement.inside) @output_statement

(if_statement
  (body) @output_statement.inside) @output_statement

(while_loop
  (body) @output_statement.inside) @output_statement
