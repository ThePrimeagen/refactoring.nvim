; val squared = square(base)
; val result: Int = add(2, 3)
(statements
  (property_declaration
    (binding_pattern_kind) @_binding
    (variable_declaration)
    "="
    (call_expression
      (simple_identifier) @function_call.name @function_call
      .
      (call_suffix
        .
        (value_arguments)
        .)) @function_call.outside)
  (#eq? @_binding "val"))
