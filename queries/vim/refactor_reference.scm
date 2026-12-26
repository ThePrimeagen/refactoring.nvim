(parameters
  (identifier) @reference.identifier
  (#set! declaration))

(parameters
  (default_parameter
    (identifier) @reference.identifier)
  (#set! declaration))

(let_statement
  (identifier) @reference.identifier
  (#set! reference_type write)
  (#set! declaration))

(let_statement
  (scoped_identifier) @reference.identifier
  (#set! reference_type write)
  (#set! declaration)
  (#set! field))

(let_statement
  (list
    (identifier) @reference.identifier)
  (#set! reference_type write)
  (#set! declaration))

(let_statement
  (list
    (scoped_identifier) @reference.identifier)
  (#set! reference_type write)
  (#set! declaration)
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

(command
  (identifier) @reference.identifier
  (#set! reference_type read))

(command
  (scoped_identifier) @reference.identifier
  (#set! reference_type read)
  (#set! field))

(function_declaration
  name: (identifier) @reference.identifier
  (#set! declaration))

(function_declaration
  name: (scoped_identifier) @reference.identifier
  (#set! declaration)
  (#set! field))
