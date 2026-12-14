BEGIN {
	print substr("hello", 2, 3), substr("hello", 0), substr("hello", -1, 3), substr("hello", 4, 100), substr("hello", 1.5, 2) "|" substr("hello", 9) "|" substr("hello", 2, -1) "|"
	print index("hello", "ll"), index("hello", ""), index("", "a"), index("abab", "b"), index(12345, 34)
	print length("abc"), length(12.5), length(""), length(x)
	print toupper("abc1Z"), tolower("ABc1z"), int(-3.7), int("4.9x"), int(" 12 ")
}
{ print length, length(), length($1), substr($0, 3) }
