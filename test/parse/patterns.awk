BEGIN { FS = ":" }
/^#/ { next }
NR == 1, /end/ { print $1, $2 > "out" }
$3 > 100
END { print NR }
