BEGIN { FS = ":"; n = 0 }
NR > 1 { s += $2; n++ }
$1 == "b", $1 == "c" { print "range", $1 }
END { print s, n, NR, s / n; print "avg " s / n }
