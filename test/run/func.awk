# user functions: recursion, return, locals as extra params, missing args, next & exit from inside
function fib(n) { return n < 2 ? n : fib(n-1) + fib(n-2) }
function loc(a,   b, c) { b = a * 2; c = b "x"; return c }
function noret(x) { x = 5 }
function two(a, b) { print "two", a, b, length(b) }
function said() { print "<said>"; return "s" }
function skip() { if ($0 == "b") next }
function stop(n) { if (n > 2) exit 3; return n }
BEGIN {
	print fib(20)
	print loc(3)
	print "[" noret(1) "]"
	two(1)
	two(1, "ab")
	x = 4
	noret(x)
	print x
	# the args are made before print writes any
	print "before", said()
}
{ skip(); print }
END {
	for (i = 0; i < 5; i++) print stop(i)
	print "not reached"
}
