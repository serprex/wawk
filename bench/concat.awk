# builds strings & takes them apart again
BEGIN {
	for (i = 0; i < 2000000; i++) {
		s = s substr("abcdefghij", i % 10 + 1, 1)
		if (length(s) > 1000) {
			n += index(s, "jab")
			s = ""
		}
	}
	print n, length(s)
}
