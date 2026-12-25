;;; Ported to the tree-sitter-vim v2 grammar (tree-sitter-grammars/tree-sitter-vim,
;;; revision 70521bc, currently pinned by nvim-treesitter's `main` branch and used
;;; with Neovim 0.13):
;;; - dictionnary_entry was renamed to dictionary_entry (upstream spelling fix)
;;; - the per-statement nodes (unlet_statement, echo_statement, echomsg_statement,
;;;   echoerr_statement, return_statement) are gone; plain ex-commands parse as
;;;   (command name: (command_name) ...) and their expression arguments are direct
;;;   children of `command`, so these statements are matched by command name via
;;;   #any-of? (common abbreviations included)
;;; - the (argument) node no longer exists; alternations keep only
;;;   (scoped_identifier), plus (field_expression) where it replaces old arguments
;;; - list_assignment is gone: `let [a, b] = ...` parses as
;;;   (let_statement left: (list ...))
;;; - for_loop's iter: field was renamed to iterable:

(parameters
  (identifier) @reference.identifier
  (#set! declaration))

(parameters
  (default_parameter
    (identifier) @reference.identifier)
  (#set! declaration))

(let_statement
  left: (identifier) @reference.identifier
  (#set! reference_type write)
  (#set! declaration))

(let_statement
  left: (scoped_identifier) @reference.identifier
  (#set! reference_type write)
  (#set! declaration)
  (#set! field))

;; list destructuring assignment: let [a, b] = ...
(let_statement
  left: (list
    (identifier) @reference.identifier)
  (#set! reference_type write)
  (#set! declaration))

;; unlet / echo / echon / echomsg / echoerr / return -> generic command node,
;; expression arguments are direct children
((command
  name: (command_name) @_cmd
  (identifier) @reference.identifier)
  (#any-of? @_cmd
    "unlet" "unl" "echo" "ec" "ech" "echon" "echom" "echoms" "echomsg"
    "echoe" "echoer" "echoerr" "ret" "retu" "retur" "return")
  (#set! reference_type read))

((command
  name: (command_name) @_cmd
  [
    (scoped_identifier)
    (field_expression)
  ] @reference.identifier)
  (#any-of? @_cmd
    "unlet" "unl" "echo" "ec" "ech" "echon" "echom" "echoms" "echomsg"
    "echoe" "echoer" "echoerr" "ret" "retu" "retur" "return")
  (#set! reference_type read)
  (#set! field))

(binary_operation
  (identifier) @reference.identifier
  (#set! reference_type read))

(binary_operation
  (scoped_identifier) @reference.identifier
  (#set! reference_type read)
  (#set! field))

(unary_operation
  (identifier) @reference.identifier
  (#set! reference_type read))

(unary_operation
  (scoped_identifier) @reference.identifier
  (#set! reference_type read)
  (#set! field))

(if_statement
  (identifier) @reference.identifier
  (#set! reference_type read))

(if_statement
  (scoped_identifier) @reference.identifier
  (#set! reference_type read)
  (#set! field))

(call_expression
  (identifier) @reference.identifier
  (#set! reference_type read)
  (#set! function_call_identifier))

(call_expression
  (scoped_identifier) @reference.identifier
  (#set! reference_type read)
  (#set! function_call_identifier)
  (#set! field))

(field_expression
  value: (identifier) @reference.identifier
  (#set! reference_type read))

(field_expression
  value: (scoped_identifier) @reference.identifier
  (#set! reference_type read)
  (#set! field))

(dictionary_entry
  (identifier) @reference.identifier
  (#set! reference_type read))

(dictionary_entry
  (scoped_identifier) @reference.identifier
  (#set! reference_type read)
  (#set! field))

(index_expression
  (identifier) @reference.identifier
  (#set! reference_type read))

(index_expression
  (scoped_identifier) @reference.identifier
  (#set! reference_type read)
  (#set! field))

(for_loop
  variable: (identifier) @reference.identifier
  (#set! reference_type write)
  (#set! declaration))

(for_loop
  variable: (scoped_identifier) @reference.identifier
  (#set! reference_type write)
  (#set! declaration)
  (#set! field))

(for_loop
  iterable: (identifier) @reference.identifier
  (#set! reference_type read))

(for_loop
  iterable: (scoped_identifier) @reference.identifier
  (#set! reference_type read)
  (#set! field))

(while_loop
  condition: (identifier) @reference.identifier
  (#set! reference_type read))

(while_loop
  condition: (scoped_identifier) @reference.identifier
  (#set! reference_type read)
  (#set! field))

(function_declaration
  name: (identifier) @reference.identifier
  (#set! declaration))

(function_declaration
  name: (scoped_identifier) @reference.identifier
  (#set! declaration)
  (#set! field))
