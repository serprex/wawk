#!/usr/bin/env -S LC_ALL=C awk -f
# Macro assembler for WebAssembly (with GC), written in awk.
# usage: rt/make.awk a.wa [a.wasm] b.wa [b.wasm] ..
# Each .wa makes its own module, named after it unless another name follows, which can be any that doesn't end in .wa.
# Also writes a.wasm.d, a make style depfile of the files read. See readme.md for the source language.
#
# Steps: tokenize & expand macros into T[1..NT], pass A reads declarations & skips over code,
# pass B encodes code once every name is known, then sections are put together & written.
# Bytes go into buffers: BUF[name, i] with BL[name] bytes. CB is the buffer being written.

BEGIN {
	for (ARG = 1; ARG < ARGC; ARG++) {
		if (ARGV[ARG] ~ /\.wa$/) OUTS[ARG] = ARGV[ARG] "sm"
		else if ((ARG - 1) in OUTS) OUTS[ARG - 1] = ARGV[ARG]
		else usage()
	}
	if (ARGC < 2) usage()
	if (ENVIRON["LC_ALL"] != "C") {
		print "make.awk: run with LC_ALL=C, so bytes are written as is" > "/dev/stderr"
		exit 2
	}
	setup()
	for (ARG = 1; ARG < ARGC; ARG++)
		if (ARG in OUTS) make(ARGV[ARG], OUTS[ARG])
	exit 0
}

function usage() {
	print "usage: make.awk a.wa [a.wasm] b.wa [b.wasm] .." > "/dev/stderr"
	exit 2
}

function make(src, out) {
	reset()
	include(src, "")
	expand()
	passa()
	passb()
	assemble()
	writeout(out)
}

# Forget the last module. Globals that hold anything about a module must be cleared here,
# only setup's tables are kept
function reset() {
	HERE = CB = MEMNAME = MEMMOD = MEMFLD = STARTNAME = HDRN = ""
	NP = NT = P = NDEPS = NEXPAND = UNIQ = 0
	NIF = NIG = NDF = NDG = NTY = NTG = NDATA = NEXP = NPL = 0
	NSIGP = NLOC = NPARAM = SPANAT = SPANTO = 0
	HDRT = HDRI = HDRNTY = HDRBUILT = 0
	MEMIMP = MEMMIN = MEMMAX = 0
	delete BUF; delete BL; delete PS; delete PL; delete T; delete TLOC; delete INCLUDED; delete DEPS
	delete CONST; delete MACN; delete MACP; delete MACB; delete MACNB; delete NAMES; delete RESERVED
	delete TYNAME; delete TYKIND; delete TYIDX; delete TYNF; delete TYNP; delete TYNR; delete TYOPEN; delete TYSUP
	delete TYP; delete TYR; delete TYF; delete TYFM; delete TYFN; delete FIELDIX; delete SIGIDX; delete SIGPN
	delete FIDX; delete GIDX; delete TGIDX; delete TGNAME; delete TGTY; delete REFD
	delete IFNAME; delete IFMOD; delete IFFLD; delete IFTY; delete IGNAME; delete IGMOD; delete IGFLD; delete IGMUT; delete IGTY
	delete DFNAME; delete DFPN; delete DFSTART; delete DFTY; delete FLN; delete FLNM; delete LOCIDX; delete LOCNM; delete LOCTY
	delete DGNAME; delete DGMUT; delete DGSTART; delete DGSTR; delete DGTY
	delete ADDR; delete DATAIDX; delete DATAOFF; delete DB; delete DBN; delete LITSEG; delete PLNAME; delete PLLOC; delete PLAT; delete PLD; delete PLLEN
	delete EXPREF; delete EXPAT; delete EXPNAME; delete HDRF; delete SWG
}

function die(msg) {
	printf "%s: %s\n", HERE, msg > "/dev/stderr"
	exit 1
}

# Tables

function setup(   i, n, a, al) {
	for (i = 1; i < 256; i++)
		ORD[sprintf("%c", i)] = i
	NUMVT["i32"] = 127; NUMVT["i64"] = 126; NUMVT["f32"] = 125; NUMVT["f64"] = 124; NUMVT["v128"] = 123
	PACKED["i8"] = 120; PACKED["i16"] = 119
	n = split("exn 105 array 106 struct 107 i31 108 eq 109 any 110 extern 111 func 112 none 113 noextern 114 nofunc 115 noexn 116", a, " ")
	for (i = 1; i < n; i += 2)
		HEAPB[a[i]] = a[i + 1] + 0
	n = split("exnref 105 arrayref 106 structref 107 i31ref 108 eqref 109 anyref 110 externref 111 funcref 112 nullref 113 nullexternref 114 nullfuncref 115 nullexnref 116", a, " ")
	for (i = 1; i < n; i += 2)
		SHORTREF[a[i]] = a[i + 1] + 0

	op("unreachable nop", 0, "")
	op("block loop if", 2, "BT")
	op("else", 5, "")
	op("throw", 8, "TG")
	op("br br_if", 12, "L")
	op("br_table", 14, "BRT")
	op("return", 15, "")
	op("call", 16, "F")
	op("return_call", 18, "F")
	op("call_ref return_call_ref", 20, "T")
	op("drop select", 26, "")
	op("try_table", 31, "TRY")
	CATCHK["catch"] = 0; CATCHK["catch_ref"] = 1; CATCHK["catch_all"] = 2; CATCHK["catch_all_ref"] = 3
	op("select.t", 28, "VT")
	op("local.get local.set local.tee", 32, "X")
	op("global.get global.set", 35, "G")
	a[0] = "i32.load i64.load f32.load f64.load i32.load8_s i32.load8_u i32.load16_s i32.load16_u"
	a[0] = a[0] " i64.load8_s i64.load8_u i64.load16_s i64.load16_u i64.load32_s i64.load32_u"
	a[0] = a[0] " i32.store i64.store f32.store f64.store i32.store8 i32.store16 i64.store8 i64.store16 i64.store32"
	op(a[0], 40, "M")
	n = split(a[0], a, " ")
	split("2 3 2 3 0 0 1 1 0 0 1 1 2 2 2 3 2 3 0 1 0 1 2", al, " ")
	for (i = 1; i <= n; i++)
		ALIGN[a[i]] = al[i] + 0
	op("memory.size memory.grow", 63, "Z")
	op("i32.const", 65, "I32")
	op("i64.const", 66, "I64")
	op("f32.const", 67, "F32")
	op("f64.const", 68, "F64")
	op(pre("i32", "eqz eq ne lt_s lt_u gt_s gt_u le_s le_u ge_s ge_u"), 69, "")
	op(pre("i64", "eqz eq ne lt_s lt_u gt_s gt_u le_s le_u ge_s ge_u"), 80, "")
	op(pre("f32", "eq ne lt gt le ge"), 91, "")
	op(pre("f64", "eq ne lt gt le ge"), 97, "")
	op(pre("i32", "clz ctz popcnt add sub mul div_s div_u rem_s rem_u and or xor shl shr_s shr_u rotl rotr"), 103, "")
	op(pre("i64", "clz ctz popcnt add sub mul div_s div_u rem_s rem_u and or xor shl shr_s shr_u rotl rotr"), 121, "")
	op(pre("f32", "abs neg ceil floor trunc nearest sqrt add sub mul div min max copysign"), 139, "")
	op(pre("f64", "abs neg ceil floor trunc nearest sqrt add sub mul div min max copysign"), 153, "")
	a[0] = "i32.wrap_i64 i32.trunc_f32_s i32.trunc_f32_u i32.trunc_f64_s i32.trunc_f64_u"
	a[0] = a[0] " i64.extend_i32_s i64.extend_i32_u i64.trunc_f32_s i64.trunc_f32_u i64.trunc_f64_s i64.trunc_f64_u"
	a[0] = a[0] " f32.convert_i32_s f32.convert_i32_u f32.convert_i64_s f32.convert_i64_u f32.demote_f64"
	a[0] = a[0] " f64.convert_i32_s f64.convert_i32_u f64.convert_i64_s f64.convert_i64_u f64.promote_f32"
	a[0] = a[0] " i32.reinterpret_f32 i64.reinterpret_f64 f32.reinterpret_i32 f64.reinterpret_i64"
	a[0] = a[0] " i32.extend8_s i32.extend16_s i64.extend8_s i64.extend16_s i64.extend32_s"
	op(a[0], 167, "")
	op("ref.null", 208, "H")
	op("ref.is_null", 209, "")
	op("ref.func", 210, "F")
	op("ref.eq ref.as_non_null", 211, "")
	op("br_on_null br_on_non_null", 213, "L")
	# 0xfb: GC
	op("struct.new struct.new_default", 0, "T", 251)
	op("struct.get struct.get_s struct.get_u struct.set", 2, "TF", 251)
	op("array.new array.new_default", 6, "T", 251)
	op("array.new_fixed", 8, "TN", 251)
	op("array.new_data", 9, "TD", 251)
	op("array.get array.get_s array.get_u array.set", 11, "T", 251)
	op("array.len", 15, "", 251)
	op("array.fill", 16, "T", 251)
	op("array.copy", 17, "TT", 251)
	op("array.init_data", 18, "TD", 251)
	# the operand's & or ? picks the opcode, see body
	OPB["ref.test"] = 20; OPK["ref.test"] = "R"
	OPB["ref.cast"] = 22; OPK["ref.cast"] = "R"
	op("br_on_cast br_on_cast_fail", 24, "BC", 251)
	op("any.convert_extern extern.convert_any ref.i31 i31.get_s i31.get_u", 26, "", 251)
	# 0xfc
	a[0] = "i32.trunc_sat_f32_s i32.trunc_sat_f32_u i32.trunc_sat_f64_s i32.trunc_sat_f64_u"
	a[0] = a[0] " i64.trunc_sat_f32_s i64.trunc_sat_f32_u i64.trunc_sat_f64_s i64.trunc_sat_f64_u"
	op(a[0], 0, "", 252)
	op("memory.copy", 10, "ZZ", 252)
	op("memory.fill", 11, "Z", 252)
	simd()
	# not real ops: strlit TYPE "text" makes an array from a data segment of the text,
	# typeidx TYPE & datalen DATA are i32.consts of a type's index & a data segment's length
	OPB["strlit"] = ""; OPK["strlit"] = "TS"
	OPB["typeidx"] = ""; OPK["typeidx"] = "TI"
	OPB["datalen"] = ""; OPK["datalen"] = "DL"
}

