# arrays: elements, in, delete, for in, SUBSEP, split, & arrays passed to functions
function fill(a, n,   i) { for (i = 1; i <= n; i++) a[i] = i * i }
function count(a,   k, n) { for (k in a) n++; return n }
function local(x,   loc) { loc[x] = x; return length(loc) }
BEGIN {
	a["x"] = 1; a[2] = "two"; a[1, 2] = 12
	print length(a), ("x" in a), ("y" in a), ((1, 2) in a), (2 in a), ("2" in a)
	delete a["x"]; print length(a), ("x" in a)
	if (a["new"] == "") print "made by looking", length(a)
	delete a; print length(a)
	a[5]++; a[5] += 2; print a[5]
	fill(sq, 4); print count(sq), sq[3]
	fill(fresh, 2); print length(fresh)
	print local(1) local(2)
	n = split("a b  c", p); print n, p[1], p[3]
	n = split("a:b::c", p, ":"); print n, p[3], p[4]
	n = split("a1b22c", p, /[0-9]+/); print n, p[1], p[2], p[3]
	n = split("", p); print n, length(p)
	n = split("abc", p, ""); print n, p[2]
	for (i = 1; i <= 3; i++) for (j = 1; j <= 3; j++) m[i, j] = i + j
	for (i = 1; i <= 3; i++) delete m[i, i]
	for (k in m) { split(k, ij, SUBSEP); s += ij[1] * 10 + ij[2] }
	print length(m), s
}
{ w[$1]++ }
END { for (k in w) print k, w[k] }
