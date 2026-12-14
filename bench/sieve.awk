# primes below 1000000, with an array indexed by number
BEGIN {
	n = 1000000
	for (i = 2; i * i < n; i++)
		if (!(i in c))
			for (j = i * i; j < n; j += i) c[j] = 1
	for (i = 2; i < n; i++) if (!(i in c)) k++
	print k
}