# 0xfd: SIMD. LANES[op] is how many lanes the op's lane index picks from
function simd(   a, al, n, i, s) {
	s = "v128.load v128.load8x8_s v128.load8x8_u v128.load16x4_s v128.load16x4_u v128.load32x2_s v128.load32x2_u"
	s = s " v128.load8_splat v128.load16_splat v128.load32_splat v128.load64_splat v128.store"
	op(s, 0, "M", 253)
	n = split(s, a, " ")
	split("4 3 3 3 3 3 3 0 1 2 3 4", al, " ")
	for (i = 1; i <= n; i++)
		ALIGN[a[i]] = al[i] + 0
	op("v128.const", 12, "V128", 253)
	op("i8x16.shuffle", 13, "SHUF", 253)
	op("i8x16.swizzle i8x16.splat i16x8.splat i32x4.splat i64x2.splat f32x4.splat f64x2.splat", 14, "", 253)
	lanes("i8x16", "extract_lane_s extract_lane_u replace_lane", 21, 16)
	lanes("i16x8", "extract_lane_s extract_lane_u replace_lane", 24, 8)
	lanes("i32x4", "extract_lane replace_lane", 27, 4)
	lanes("i64x2", "extract_lane replace_lane", 29, 2)
	lanes("f32x4", "extract_lane replace_lane", 31, 4)
	lanes("f64x2", "extract_lane replace_lane", 33, 2)
	op(pre("i8x16", "eq ne lt_s lt_u gt_s gt_u le_s le_u ge_s ge_u"), 35, "", 253)
	op(pre("i16x8", "eq ne lt_s lt_u gt_s gt_u le_s le_u ge_s ge_u"), 45, "", 253)
	op(pre("i32x4", "eq ne lt_s lt_u gt_s gt_u le_s le_u ge_s ge_u"), 55, "", 253)
	op(pre("f32x4", "eq ne lt gt le ge"), 65, "", 253)
	op(pre("f64x2", "eq ne lt gt le ge"), 71, "", 253)
	op(pre("v128", "not and andnot or xor bitselect any_true"), 77, "", 253)
	s = "v128.load8_lane v128.load16_lane v128.load32_lane v128.load64_lane"
	s = s " v128.store8_lane v128.store16_lane v128.store32_lane v128.store64_lane"
	op(s, 84, "ML", 253)
	split(s, a, " ")
	for (i = 1; i <= 8; i++) {
		ALIGN[a[i]] = (i - 1) % 4
		LANES[a[i]] = 16 / 2^((i - 1) % 4)
	}
	op("v128.load32_zero v128.load64_zero", 92, "M", 253)
	ALIGN["v128.load32_zero"] = 2; ALIGN["v128.load64_zero"] = 3
	op("f32x4.demote_f64x2_zero f64x2.promote_low_f32x4", 94, "", 253)
	op(pre("i8x16", "abs neg popcnt all_true bitmask narrow_i16x8_s narrow_i16x8_u"), 96, "", 253)
	op(pre("f32x4", "ceil floor trunc nearest"), 103, "", 253)
	op(pre("i8x16", "shl shr_s shr_u add add_sat_s add_sat_u sub sub_sat_s sub_sat_u"), 107, "", 253)
	op("f64x2.ceil f64x2.floor", 116, "", 253)
	op(pre("i8x16", "min_s min_u max_s max_u"), 118, "", 253)
	op("f64x2.trunc i8x16.avgr_u", 122, "", 253)
	op(pre("i16x8", "extadd_pairwise_i8x16_s extadd_pairwise_i8x16_u"), 124, "", 253)
	op(pre("i32x4", "extadd_pairwise_i16x8_s extadd_pairwise_i16x8_u"), 126, "", 253)
	s = "abs neg q15mulr_sat_s all_true bitmask narrow_i32x4_s narrow_i32x4_u"
	s = s " extend_low_i8x16_s extend_high_i8x16_s extend_low_i8x16_u extend_high_i8x16_u"
	s = s " shl shr_s shr_u add add_sat_s add_sat_u sub sub_sat_s sub_sat_u"
	op(pre("i16x8", s), 128, "", 253)
	op("f64x2.nearest", 148, "", 253)
	op(pre("i16x8", "mul min_s min_u max_s max_u"), 149, "", 253)
	s = "avgr_u extmul_low_i8x16_s extmul_high_i8x16_s extmul_low_i8x16_u extmul_high_i8x16_u"
	op(pre("i16x8", s), 155, "", 253)
	op(pre("i32x4", "abs neg"), 160, "", 253)
	op(pre("i32x4", "all_true bitmask"), 163, "", 253)
	s = "extend_low_i16x8_s extend_high_i16x8_s extend_low_i16x8_u extend_high_i16x8_u shl shr_s shr_u add"
	op(pre("i32x4", s), 167, "", 253)
	op("i32x4.sub", 177, "", 253)
	op(pre("i32x4", "mul min_s min_u max_s max_u dot_i16x8_s"), 181, "", 253)
	s = "extmul_low_i16x8_s extmul_high_i16x8_s extmul_low_i16x8_u extmul_high_i16x8_u"
	op(pre("i32x4", s), 188, "", 253)
	op(pre("i64x2", "abs neg"), 192, "", 253)
	op(pre("i64x2", "all_true bitmask"), 195, "", 253)
	s = "extend_low_i32x4_s extend_high_i32x4_s extend_low_i32x4_u extend_high_i32x4_u shl shr_s shr_u add"
	op(pre("i64x2", s), 199, "", 253)
	op("i64x2.sub", 209, "", 253)
	s = "mul eq ne lt_s gt_s le_s ge_s"
	s = s " extmul_low_i32x4_s extmul_high_i32x4_s extmul_low_i32x4_u extmul_high_i32x4_u"
	op(pre("i64x2", s), 213, "", 253)
	op(pre("f32x4", "abs neg"), 224, "", 253)
	op(pre("f32x4", "sqrt add sub mul div min max pmin pmax"), 227, "", 253)
	op(pre("f64x2", "abs neg"), 236, "", 253)
	op(pre("f64x2", "sqrt add sub mul div min max pmin pmax"), 239, "", 253)
	s = "i32x4.trunc_sat_f32x4_s i32x4.trunc_sat_f32x4_u f32x4.convert_i32x4_s f32x4.convert_i32x4_u"
	s = s " i32x4.trunc_sat_f64x2_s_zero i32x4.trunc_sat_f64x2_u_zero f64x2.convert_low_i32x4_s f64x2.convert_low_i32x4_u"
	op(s, 248, "", 253)
}
function lanes(shape, names, start, n,   a, i) {
	names = pre(shape, names)
	op(names, start, "LN", 253)
	for (i = split(names, a, " "); i >= 1; i--)
		LANES[a[i]] = n
}

# Each name gets the next opcode from start, after the prefix byte if there is one.
# After a prefix the opcode is a uleb, so 128 & up take 2 bytes
function op(names, start, kind, prefix,   a, n, i, c) {
	n = split(names, a, " ")
	for (i = 1; i <= n; i++) {
		c = start + i - 1
		if (prefix != "") c = prefix " " (c < 128 ? c : c % 128 + 128 " " int(c / 128))
		OPB[a[i]] = c
		OPK[a[i]] = kind
	}
}
function pre(p, names,   a, n, i, s) {
	n = split(names, a, " ")
	s = ""
	for (i = 1; i <= n; i++)
		s = s (i > 1 ? " " : "") p "." a[i]
	return s
}

# Bytes

function b(x) { BUF[CB, BL[CB]++] = x + 0 }
function bto(buf) { CB = buf; BL[buf] = 0 }
# append buffer src to CB
function bcat(src,   i, n) {
	n = BL[src]
	for (i = 0; i < n; i++)
		BUF[CB, BL[CB]++] = BUF[src, i]
}
function uleb(n,   c) {
	n += 0
	if (n < 0 || n != int(n)) die("bad unsigned number " n)
	do {
		c = n % 128
		n = (n - c) / 128
		b(n > 0 ? c + 128 : c)
	} while (n > 0)
}
function sleb(n,   c, done) {
	n += 0
	if (n != int(n)) die("bad integer " n)
	do {
		c = n % 128
		if (c < 0) c += 128
		n = (n - c) / 128
		done = (n == 0 && c < 64) || (n == -1 && c >= 64)
		b(done ? c : c + 128)
	} while (!done)
}
function str(s,   i, n) {
	n = length(s)
	uleb(n)
	for (i = 1; i <= n; i++)
		b(ORD[substr(s, i, 1)])
}

# Literals

