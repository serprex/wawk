# number arithmetic in a tight loop
BEGIN {
	for (i = 0; i < 20000000; i++) s += i % 7 * 3 - 1
	print s
}
