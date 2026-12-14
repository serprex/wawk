# regex matching: ~, match, sub & gsub on lines made up in BEGIN
BEGIN {
	split("alpha beta gamma delta foo-12 bar.d 0x1f9 Mr. end! (x) zeta,9", w, " ")
	for (i = 0; i < 20000; i++) {
		s = ""
		for (j = 0; j < 8; j++) { r = (r * 1103 + 12345) % 65536; s = s w[int(r / 16) % 11 + 1] " " }
		lines[i] = s
	}
	for (k = 0; k < 10; k++) {
		for (i = 0; i < 20000; i++) {
			s = lines[i]
			if (s ~ /foo.*d/) a++
			if (s ~ /[0-9]+x?[a-f]* $/) b++
			if (s ~ /(alpha|gamma|zeta),?[0-9]* +[a-z]+!/) c++
			if (match(s, /[A-Z][a-z]*\. /)) d += RSTART + RLENGTH
			e += gsub(/[aeiou]+/, "_", s)
		}
	}
	print a, b, c, d, e
}