function isint(t) { return t ~ /^[-+]?([0-9][0-9_]*|0[xX][0-9a-fA-F_]+)$/ || t ~ /^'.+'$/ }
function isflt(t) { return t ~ /^[-+]?([0-9]+\.[0-9]*([eE][-+]?[0-9]+)?|[0-9]+[eE][-+]?[0-9]+)$/ }
function isstr(t) { return t ~ /^"/ }

function ival(t,   neg, v, i, bs) {
	if (t ~ /^'/) {
		i = sbytes(t, bs)
		if (i > 4) die("a char literal is at most 4 bytes: " t)
		# the first byte is the lowest, as a load reads them
		v = 0
		while (i > 0) v = v * 256 + bs[i--]
		return v
	}
	neg = 0
	if (t ~ /^[-+]/) {
		neg = substr(t, 1, 1) == "-"
		t = substr(t, 2)
	}
	gsub(/_/, "", t)
	if (t ~ /^0[xX][0-9a-fA-F]+$/) {
		v = 0
		for (i = 3; i <= length(t); i++)
			v = v * 16 + index("0123456789abcdef", tolower(substr(t, i, 1))) - 1
	} else if (t ~ /^[0-9]+$/) {
		v = t + 0
	} else {
		die("bad integer " t)
	}
	return neg ? -v : v
}
# i32 literals above 2^31 wrap round, so 0xffffffff is -1
function i32v(t,   v) {
	v = ival(t)
	if (v >= 2^31 && v < 2^32) v -= 2^32
	if (v < -2^31 || v >= 2^31) die("too big for i32: " t)
	return v
}

# An i64 literal as 2 halves, I64HI & I64LO, each 0 to 2^32-1. Awk numbers are doubles, exact only to 2^53.
# Literals above 2^63 wrap round, as i32v's do
function i64v(t,   s, neg, base, i, d) {
	s = t
	neg = 0
	I64HI = I64LO = 0
	if (s ~ /^'/) I64LO = ival(s)
	else {
		if (s ~ /^[-+]/) {
			neg = substr(s, 1, 1) == "-"
			s = substr(s, 2)
		}
		gsub(/_/, "", s)
		base = 10
		if (s ~ /^0[xX][0-9a-fA-F]+$/) {
			base = 16
			s = tolower(substr(s, 3))
		} else if (s !~ /^[0-9]+$/) die("bad integer " t)
		for (i = 1; i <= length(s); i++) {
			I64LO = I64LO * base + index("0123456789abcdef", substr(s, i, 1)) - 1
			d = int(I64LO / 2^32)
			I64LO -= d * 2^32
			I64HI = I64HI * base + d
			if (I64HI >= 2^32) die("too big for i64: " t)
		}
	}
	if (neg) {
		if (I64HI > 2^31 || (I64HI == 2^31 && I64LO > 0)) die("too big for i64: " t)
		I64LO = 2^32 - I64LO
		I64HI = 2^32 - 1 - I64HI
		if (I64LO == 2^32) {
			I64LO = 0
			I64HI = (I64HI + 1) % 2^32
		}
	}
}
function sleb64(t,   hi, lo, c, d, done) {
	i64v(t)
	lo = I64LO
	hi = I64HI
	if (hi >= 2^31) hi -= 2^32
	do {
		c = lo % 128
		d = hi % 128
		if (d < 0) d += 128
		lo = (lo - c) / 128 + d * 2^25
		hi = (hi - d) / 128
		done = (hi == 0 && lo == 0 && c < 64) || (hi == -1 && lo == 2^32 - 1 && c >= 64)
		b(done ? c : c + 128)
	} while (!done)
}

# Bytes of a quoted token ("text" or 'c') into out[1..n], returns n
function sbytes(tok, out,   s, n, i, L, c, d) {
	s = substr(tok, 2, length(tok) - 2)
	L = length(s)
	n = 0
	i = 1
	while (i <= L) {
		c = substr(s, i, 1)
		if (c != "\\") {
			out[++n] = ORD[c]
			i++
			continue
		}
		d = substr(s, i + 1, 1)
		i += 2
		if (d == "n") out[++n] = 10
		else if (d == "t") out[++n] = 9
		else if (d == "r") out[++n] = 13
		else if (d == "0") out[++n] = 0
		else if (d == "\\" || d == "\"" || d == "'") out[++n] = ORD[d]
		else if (d == "x") {
			out[++n] = ival("0x" substr(s, i, 2))
			i += 2
		} else die("bad escape \\" d " in " tok)
	}
	return n
}
function strtext(tok,   bs, n, i, s) {
	if (!isstr(tok)) die("expected a string, got " tok)
	n = sbytes(tok, bs)
	s = ""
	for (i = 1; i <= n; i++)
		s = s sprintf("%c", bs[i])
	return s
}

# IEEE float bits of a literal, nb is 4 or 8. Worked out with exact doubling & halving
function fbytes(t, nb,   x, sign, e, m, eb, mb, bias, r, lo, hi, i) {
	if (nb == 4) { eb = 8; mb = 23 } else { eb = 11; mb = 52 }
	bias = 2^(eb - 1) - 1
	sign = 0
	if (t ~ /^-/) { sign = 1; t = substr(t, 2) }
	else if (t ~ /^\+/) t = substr(t, 2)
	if (t == "inf") { e = 2^eb - 1; m = 0 }
	else if (t == "nan") { e = 2^eb - 1; m = 2^(mb - 1) }
	else {
		if (isint(t)) x = ival(t)
		else if (isflt(t)) x = t + 0
		else die("bad float " t)
		if (x == 0) { e = 0; m = 0 }
		else {
			e = 0
			while (x >= 2) { x /= 2; e++ }
			while (x < 1) { x *= 2; e-- }
			e += bias
			if (e <= 0) {
				# subnormal
				m = rne(x * 2^(mb - 1 + e))
				e = 0
				if (m >= 2^mb) { m -= 2^mb; e = 1 }
			} else {
				m = rne((x - 1) * 2^mb)
				if (m >= 2^mb) { m = 0; e++ }
			}
			if (e >= 2^eb - 1) { e = 2^eb - 1; m = 0 }
		}
	}
	if (nb == 4) {
		r = sign * 2^31 + e * 2^23 + m
		for (i = 0; i < 4; i++) { b(r % 256); r = int(r / 256) }
	} else {
		lo = m % 2^32
		hi = int(m / 2^32) + e * 2^20 + sign * 2^31
		for (i = 0; i < 4; i++) { b(lo % 256); lo = int(lo / 256) }
		for (i = 0; i < 4; i++) { b(hi % 256); hi = int(hi / 256) }
	}
}
# round half to even
function rne(v,   r, f) {
	r = int(v)
	f = v - r
	if (f > 0.5 || (f == 0.5 && r % 2 == 1)) r++
	return r
}

# Tokens & macros. Tokens to read are on a stack, PS[NP] is next & PL[NP] is where it's from

function include(file, from,   dir, line, ln, n, toks, locs, i, rc) {
	if (from != "" && file !~ /^\//) {
		dir = from
		sub(/[^\/]*$/, "", dir)
		file = dir file
	}
	if (file in INCLUDED) return
	INCLUDED[file] = 1
	DEPS[++NDEPS] = file
	n = 0
	ln = 0
	while ((rc = (getline line < file)) > 0) {
		ln++
		n = scanline(line, file ":" ln, toks, locs, n)
	}
	if (rc < 0) die("can't read " file)
	close(file)
	for (i = n; i >= 1; i--) {
		PS[++NP] = toks[i]
		PL[NP] = locs[i]
	}
}

# Split a line into tokens: quoted text is one token, # starts a comment
function scanline(s, at, toks, locs, n,   i, L, c, j, rest) {
	L = length(s)
	i = 1
	while (i <= L) {
		c = substr(s, i, 1)
		if (c == " " || c == "\t" || c == "\r") { i++; continue }
		if (c == "#") break
		if (c == "\"" || c == "'") {
			j = i + 1
			while (j <= L && substr(s, j, 1) != c) {
				if (substr(s, j, 1) == "\\") j++
				j++
			}
			if (j > L) { HERE = at; die("unterminated quote") }
			toks[++n] = substr(s, i, j - i + 1)
			i = j + 1
		} else {
			rest = substr(s, i)
			match(rest, /^[^ \t\r#"]+/)
			toks[++n] = substr(rest, 1, RLENGTH)
			i += RLENGTH
		}
		locs[n] = at
	}
	return n
}

function pop() {
	if (NP == 0) die("unexpected end of input")
	HERE = PL[NP]
	return PS[NP--]
}
function resolve(t) { return (t in CONST) ? CONST[t] : t }
function fileof(at) { sub(/:[0-9]+$/, "", at); return at }

# Runs macros, include, const & enum, leaving the rest in T
function expand(   t, at) {
	while (NP > 0) {
		t = pop()
		at = HERE
		if (t == "macro") defmacro()
		else if (t == "include") include(strtext(pop()), fileof(at))
		else if (t == "const") { t = pop(); CONST[t] = resolve(pop()) }
		else if (t == "enum") doenum()
		else if (t == "header") defheader(at)
		else if (t == "oneof") oneof(at)
		else if (t in MACN) callmacro(t, at)
		else {
			T[++NT] = resolve(t)
			TLOC[NT] = at
		}
	}
}

# macro NAME params.. { body }
function defmacro(   name, t, np, nb, depth) {
	name = pop()
	if (name in MACN) die("macro " name " defined twice")
	np = 0
	while ((t = pop()) != "{")
		MACP[name, ++np] = t
	nb = 0
	depth = 1
	while (1) {
		t = pop()
		if (t == "{") depth++
		else if (t == "}" && --depth == 0) break
		MACB[name, ++nb] = t
	}
	MACN[name] = np
	MACNB[name] = nb
}

# An arg is one token, or { tokens.. } which goes in where a body token is just @param.
# The body goes back on the stack, so macros in it (& in args) get expanded too
function callmacro(name, at,   np, i, t, p, val, multi, depth, n, out, j, tok, parts, m, k) {
	if (++NEXPAND > 1000000) die("macros expand forever")
	np = MACN[name]
	for (i = 1; i <= np; i++) {
		p = MACP[name, i]
		t = pop()
		if (t == "{") {
			val[p] = ""
			multi[p] = 1
			depth = 1
			n = 0
			while (1) {
				t = pop()
				if (t == "{") depth++
				else if (t == "}" && --depth == 0) break
				val[p] = (n++ ? val[p] SUBSEP : "") t
			}
		} else {
			val[p] = t
			multi[p] = 0
		}
	}
	UNIQ++
	n = 0
	for (j = 1; j <= MACNB[name]; j++) {
		tok = MACB[name, j]
		if (index(tok, "@") == 0) {
			out[++n] = tok
			continue
		}
		p = substr(tok, 2)
		if (substr(tok, 1, 1) == "@" && (p in multi) && multi[p]) {
			if (val[p] != "") {
				m = split(val[p], parts, SUBSEP)
				for (k = 1; k <= m; k++)
					out[++n] = parts[k]
			}
			continue
		}
		out[++n] = subst(tok, val, multi)
	}
	for (j = n; j >= 1; j--) {
		PS[++NP] = out[j]
		PL[NP] = at
	}
}

# @param inside a token becomes its arg, @@ becomes @ & a number new to each expansion
function subst(tok, val, multi,   out, nm) {
	out = ""
	while (match(tok, /@(@|[A-Za-z_][A-Za-z0-9_]*)/)) {
		out = out substr(tok, 1, RSTART - 1)
		nm = substr(tok, RSTART + 1, RLENGTH - 1)
		if (nm == "@") out = out "@" UNIQ
		else if (!(nm in val)) die("macro has no parameter " nm)
		else if (multi[nm]) die("block argument " nm " used inside a token")
		else out = out val[nm]
		tok = substr(tok, RSTART + RLENGTH)
	}
	return out tok
}

# oneof v { A B C .. }: 1 if v, one token, is one of the constants, else 0.
# 1 or 2 constants compare one by one. More, within 32 of each other, test a bit of a mask:
# v-lo <u span & mask >> (v-lo). The first part is 0 when v is out of range, so the shift's wrap doesn't matter
function oneof(at,   v, t, n, k, x, lo, hi, out, m, mask, seen, j) {
	v = pop()
	if (v == "{" || (v in MACN)) die("oneof wants one token for its value")
	if (pop() != "{") die("oneof wants {")
	n = 0
	while ((t = pop()) != "}") {
		if (t in MACN) die("oneof wants constants")
		x = i32v(resolve(t))
		if (x in seen) continue
		seen[x] = 1
		k[++n] = x
		if (n == 1 || x < lo) lo = x
		if (n == 1 || x > hi) hi = x
	}
	if (n == 0) die("oneof wants a constant")
	m = 0
	if (n < 3 || hi - lo >= 32) {
		for (j = 1; j <= n; j++) {
			out[++m] = v; out[++m] = k[j]; out[++m] = "i32.eq"
			if (j > 1) out[++m] = "i32.or"
		}
	} else {
		mask = 0
		for (j = 1; j <= n; j++) mask += 2 ^ (k[j] - lo)
		if (mask >= 2 ^ 31) mask -= 2 ^ 32
		out[++m] = v
		if (lo) { out[++m] = lo; out[++m] = "i32.sub" }
		out[++m] = hi - lo + 1; out[++m] = "i32.lt_u"
		out[++m] = mask; out[++m] = v
		if (lo) { out[++m] = lo; out[++m] = "i32.sub" }
		out[++m] = "i32.shr_u"; out[++m] = "i32.and"
	}
	for (j = m; j >= 1; j--) {
		PS[++NP] = out[j]
		PL[NP] = at
	}
}

# enum [start] { NAMES.. }
function doenum(   t, v) {
	t = pop()
	v = 0
	if (t != "{") {
		v = ival(resolve(t))
		if (pop() != "{") die("enum wants {")
	}
	while ((t = pop()) != "}")
		CONST[t] = v++
}

# header NAME { f1 f2 .. }: data for another module to start with, so it can share our types & call our funcs.
# NAME_types holds our rec group of types & NAME_imports an import section importing f1 f2 .. from "rt".
# NAME_f1 NAME_f2 .. are consts of their func indices there, NAME_count how many. Each f is exported
function defheader(at,   name, t, n) {
	name = pop()
	if (pop() != "{") die("header wants {")
	T[++NT] = "header"; TLOC[NT] = at
	T[++NT] = name; TLOC[NT] = at
	n = 0
	while ((t = pop()) != "}") {
		CONST[name "_" t] = n++
		T[++NT] = t; TLOC[NT] = HERE
	}
	CONST[name "_count"] = n
	T[++NT] = "}"; TLOC[NT] = at
}

# Reading T

function tk() {
	if (P > NT) die("unexpected end of input")
	HERE = TLOC[P]
	return T[P++]
}
function peek() { return P <= NT ? T[P] : "" }

# Value types: i32 i64 f32 f64 v128, &name or &abstract for a ref, ?name for a nullable ref, or a short name like eqref
function isvt(t) { return (t in NUMVT) || (t in SHORTREF) || t ~ /^[&?][A-Za-z_][A-Za-z0-9_.]*$/ }
function isst(t) { return (t in PACKED) || isvt(t) }
function vt(t,   h) {
	if (t in NUMVT) b(NUMVT[t])
	else if (t in PACKED) b(PACKED[t])
	else if (t in SHORTREF) b(SHORTREF[t])
	else if (isvt(t)) {
		h = substr(t, 2)
		if (substr(t, 1, 1) == "?") {
			if (h in HEAPB) { b(HEAPB[h]); return }
			b(99)
		} else b(100)
		heap(h)
	} else die("bad type " t)
}
function heap(h) {
	if (h in HEAPB) b(HEAPB[h])
	else sleb(tyidx(h))
}
function tyidx(n) {
	if (!(n in TYIDX)) die("no type " n)
	return TYIDX[n]
}

# Pass A: declarations

function passa(   t, i) {
	P = 1
	while (P <= NT) {
		t = tk()
		if (t == "type") decltype()
		else if (t == "func") declfunc()
		else if (t == "import") declimport()
		else if (t == "global") declglobal()
		else if (t == "string") declstring()
		else if (t == "data") decldata()
		else if (t == "reserve") declreserve()
		else if (t == "dataspan") {
			if (SPANTO) die("only one dataspan")
			SPANAT = ival(tk())
			SPANTO = ival(tk())
			if (SPANTO <= SPANAT) die("dataspan ends before it starts")
		}
		else if (t == "tag") decltag()
		else if (t == "memory") {
			MEMNAME = tk()
			MEMMIN = ival(tk())
			MEMMAX = isint(peek()) ? ival(tk()) : -1
		} else if (t == "export") {
			NEXP++
			EXPREF[NEXP] = tk()
			EXPAT[NEXP] = HERE
			EXPNAME[NEXP] = isstr(peek()) ? strtext(tk()) : EXPREF[NEXP]
		} else if (t == "start") STARTNAME = tk()
		else if (t == "header") declheader()
		else die("expected a declaration, got " t)
	}
	# imports come first in the index spaces
	for (i = 1; i <= NDF; i++)
		FIDX[DFNAME[i]] = NIF + i - 1
	for (i = 1; i <= NDG; i++)
		GIDX[DGNAME[i]] = NIG + i - 1
	place()
	for (t in ADDR)
		if (t in FIDX || t in GIDX) die(t " is both data & a func or global")
}

# Gives reserves & data without at= their addresses, one after another from dataspan's start,
# & checks that nothing with an address overlaps
function place(   i, j, at) {
	at = SPANAT
	for (i = 1; i <= NPL; i++) {
		HERE = PLLOC[i]
		if (PLD[i] >= 0) PLLEN[i] = DBN[PLD[i]]
		if (PLAT[i] < 0) {
			if (!SPANTO) die(PLNAME[i] " needs a dataspan to be put in")
			# reserves start at a multiple of 8
			if (PLD[i] < 0 && at % 8) at += 8 - at % 8
			PLAT[i] = at
			at += PLLEN[i]
			if (at > SPANTO) die("no room in dataspan for " PLNAME[i])
		}
		ADDR[PLNAME[i]] = PLAT[i]
		if (PLD[i] >= 0) DATAOFF[PLD[i]] = PLAT[i]
	}
	for (i = 2; i <= NPL; i++)
		for (j = 1; j < i; j++)
			if (PLAT[i] < PLAT[j] + PLLEN[j] && PLAT[j] < PLAT[i] + PLLEN[i]) {
				HERE = PLLOC[i]
				die(PLNAME[i] " overlaps " PLNAME[j])
			}
}
# notes that name gets an address: at, or -1 to be given one. d is its data, or -1 for a reserve of len bytes
function addplace(name, at, d, len) {
	PLNAME[++NPL] = name
	PLLOC[NPL] = HERE
	PLAT[NPL] = at
	PLD[NPL] = d
	PLLEN[NPL] = len
}
# reserve NAME bytes: room in dataspan with no data in it
function declreserve(   name, n) {
	name = tk()
	if (name in DATAIDX || name in RESERVED) die("data " name " declared twice")
	RESERVED[name] = 1
	n = ival(tk())
	if (n < 1) die("reserve wants a size")
	addplace(name, -1, -1, n)
}

function newname(name) {
	if (name in NAMES) die(name " declared twice")
	NAMES[name] = 1
}

function newtype(name, kind,   k) {
	k = NTY++
	TYKIND[k] = kind
	TYNAME[k] = name
	TYSUP[k] = -1
	TYOPEN[k] = 0
	TYNF[k] = 0
	if (name != "") {
		if (name in TYIDX) die("type " name " declared twice")
		TYIDX[name] = k
	}
	return k
}

# type NAME func params -> results
# type NAME struct [open] [sub=SUPER] { [mut] name:type .. }
# type NAME array [open] [sub=SUPER] [mut] type
# A sub struct starts with its super's fields
function decltype(   name, kind, k, t, sup, open, mut, i, j) {
	name = tk()
	kind = tk()
	if (kind == "func") {
		k = sigtype()
		if (name in TYIDX) die("type " name " declared twice")
		TYIDX[name] = k
		if (TYNAME[k] == "") TYNAME[k] = name
		return
	}
	if (kind != "struct" && kind != "array") die("type wants func, struct or array, got " kind)
	sup = ""
	open = 0
	while (1) {
		t = peek()
		if (t == "open") { open = 1; P++ }
		else if (t ~ /^sub=/) { sup = substr(t, 5); P++ }
		else break
	}
	k = newtype(name, kind)
	TYOPEN[k] = open
	if (sup != "") {
		if (!(sup in TYIDX)) die("super type " sup " has to be declared first")
		j = TYIDX[sup]
		if (TYKIND[j] != kind) die("super type " sup " is a " TYKIND[j])
		if (!TYOPEN[j]) die("type " sup " needs open to have sub types")
		TYSUP[k] = j
		if (kind == "struct")
			for (i = 0; i < TYNF[j]; i++)
				addfield(k, TYFN[j, i], TYF[j, i], TYFM[j, i])
	}
	if (kind == "struct") {
		if (tk() != "{") die("struct wants {")
		mut = 0
		while ((t = tk()) != "}") {
			if (t == "mut") { mut = 1; continue }
			if (!match(t, /^[A-Za-z_][A-Za-z0-9_]*:/)) die("field wants name:type, got " t)
			addfield(k, substr(t, 1, RLENGTH - 1), substr(t, RLENGTH + 1), mut)
			mut = 0
		}
	} else {
		mut = 0
		if (peek() == "mut") { mut = 1; P++ }
		t = tk()
		if (!isst(t)) die("bad array element type " t)
		TYNF[k] = 1
		TYF[k, 0] = t
		TYFM[k, 0] = mut
		TYFN[k, 0] = ""
	}
}
function addfield(k, nm, ty, mut,   i) {
	if (!isst(ty)) die("bad field type " ty)
	i = TYNF[k]++
	TYFN[k, i] = nm
	TYF[k, i] = ty
	TYFM[k, i] = mut
	if ((k, nm) in FIELDIX) die("field " nm " declared twice")
	FIELDIX[k, nm] = i
}

# params -> results, params being types or name:type. Names go in SIGPN[1..NSIGP]
function sigtype(   ps, rs, t) {
	ps = ""
	rs = ""
	NSIGP = 0
	while (1) {
		t = peek()
		if (match(t, /^[A-Za-z_][A-Za-z0-9_]*:/)) {
			SIGPN[++NSIGP] = substr(t, 1, RLENGTH - 1)
			t = substr(t, RLENGTH + 1)
			if (!isvt(t)) die("bad param type " t)
		} else if (isvt(t)) SIGPN[++NSIGP] = ""
		else break
		ps = ps (ps == "" ? "" : " ") t
		P++
	}
	if (peek() == "->") {
		P++
		while (isvt(peek()))
			rs = rs (rs == "" ? "" : " ") tk()
	}
	return intern(ps, rs)
}
# Func types are shared by signature: all types are one rec group, where 2 declarations are 2 distinct types
function intern(ps, rs,   key, k, n, a, i) {
	key = ps "->" rs
	if (key in SIGIDX) return SIGIDX[key]
	k = newtype("", "func")
	SIGIDX[key] = k
	n = split(ps, a, " ")
	TYNP[k] = n
	for (i = 1; i <= n; i++) TYP[k, i] = a[i]
	n = split(rs, a, " ")
	TYNR[k] = n
	for (i = 1; i <= n; i++) TYR[k, i] = a[i]
	return k
}

# func NAME params -> results, code.. end
function declfunc(   name, i, j) {
	name = tk()
	newname(name)
	i = ++NDF
	DFNAME[i] = name
	DFTY[i] = sigtype()
	for (j = 1; j <= NSIGP; j++)
		DFPN[i, j] = SIGPN[j]
	DFSTART[i] = P
	bto("skip")
	body(0)
}

# import func NAME "mod" "field" params -> results
# import global NAME "mod" "field" [mut] type
# import memory NAME "mod" "field" min [max]
function declimport(   kind, name, m, f) {
	kind = tk()
	name = tk()
	newname(name)
	m = strtext(tk())
	f = strtext(tk())
	if (kind == "func") {
		FIDX[name] = NIF
		IFNAME[NIF] = name
		IFMOD[NIF] = m
		IFFLD[NIF] = f
		IFTY[NIF] = sigtype()
		NIF++
	} else if (kind == "global") {
		GIDX[name] = NIG
		IGNAME[NIG] = name
		IGMOD[NIG] = m
		IGFLD[NIG] = f
		IGMUT[NIG] = 0
		if (peek() == "mut") { IGMUT[NIG] = 1; P++ }
		IGTY[NIG] = tk()
		if (!isvt(IGTY[NIG])) die("bad global type " IGTY[NIG])
		NIG++
	} else if (kind == "memory") {
		MEMNAME = name
		MEMIMP = 1
		MEMMOD = m
		MEMFLD = f
		MEMMIN = ival(tk())
		MEMMAX = isint(peek()) ? ival(tk()) : -1
	} else die("can't import a " kind)
}

# global NAME [mut] type [= code.. end]. Without = it starts as 0 or null
function declglobal(   name, i) {
	name = tk()
	newname(name)
	i = ++NDG
	DGNAME[i] = name
	DGMUT[i] = 0
	if (peek() == "mut") { DGMUT[i] = 1; P++ }
	DGTY[i] = tk()
	if (!isvt(DGTY[i])) die("bad global type " DGTY[i])
	DGSTART[i] = 0
	if (peek() == "=") {
		P++
		DGSTART[i] = P
		bto("skip")
		body(0)
	}
}

# string NAME TYPE "text": a global holding one array of the text's bytes
function declstring(   name, i) {
	name = tk()
	newname(name)
	i = ++NDG
	DGNAME[i] = name
	DGMUT[i] = 0
	DGSTR[i] = tk()
	DGTY[i] = "&" DGSTR[i]
	DGSTART[i] = P
	if (!isstr(tk())) die("string wants a text")
}

# tag NAME params: an exception tag
function decltag(   name) {
	name = tk()
	newname(name)
	TGIDX[name] = NTG
	TGNAME[NTG] = name
	TGTY[NTG++] = sigtype()
	if (TYNR[TGTY[NTG - 1]]) die("a tag has no results")
}

# data NAME [at=offset] items.., items being strings or bytes. Without at= place picks its address
function decldata(   name, i, n, t, bs, m, k) {
	name = tk()
	if (name in DATAIDX || name in RESERVED) die("data " name " declared twice")
	i = NDATA++
	DATAIDX[name] = i
	DATAOFF[i] = -1
	addplace(name, peek() ~ /^at=/ ? ival(substr(tk(), 4)) : -1, i, 0)
	n = 0
	while (1) {
		t = peek()
		if (isstr(t)) {
			P++
			m = sbytes(t, bs)
			for (k = 1; k <= m; k++) DB[i, n++] = bs[k]
		} else if (isint(t)) {
			P++
			k = ival(t)
			if (k < -128 || k > 255 || (t ~ /^'/ && sbytes(t, bs) != 1)) die("not a byte: " t)
			DB[i, n++] = k < 0 ? k + 256 : k
		} else break
	}
	DBN[i] = n
}

function declheader(   name, t) {
	if (HDRN != "") die("only one header")
	name = tk()
	HDRT = newdata(name "_types")
	HDRI = newdata(name "_imports")
	HDRN = 0
	while ((t = tk()) != "}") {
		HDRF[++HDRN] = t
		NEXP++
		EXPREF[NEXP] = t
		EXPAT[NEXP] = HERE
		EXPNAME[NEXP] = t
	}
}
function newdata(name,   i) {
	if (name in DATAIDX) die("data " name " declared twice")
	i = NDATA++
	DATAIDX[name] = i
	DATAOFF[i] = -1
	DBN[i] = 0
	return i
}
# Fills the header's data. Types have to be all known by then, assemble checks no more came after
function buildheader(   save, i, k, f) {
	save = CB
	HDRNTY = NTY
	bto("hdr")
	b(78)
	uleb(NTY)
	for (k = 0; k < NTY; k++) typedef(k)
	hdrdata(HDRT)
	bto("hdr")
	uleb(HDRN)
	for (i = 1; i <= HDRN; i++) {
		f = HDRF[i]
		if (!(f in FIDX) || FIDX[f] < NIF) die("header: " f " isn't a func defined here")
		str("rt")
		str(f)
		b(0)
		uleb(DFTY[FIDX[f] - NIF + 1])
	}
	hdrdata(HDRI)
	HDRBUILT = 1
	CB = save
}
function hdrdata(d,   j) {
	for (j = 0; j < BL["hdr"]; j++) DB[d, j] = BUF["hdr", j]
	DBN[d] = BL["hdr"]
}
function datalen(x,   i) {
	i = dataidx(x)
	if (HDRN != "" && (i == HDRT || i == HDRI) && !HDRBUILT) buildheader()
	return DBN[i]
}

# Code. Pass A calls this with enc 0 to step over it, which only needs the syntax.
# Pass B calls it with enc 1, once all names are known

# lbl[d] is the label of the block at depth d, els[d] says it's an if past its else.
# kd[d] marks blocks made by the shorthands below: "then" is an if whose end also ends the if it's in,
# "while" a loop waiting for its do, "loop" one that's had it, "do" the if in it, whose end loops back,
# "switch" the block around a switch, "case" the blocks a switch's cases end & "swval" the one with its value
function body(enc,   t, d, lbl, els, kd, k, ops, n, i, a, x, y, z, pv, incase, empty, fv, fl) {
	d = 0
	while (1) {
		pv = t
		t = tk()
		# a case right after switch or another case shares its body
		if (incase && t == "case") { tk(); continue }
		empty = incase
		incase = 0
		# switch $l value case A .. case B case C .. default .. end: a br_table on value, an i32.
		# Each case's body ends with a br out of the switch, unless it ends with return, unreachable or br.
		# pv is the op before, as br's label is read with it
		if (t == "switch") {
			x = ""
			if (peek() ~ /^\$/) x = tk()
			swscan()
			b(2); b(64)
			lbl[++d] = x
			kd[d] = "switch"
			for (i = SWN + SWDEF; i >= 1; i--) {
				b(2); b(64)
				lbl[++d] = ""
				kd[d] = "case"
			}
			# the first case's block holds only the value & the br_table
			kd[d] = "swval"
			continue
		}
		if (t == "case" && kd[d] == "swval") {
			if (SWMIN) { b(65); sleb(SWMIN); b(107) }
			b(14)
			uleb(SWMAX - SWMIN + 1)
			for (i = SWMIN; i <= SWMAX; i++)
				uleb((i in SWG) ? SWG[i] - 1 : SWN)
			uleb(SWN)
			b(11)
			kd[d] = ""
			d--
			tk()
			incase = 1
			continue
		}
		if (t == "case" || t == "default") {
			if (kd[d] != "case") die(t " outside a switch")
			if (t == "case") { tk(); incase = 1 }
			if (!empty && pv != "return" && pv != "unreachable" && pv != "br") {
				i = d
				while (kd[i] != "switch") i--
				b(12); uleb(d - i)
			}
			b(11)
			kd[d] = ""
			els[d] = 0
			d--
			continue
		}
		if (t == "end") {
			if (d && (kd[d] == "while" || kd[d] == "for")) die(kd[d] " without do")
			# end the body's block, step the counter, br to the loop & end the if
			if (d && kd[d] == "forbody") {
				b(11)
				kd[d] = ""
				d--
			}
			if (d && kd[d] == "fordo") {
				getset(enc, fv[d - 1], 0)
				b(65); b(1); b(106)
				getset(enc, fv[d - 1], 1)
				b(12); b(1); b(11)
				kd[d] = ""
				d--
			}
			if (d && kd[d] == "do") {
				# br to the loop, then end the if, leaving the loop's end to below
				b(12); b(1); b(11)
				kd[d] = ""
				d--
			}
			b(11)
			if (d == 0) return
			while (kd[d] == "then") { kd[d] = ""; els[d] = 0; d--; b(11) }
			els[d] = 0
			kd[d] = ""
			d--
			continue
		}
		if (t == "else") {
			if (kd[d] == "do" || kd[d] == "fordo" || kd[d] == "forbody") die("else in a do")
			els[d] = 1
		}
		# cond then: an if that's the rest of an else, sharing its end
		if (t == "then") {
			if (!els[d]) die("then outside an else")
			b(4)
			x = ""
			if (peek() ~ /^\$/) x = tk()
			blocktype(enc)
			lbl[++d] = x
			kd[d] = "then"
			continue
		}
		# while $l cond do .. end: a loop that runs its body while cond is true
		if (t == "while") {
			b(3); b(64)
			x = ""
			if (peek() ~ /^\$/) x = tk()
			lbl[++d] = x
			kd[d] = "while"
			continue
		}
		# for $l i bound.. do .. end: runs the body for i from where it is up to bound-1, adding 1 each time.
		# With $l the body is in a block $l, so br $l goes on to the next i
		if (t == "for") {
			b(3); b(64)
			x = ""
			if (peek() ~ /^\$/) x = tk()
			lbl[++d] = ""
			kd[d] = "for"
			fv[d] = tk()
			fl[d] = x
			getset(enc, fv[d], 0)
			continue
		}
		if (t == "do" && kd[d] == "for") {
			kd[d] = "loop"
			b(72)
			b(4); b(64)
			lbl[++d] = ""
			kd[d] = "fordo"
			x = fl[d - 1]
			if (x != "") {
				b(2); b(64)
				lbl[++d] = x
				kd[d] = "forbody"
			}
			continue
		}
		if (t == "do") {
			if (kd[d] != "while") die("do without while")
			kd[d] = "loop"
			b(4); b(64)
			lbl[++d] = ""
			kd[d] = "do"
			continue
		}
		if (t == "local") {
			while (match(peek(), /^[A-Za-z_][A-Za-z0-9_]*:/)) {
				x = tk()
				if (enc) addlocal(substr(x, 1, index(x, ":") - 1), substr(x, index(x, ":") + 1))
			}
			continue
		}
		if (t in OPK) {
			k = OPK[t]
			if (k == "R") {
				x = tk()
				b(251)
				b(OPB[t] + (substr(x, 1, 1) == "?"))
				if (enc) heap(substr(x, 2))
				continue
			}
			n = split(OPB[t], ops, " ")
			for (i = 1; i <= n; i++) b(ops[i])
			if (k == "") continue
			if (k == "BT") {
				x = ""
				if (peek() ~ /^\$/) x = tk()
				blocktype(enc)
				lbl[++d] = x
			} else if (k == "TRY") {
				# try_table $l -> types catch TAG $l catch_ref TAG $l catch_all $l catch_all_ref $l ..
				# A catch's label counts from outside the try_table
				x = ""
				if (peek() ~ /^\$/) x = tk()
				blocktype(enc)
				n = 0
				for (i = P; i <= NT && (T[i] in CATCHK); i += CATCHK[T[i]] < 2 ? 3 : 2) n++
				uleb(n)
				while (peek() in CATCHK) {
					y = tk()
					b(CATCHK[y])
					if (CATCHK[y] < 2) {
						z = tk()
						if (enc) uleb(tagidx(z))
					}
					z = tk()
					if (enc) uleb(labeldepth(z, lbl, d))
				}
				lbl[++d] = x
			} else if (k == "TG") {
				x = tk()
				if (enc) uleb(tagidx(x))
			} else if (k == "L") {
				x = tk()
				if (enc) uleb(labeldepth(x, lbl, d))
			} else if (k == "BRT") {
				n = split(tk(), a, ",")
				uleb(n - 1)
				if (enc) for (i = 1; i <= n; i++) uleb(labeldepth(a[i], lbl, d))
			} else if (k == "F") {
				x = tk()
				if (enc) {
					y = funcidx(x)
					uleb(y)
					if (t == "ref.func") REFD[y] = 1
				}
			} else if (k == "T") {
				x = tk()
				if (enc) uleb(tyidx(x))
			} else if (k == "TF") {
				x = tk()
				y = tk()
				if (enc) { uleb(tyidx(x)); uleb(fieldidx(x, y)) }
			} else if (k == "TT") {
				x = tk()
				y = tk()
				if (enc) { uleb(tyidx(x)); uleb(tyidx(y)) }
			} else if (k == "TN") {
				x = tk()
				y = tk()
				if (enc) { uleb(tyidx(x)); uleb(ival(y)) }
			} else if (k == "TD") {
				x = tk()
				y = tk()
				if (enc) {
					if (y in ADDR) die("data " y " is in memory, use strlit")
					uleb(tyidx(x)); uleb(dataidx(y))
				}
			} else if (k == "TI") {
				x = tk()
				if (enc) { b(65); sleb(tyidx(x)) }
			} else if (k == "DL") {
				x = tk()
				if (enc) { b(65); sleb(datalen(x)) }
			} else if (k == "TS") {
				x = tk()
				y = tk()
				if (enc) strlit(x, y)
			} else if (k == "X") {
				x = tk()
				if (enc) uleb(localidx(x))
			} else if (k == "G") {
				x = tk()
				if (enc) uleb(globalidx(x))
			} else if (k == "I32") sleb(i32v(tk()))
			else if (k == "I64") sleb64(tk())
			else if (k == "F32") fbytes(tk(), 4)
			else if (k == "F64") fbytes(tk(), 8)
			else if (k == "M") memarg(t)
			else if (k == "ML") { memarg(t); lane(LANES[t]) }
			else if (k == "LN") lane(LANES[t])
			else if (k == "SHUF") { for (i = 0; i < 16; i++) lane(32) }
			else if (k == "V128") v128const()
			else if (k == "Z") b(0)
			else if (k == "ZZ") { b(0); b(0) }
			else if (k == "H") {
				x = tk()
				if (enc) heap(x)
			} else if (k == "BC") {
				y = tk()
				x = tk()
				t = tk()
				b((substr(x, 1, 1) == "?") + 2 * (substr(t, 1, 1) == "?"))
				if (enc) { uleb(labeldepth(y, lbl, d)); heap(substr(x, 2)); heap(substr(t, 2)) }
			} else if (k == "VT") {
				x = tk()
				uleb(1)
				if (enc) vt(x)
			} else die("bad op kind " k)
			continue
		}
		# shorthands: 5 & 'c' are i32.const, 1.5 f64.const, x gets a local or global, calls a function
		# or is data x's address, =x sets a local or global, :=x tees a local
		if (isint(t)) { b(65); sleb(i32v(t)); continue }
		if (isflt(t)) { b(68); fbytes(t, 8); continue }
		if (t ~ /^:=[A-Za-z_]/) {
			b(34)
			if (enc) uleb(localidx(substr(t, 3)))
			continue
		}
		if (t ~ /^=[A-Za-z_]/) {
			if (enc) {
				x = substr(t, 2)
				if (x in LOCIDX) { b(33); uleb(LOCIDX[x]) }
				else if (x in GIDX) { b(36); uleb(GIDX[x]) }
				else die("no local or global " x)
			}
			continue
		}
		if (t ~ /^[A-Za-z_][A-Za-z0-9_.]*$/) {
			if (enc) {
				if (t in LOCIDX) { b(32); uleb(LOCIDX[t]) }
				else if (t in GIDX) { b(35); uleb(GIDX[t]) }
				else if (t in FIDX) { b(16); uleb(FIDX[t]) }
				else if (t in ADDR) { b(65); sleb(i32v(ADDR[t])) }
				else if (t in DATAIDX) die("data " t " has no address")
				else if (index(t, ".")) fields(t)
				else die("unknown word " t)
			}
			continue
		}
		die("can't read " t)
	}
}

# gets local or global x, or sets it when set is 1
function getset(enc, x, set) {
	if (!enc) return
	if (x in LOCIDX) { b(32 + set); uleb(LOCIDX[x]) }
	else if (x in GIDX) { b(35 + set); uleb(GIDX[x]) }
	else die("no local or global " x)
}

# x.f.g: local or global x, then struct.get of each field, each from the type the one before has
function fields(t,   n, a, i, ty, k, f) {
	n = split(t, a, ".")
	if (a[1] in LOCIDX) ty = LOCTY[LOCIDX[a[1]]]
	else if (a[1] in GIDX) ty = GIDX[a[1]] < NIG ? IGTY[GIDX[a[1]]] : DGTY[GIDX[a[1]] - NIG + 1]
	else die("unknown word " t)
	getset(1, a[1], 0)
	for (i = 2; i <= n; i++) {
		if (ty !~ /^[&?]/) die(a[i - 1] " in " t " isn't a ref")
		k = tyidx(substr(ty, 2))
		f = fieldidx(substr(ty, 2), a[i])
		ty = TYF[k, f]
		if (ty in PACKED) die("field " a[i] " in " t " is packed")
		b(251); b(2); uleb(k); uleb(f)
	}
}

# Reads ahead to a switch's end for its cases. Cases with no body between share a group:
# SWG[v] is the group of value v, 1 to SWN, SWDEF is 1 when there's a default
function swscan(   p, dep, t, v, last) {
	delete SWG
	SWN = 0; SWDEF = 0; SWMIN = 0; SWMAX = -1
	dep = 0
	last = 0
	for (p = P; p <= NT; p++) {
		t = T[p]
		if (t == "block" || t == "loop" || t == "if" || t == "try_table" || t == "while" || t == "for" || t == "switch") dep++
		else if (t == "end") {
			if (dep-- > 0) continue
			if (SWN == 0) die("switch without a case")
			if (SWMAX - SWMIN > 1000) die("switch cases too far apart")
			return
		} else if (dep == 0 && t == "case") {
			if (SWDEF) die("case after default")
			if (last != p - 1) SWN++
			v = i32v(T[++p])
			if (v in SWG) die("case " T[p] " twice")
			SWG[v] = SWN
			if (SWN == 1 && last == 0) { SWMIN = v; SWMAX = v }
			if (v < SWMIN) SWMIN = v
			if (v > SWMAX) SWMAX = v
			last = p
		} else if (dep == 0 && t == "default") SWDEF = 1
	}
	die("switch without end")
}

# -> types.. for results, or type=NAME for a func type. Neither is an empty block type
function blocktype(enc,   t, rs, n) {
	t = peek()
	if (t == "->") {
		P++
		rs = ""
		n = 0
		while (isvt(peek()))
			rs = rs (n++ ? " " : "") tk()
		if (n == 0) b(64)
		else if (n == 1) { if (enc) vt(rs) }
		else if (enc) sleb(intern("", rs))
	} else if (t ~ /^type=/) {
		P++
		if (enc) sleb(tyidx(substr(t, 6)))
	} else b(64)
}

# a label is $name or a number of blocks out
function labeldepth(x, lbl, d,   i) {
	if (x ~ /^[0-9]+$/) return x + 0
	for (i = d; i >= 1; i--)
		if (lbl[i] == x) return d - i
	die("no label " x)
}

# offset=N & align=N (in bytes) can follow a load or store
function memarg(t,   al, off, x) {
	al = ALIGN[t]
	off = 0
	while (1) {
		x = peek()
		if (x ~ /^offset=/) { off = ival(substr(x, 8)); P++ }
		else if (x ~ /^align=/) {
			x = ival(substr(x, 7))
			for (al = 0; 2^al < x; al++);
			if (2^al != x) die("align must be a power of 2")
			P++
		} else break
	}
	uleb(al)
	uleb(off)
}

# a lane index, below n
function lane(n,   x) {
	x = ival(tk())
	if (x < 0 || x >= n) die("lane " x " isn't in 0 to " n - 1)
	b(x)
}

# v128.const SHAPE & a number for each lane, lane 0 first
function v128const(   sh, n, nb, t, v, i, j, c) {
	sh = tk()
	if (sh !~ /^(i8x16|i16x8|i32x4|i64x2|f32x4|f64x2)$/) die("v128.const wants a shape, got " sh)
	n = substr(sh, index(sh, "x") + 1) + 0
	nb = 16 / n
	for (i = 0; i < n; i++) {
		t = tk()
		if (sh ~ /^f/) { fbytes(t, nb); continue }
		if (nb == 8) {
			i64v(t)
			for (j = 0; j < 4; j++) b(int(I64LO / 256^j) % 256)
			for (j = 0; j < 4; j++) b(int(I64HI / 256^j) % 256)
			continue
		}
		v = ival(t)
		if (v < -2^(8 * nb - 1) || v >= 2^(8 * nb)) die("too big for " sh ": " t)
		for (j = 0; j < nb; j++) {
			c = v % 256
			if (c < 0) c += 256
			b(c)
			v = (v - c) / 256
		}
	}
}

# strlit TYPE "text": i32.const 0, i32.const length, array.new_data TYPE with a data segment
# holding the text. The same text shares a segment
function strlit(ty, s,   i, n, bs, k, sz) {
	if (!isstr(s)) die("strlit wants a string, got " s)
	if (s in LITSEG) i = LITSEG[s]
	else {
		n = sbytes(s, bs)
		i = NDATA++
		DATAOFF[i] = -1
		for (k = 1; k <= n; k++) DB[i, k - 1] = bs[k]
		DBN[i] = n
		LITSEG[s] = i
	}
	k = tyidx(ty)
	if (TYKIND[k] != "array") die("strlit wants an array type")
	ty = TYF[k, 0]
	sz = ty == "i8" ? 1 : ty == "i16" ? 2 : ty == "i32" || ty == "f32" ? 4 : ty == "v128" ? 16 : 8
	if (DBN[i] % sz) die("strlit text isn't a whole number of elements")
	b(65); sleb(0)
	b(65); sleb(DBN[i] / sz)
	b(251); b(9); uleb(k); uleb(i)
}

# the start value of a string global: T[p]'s bytes & array.new_fixed, as array.new_data can't be used there
function strconst(ty, p,   k, n, i, bs) {
	HERE = TLOC[p]
	k = tyidx(ty)
	if (TYKIND[k] != "array" || TYF[k, 0] != "i8") die("string wants an array type of i8")
	n = sbytes(T[p], bs)
	if (n > 10000) die("string is too long")
	for (i = 1; i <= n; i++) { b(65); sleb(bs[i]) }
	b(251); b(8); uleb(k); uleb(n)
	b(11)
}

function addlocal(nm, ty) {
	if (!isvt(ty)) die("bad local type " ty)
	if (nm != "") {
		if (nm in LOCIDX) die("local " nm " declared twice")
		LOCIDX[nm] = NLOC
	}
	LOCTY[NLOC] = ty
	LOCNM[NLOC] = nm
	NLOC++
}
function localidx(x) {
	if (!(x in LOCIDX)) die("no local " x)
	return LOCIDX[x]
}
function globalidx(x) {
	if (!(x in GIDX)) die("no global " x)
	return GIDX[x]
}
function funcidx(x) {
	if (!(x in FIDX)) die("no function " x)
	return FIDX[x]
}
function tagidx(x) {
	if (!(x in TGIDX)) die("no tag " x)
	return TGIDX[x]
}
function dataidx(x) {
	if (!(x in DATAIDX)) die("no data " x)
	return DATAIDX[x]
}
function fieldidx(ty, f,   k) {
	k = tyidx(ty)
	if (TYKIND[k] != "struct") die(ty " isn't a struct")
	if (f ~ /^[0-9]+$/) return f + 0
	if (!((k, f) in FIELDIX)) die(ty " has no field " f)
	return FIELDIX[k, f]
}

# Pass B: code

function passb(   i, j) {
	for (i = 1; i <= NDF; i++) {
		delete LOCIDX
		NLOC = 0
		for (j = 1; j <= TYNP[DFTY[i]]; j++)
			addlocal(DFPN[i, j], TYP[DFTY[i], j])
		NPARAM = NLOC
		P = DFSTART[i]
		bto("body")
		body(1)
		bto("fn")
		localsvec()
		bcat("body")
		CB = "code"
		uleb(BL["fn"])
		bcat("fn")
		FLN[i] = NLOC
		for (j = 0; j < NLOC; j++)
			FLNM[i, j] = LOCNM[j]
	}
	bto("glob")
	for (i = 1; i <= NDG; i++) {
		vt(DGTY[i])
		b(DGMUT[i])
		if (i in DGSTR) strconst(DGSTR[i], DGSTART[i])
		else if (DGSTART[i]) {
			delete LOCIDX
			NLOC = 0
			P = DGSTART[i]
			body(1)
		} else zeroinit(DGTY[i])
	}
}

# locals past the params, runs of one type grouped
function localsvec(   j, k, n) {
	n = 0
	for (j = NPARAM; j < NLOC; j++)
		if (j == NPARAM || LOCTY[j] != LOCTY[j - 1]) n++
	uleb(n)
	j = NPARAM
	while (j < NLOC) {
		k = j
		while (k < NLOC && LOCTY[k] == LOCTY[j]) k++
		uleb(k - j)
		vt(LOCTY[j])
		j = k
	}
}

function zeroinit(t,   i) {
	if (t == "i32") { b(65); b(0) }
	else if (t == "i64") { b(66); b(0) }
	else if (t == "f32") { b(67); for (i = 0; i < 4; i++) b(0) }
	else if (t == "f64") { b(68); for (i = 0; i < 8; i++) b(0) }
	else if (t == "v128") { b(253); b(12); for (i = 0; i < 16; i++) b(0) }
	else if (t in SHORTREF) { b(208); b(SHORTREF[t]) }
	else if (substr(t, 1, 1) == "?") { b(208); heap(substr(t, 2)) }
	else die("global of type " t " needs = to start it")
	b(11)
}

# Sections

function assemble(   i, k, n) {
	bto("out")
	b(0); b(97); b(115); b(109)
	b(1); b(0); b(0); b(0)
	if (NTY) {
		bto("sec")
		uleb(1)
		b(78)
		uleb(NTY)
		for (k = 0; k < NTY; k++) typedef(k)
		section(1)
	}
	n = NIF + NIG + (MEMIMP ? 1 : 0)
	if (n) {
		bto("sec")
		uleb(n)
		for (i = 0; i < NIF; i++) { str(IFMOD[i]); str(IFFLD[i]); b(0); uleb(IFTY[i]) }
		if (MEMIMP) { str(MEMMOD); str(MEMFLD); b(2); limits() }
		for (i = 0; i < NIG; i++) { str(IGMOD[i]); str(IGFLD[i]); b(3); vt(IGTY[i]); b(IGMUT[i]) }
		section(2)
	}
	if (NDF) {
		bto("sec")
		uleb(NDF)
		for (i = 1; i <= NDF; i++) uleb(DFTY[i])
		section(3)
	}
	if (MEMNAME != "" && !MEMIMP) {
		bto("sec")
		uleb(1)
		limits()
		section(5)
	}
	if (NTG) {
		bto("sec")
		uleb(NTG)
		for (i = 0; i < NTG; i++) { b(0); uleb(TGTY[i]) }
		section(13)
	}
	if (NDG) {
		bto("sec")
		uleb(NDG)
		bcat("glob")
		section(6)
	}
	if (NEXP) {
		bto("sec")
		uleb(NEXP)
		for (i = 1; i <= NEXP; i++) exportdesc(i)
		section(7)
	}
	if (STARTNAME != "") {
		bto("sec")
		uleb(funcidx(STARTNAME))
		section(8)
	}
	# funcs ref.func names go in a declarative segment
	n = 0
	for (k in REFD) n++
	if (n) {
		bto("sec")
		uleb(1)
		uleb(3)
		b(0)
		uleb(n)
		for (k = 0; k < NIF + NDF; k++) if (k in REFD) uleb(k)
		section(9)
	}
	if (HDRN != "") {
		if (!HDRBUILT) buildheader()
		else if (HDRNTY != NTY) die("types were added after the header was made")
	}
	if (NDATA) {
		bto("sec")
		uleb(NDATA)
		section(12)
	}
	if (NDF) {
		bto("sec")
		uleb(NDF)
		bcat("code")
		section(10)
	}
	if (NDATA) {
		bto("sec")
		uleb(NDATA)
		for (i = 0; i < NDATA; i++) dataseg(i)
		section(11)
	}
	namesec()
}
function section(id) {
	CB = "out"
	b(id)
	uleb(BL["sec"])
	bcat("sec")
}

function typedef(k,   i) {
	if (TYOPEN[k] || TYSUP[k] >= 0) {
		b(TYOPEN[k] ? 80 : 79)
		if (TYSUP[k] >= 0) { uleb(1); uleb(TYSUP[k]) }
		else uleb(0)
	}
	if (TYKIND[k] == "func") {
		b(96)
		uleb(TYNP[k])
		for (i = 1; i <= TYNP[k]; i++) vt(TYP[k, i])
		uleb(TYNR[k])
		for (i = 1; i <= TYNR[k]; i++) vt(TYR[k, i])
	} else if (TYKIND[k] == "struct") {
		b(95)
		uleb(TYNF[k])
		for (i = 0; i < TYNF[k]; i++) { vt(TYF[k, i]); b(TYFM[k, i]) }
	} else {
		b(94)
		vt(TYF[k, 0])
		b(TYFM[k, 0])
	}
}

function limits() {
	if (MEMMAX >= 0) { b(1); uleb(MEMMIN); uleb(MEMMAX) }
	else { b(0); uleb(MEMMIN) }
}

function exportdesc(i,   r) {
	r = EXPREF[i]
	HERE = EXPAT[i]
	str(EXPNAME[i])
	if (r in FIDX) { b(0); uleb(FIDX[r]) }
	else if (r in GIDX) { b(3); uleb(GIDX[r]) }
	else if (r == MEMNAME) { b(2); uleb(0) }
	else if (r in TGIDX) { b(4); uleb(TGIDX[r]) }
	else die("nothing named " r " to export")
}

function dataseg(i,   j) {
	if (DATAOFF[i] < 0) uleb(1)
	else {
		uleb(0)
		b(65)
		sleb(DATAOFF[i])
		b(11)
	}
	uleb(DBN[i])
	for (j = 0; j < DBN[i]; j++) b(DB[i, j])
}

# name section, so engine errors & stack traces use our names
function namesec(   i, j, k, n) {
	bto("nm")
	str("name")
	bto("sub")
	uleb(NIF + NDF)
	for (i = 0; i < NIF; i++) { uleb(i); str(IFNAME[i]) }
	for (i = 1; i <= NDF; i++) { uleb(NIF + i - 1); str(DFNAME[i]) }
	subsec(1)
	bto("sub")
	uleb(NDF)
	for (i = 1; i <= NDF; i++) {
		uleb(NIF + i - 1)
		n = 0
		for (j = 0; j < FLN[i]; j++) if (FLNM[i, j] != "") n++
		uleb(n)
		for (j = 0; j < FLN[i]; j++)
			if (FLNM[i, j] != "") { uleb(j); str(FLNM[i, j]) }
	}
	subsec(2)
	bto("sub")
	n = 0
	for (k = 0; k < NTY; k++) if (TYNAME[k] != "") n++
	uleb(n)
	for (k = 0; k < NTY; k++)
		if (TYNAME[k] != "") { uleb(k); str(TYNAME[k]) }
	subsec(4)
	bto("sub")
	uleb(NIG + NDG)
	for (i = 0; i < NIG; i++) { uleb(i); str(IGNAME[i]) }
	for (i = 1; i <= NDG; i++) { uleb(NIG + i - 1); str(DGNAME[i]) }
	subsec(7)
	bto("sub")
	n = 0
	for (k = 0; k < NTY; k++) if (TYKIND[k] == "struct" && TYNF[k]) n++
	uleb(n)
	for (k = 0; k < NTY; k++) {
		if (TYKIND[k] != "struct" || !TYNF[k]) continue
		uleb(k)
		uleb(TYNF[k])
		for (j = 0; j < TYNF[k]; j++) { uleb(j); str(TYFN[k, j]) }
	}
	subsec(10)
	if (NTG) {
		bto("sub")
		uleb(NTG)
		for (i = 0; i < NTG; i++) { uleb(i); str(TGNAME[i]) }
		subsec(11)
	}
	CB = "out"
	b(0)
	uleb(BL["nm"])
	bcat("nm")
}
function subsec(id) {
	CB = "nm"
	b(id)
	uleb(BL["sub"])
	bcat("sub")
}

function writeout(file,   i, n, dep) {
	n = BL["out"]
	for (i = 0; i < n; i++)
		printf "%c", BUF["out", i] > file
	close(file)
	dep = file ".d"
	printf "%s:", file > dep
	for (i = 1; i <= NDEPS; i++)
		printf " %s", DEPS[i] > dep
	printf "\n" > dep
	close(dep)
}
