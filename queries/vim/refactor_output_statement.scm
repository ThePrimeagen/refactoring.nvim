[
  (let_statement)
  (set_statement)
  (range_statement)
  (try_statement)
  (autocmd_statement)
  (map_statement)
  (augroup_statement)
  (highlight_statement)
  (syntax_statement)
  (command_statement)
  (user_command)
  (command)
] @output_statement

(function_definition
  body: (_)* @output_statement.inside) @output_statement

(for_loop
  body: (_)* @output_statement.inside) @output_statement

(if_statement
  body: (_)* @output_statement.inside) @output_statement

(while_loop
  body: (_)* @output_statement.inside) @output_statement
