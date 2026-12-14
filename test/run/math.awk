BEGIN {
	print sin(1), cos(1), atan2(1, -1), atan2(0, -1), exp(1), log(10), sqrt(2), int(-3.7)
	print log(0), exp(1000), -log(0)
	# srand gives the seed before, starting at 1
	print srand(5), srand(7), srand()
	srand(1); a = rand(); b = rand()
	srand(1); print a == rand(), b == rand(), a != b
	for (i = 0; i < 10000; i++) { r = rand(); if (r < 0 || r >= 1) bad++ }
	print bad + 0
}
