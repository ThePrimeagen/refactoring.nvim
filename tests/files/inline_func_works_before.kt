fun square(x: Int): Int {
    return x * x
}

fun main() {
    val base = 4
    val squared = square(base)
    val more = square(3)
    val result: Int = add(2, 3)
    println(squared + more + result)
}

fun add(x: Int, y: Int) = x + y
