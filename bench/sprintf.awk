# number formatting with sprintf & number to string conversion
BEGIN {
	for (i = 0; i < 500000; i++) {
		s = sprintf("%d %5.2f %x %s %e", i, i / 7, i, i / 3, i * 1.5)
		n += length(s) + length(i / 9 "")
	}
	print n
}
