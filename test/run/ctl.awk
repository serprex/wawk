BEGIN {
	for (i = 1; i <= 10; i++) {
		if (i % 2) continue
		if (i > 8) break
		x = x i " "
	}
	print x
	while (j < 3) j++
	do k += 2; while (k < 5)
	print j, k, -j ^ 2, 2 ^ 10, 7 % 3, 1 / 4, 1e6, 1234567.5, 0.0001, 1 / 3
	print 10 < 9, "10" < "9", "a" "b" == "ab", !0, x ? "y" : "n"
	exit 3
}
END { print "end ran" }
