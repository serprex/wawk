# string keyed arrays: insert, look up, iterate, delete
BEGIN {
	for (i = 0; i < 3000000; i++) a["k" i % 50000] += i
	for (k in a) { s += a[k]; n++ }
	for (i = 0; i < 50000; i += 2) delete a["k" i]
	for (k in a) m++
	print s, n, m
}
