; fun square(x: Int): Int { return x * x }
; fun add(x: Int, y: Int) = x + y
(source_file
  (function_declaration
    (simple_identifier) @function
    (function_value_parameters)
    (function_body
      [
        (statements
          .
          (jump_expression
            "return"
            (_) @function.body)
          .)
        ("=" (_) @function.body)
      ])) @function.outside)
