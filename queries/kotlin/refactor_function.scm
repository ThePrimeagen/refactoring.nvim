; fun add(x: Int, y: Int) = x + y
; fun square(x: Int): Int { return x * x }
(source_file
  (function_declaration
    .
    (simple_identifier)
    .
    (function_value_parameters
      ((parameter
        (simple_identifier) @function.arg)
        (","
          (parameter
            (simple_identifier) @function.arg))*)?)
    [
      (function_body
        (statements) @function.body)
      (function_body
        "="
        (_) @return.value) @function.body @return
    ]) @function)

; return x * x
(jump_expression
  "return"
  (_)? @return.value) @return
