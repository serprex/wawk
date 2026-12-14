# regexes: ~, patterns, match, sub, gsub, FS as a regex
BEGIN {
	s = "hello world"
	print (s ~ /wor/), (s ~ "^h"), (s !~ /z/), ("ab" ~ /a{2}/), ("aab" ~ /^a{2}b$/), ("x" ~ /[[:alpha:]]/), ("5" ~ /[^0-9]/)
	print match(s, /o+ w/), RSTART, RLENGTH, match(s, /z/), RSTART, RLENGTH
	print match("xabcabcy", /(abc)+/), RLENGTH, match("ab", /a|ab/), RLENGTH
	t = s; print gsub(/o/, "0", t), t
	t = s; print sub(/l+/, "[&]", t), t
	t = s; print sub(/o/, "\\&", t), t
	t = "abc"; gsub(/x*/, "-", t); print t
	t = "xab"; gsub(/x*/, "-", t); print t
	t = "aaa"; print gsub(/^a/, "b", t), t
	t = "a.b.c"; print gsub(".", "-", t), t
	t = "a.b.c"; print gsub(/\./, "-", t), t
	print ("\x41" ~ /^[\x40-\x42]$/)
}
/^b/ { print "b line:", $0 }
/x/, /y/ { print "range:", $0 }
{ $0 = $0; gsub(/[aeiou]/, "#"); print }
END { FS = ", *"; $0 = "a,b,   c"; print NF, $3 }
