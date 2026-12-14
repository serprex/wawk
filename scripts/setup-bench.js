#!/usr/bin/env node
// Fetches the awk code that bench.js & suite.js run into bench/private (gitignored).
// Each download is pinned by sha256, then a few files are removed.
// Needs curl & tar.
//   scripts/setup-bench.js           fetch what isn't there yet
//   scripts/setup-bench.js goawk     only these
//   scripts/setup-bench.js -f        fetch again, replacing what's there
import { fileURLToPath } from "node:url";
import { execFileSync } from "node:child_process";
import crypto from "node:crypto";
import path from "node:path";
import fs from "node:fs";

const root = path.join(path.dirname(fileURLToPath(import.meta.url)), "..");
const priv = path.join(root, "bench", "private");

// name: what to call it here, also its folder in bench/private.
// dir: the folder to take from the download, once unpacked.
// remove: files not wanted
const gh = (repo, sha) => `https://github.com/${repo}/archive/${sha}.tar.gz`;
const list = [
	// GoAWK's testdata: onetrue-awk's t.* & p.* with outputs in output/, its tt.* timing tests
	// named by what they do, with foo.td to run them on, & a set of gawk's tests with .in & .ok
	{ name: "goawk", url: gh("benhoyt/goawk", "0ab4f2e897e874c43835502f186b387a90721b41"),
		sha256: "8be50d16dadea0f8a6f1c7e7c9a4520ca10649caf18f895da52c077657c031dc",
		dir: "goawk-0ab4f2e897e874c43835502f186b387a90721b41/testdata" },
	// onetrue-awk: bugs-fixed/ has .awk with .ok, testdir/ the T.* shell tests
	{ name: "onetrue", url: gh("onetrueawk/awk", "72e9b56caddb4a6f8d1405315a5183c26b8650a4"),
		sha256: "b59f2ec3f40e7446d2ca3793c829800834faf95d929eafb623c5331238eb8c9e",
		dir: "awk-72e9b56caddb4a6f8d1405315a5183c26b8650a4" },
	// counts word frequencies in the King James bible
	{ name: "countwords", url: gh("benhoyt/countwords", "d8c5cf3af2f58f4ca8b4f6d59cfd3329f815c453"),
		sha256: "0b3b427f775deb347cab67fcd6adf54cb40898a0ee6597980ae1ff36e4606d9f",
		dir: "countwords-d8c5cf3af2f58f4ca8b4f6d59cfd3329f815c453",
		remove: ["csharp", "fsharp", "haskell", "java", "rust"] },
];

const args = process.argv.slice(2);
const force = args.includes("-f");
const names = args.filter(a => a !== "-f");
for (const n of names) {
	if (!list.some(r => r.name === n)) {
		console.error(`unknown ${n}, there are: ${list.map(r => r.name).join(" ")}`);
		process.exit(1);
	}
}
const todo = list.filter(r => !names.length || names.includes(r.name));

// Downloads url to file, stopping if it isn't the given sha256
function fetch(name, url, sha256, file) {
	execFileSync("curl", ["-sSfL", "-o", file, url], { stdio: "inherit" });
	const sum = crypto.createHash("sha256").update(fs.readFileSync(file)).digest("hex");
	if (sum !== sha256) {
		console.error(`${name}: ${path.basename(file)}'s sha256 is ${sum}, expected ${sha256}`);
		process.exit(1);
	}
}

fs.mkdirSync(priv, { recursive: true });
// in bench/private, so the unpacked folder can be renamed into place
const tmp = fs.mkdtempSync(path.join(priv, ".tmp-"));
process.on("exit", () => fs.rmSync(tmp, { recursive: true, force: true }));
for (const r of todo) {
	const dest = path.join(priv, r.name);
	if (fs.existsSync(dest)) {
		if (!force) {
			console.log(`${r.name}: there already, -f to fetch again`);
			continue;
		}
		fs.rmSync(dest, { recursive: true });
	}
	const work = path.join(tmp, r.name);
	const out = path.join(work, "out");
	fs.mkdirSync(out, { recursive: true });
	const file = path.join(work, path.basename(r.url));
	fetch(r.name, r.url, r.sha256, file);
	execFileSync("tar", ["xzf", file, "-C", out]);
	fs.renameSync(path.join(out, r.dir), dest);
	for (const f of r.remove ?? []) fs.rmSync(path.join(dest, f), { recursive: true });
	console.log(`${r.name}: done`);
}
