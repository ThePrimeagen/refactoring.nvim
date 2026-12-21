; val result: Int = add(2, 3)
(statements
  (property_declaration
    (binding_pattern_kind) @_binding
    (variable_declaration) @function_call.return_value
    "="
    (call_expression
      (simple_identifier) @function_call.name @function_call
      (call_suffix
        (value_arguments
          ((value_argument) @function_call.arg
            (","
              (value_argument) @function_call.arg)*)?)))) @function_call.outside
  (#eq? @_binding "val"))

; greet(name)
(statements
  (call_expression
    (simple_identifier) @function_call.name @function_call
    (call_suffix
      (value_arguments
        ((value_argument) @function_call.arg
          (","
            (value_argument) @function_call.arg)*)?))) @function_call.outside)
