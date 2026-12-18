# records over many reads: RS changed between them, & other input & output in the middle of them
BEGIN {
	cmd = "i=0; while [ $i -lt 1500 ]; do echo \"line $i;x\"; i=$((i+1)); done"
	while ((cmd | getline s) > 0) {
		n++
		len += length(s)
		h = (h * 31 + length(s) + length(RT)) % 65521
		if (n % 100 == 0) RS = RS == "\n" ? ";" : "\n"
		if (n % 333 == 0) RS = "[;x]+"
		if (n % 333 == 5) RS = "\n"
		if (n % 250 == 0) { "echo a b" n | getline t; print n, s, t; fflush() }
	}
	print n, len
}
