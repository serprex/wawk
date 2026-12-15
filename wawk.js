// Loads wawk.wasm, in node or a browser, with a host that only moves bytes.
// hostio.js has the host for node, ui.js the one for a browser. A host has:
//   write(fd, bytes)  bytes is a view into wasm memory, copy it to keep it
//   read(fd, bytes) -> how many bytes it filled, 0 at the end, -1 on an error
//   open(name, kind) -> fd or -1. kind: 0 < file, 1 > file, 2 >> file, 3 | cmd, 4 cmd |
//   close(fd) -> status
//   system(cmd) -> status
//   env() -> bytes of name=value\0 ..
// A host func throws Fail to stop wasm after writing an error.
export class Fail extends Error {}

const dec = new TextDecoder();
const wasmurl = new URL('wawk.wasm', import.meta.url);
const isnode = typeof process !== 'undefined' && process.versions && process.versions.node;
// compiled once, each load instantiates it afresh
const wasm = isnode ?
	// node has fetch too, but it can't fetch file: urls
	import('node:fs/promises').then(fs => fs.readFile(wasmurl)).then(b => WebAssembly.compile(b)) :
	WebAssembly.compileStreaming(fetch(wasmurl));

export default async function load(host) {
	let mem;
	const bytes = (ptr, len) => new Uint8Array(mem.buffer, ptr, len);
	const text = (ptr, len) => dec.decode(bytes(ptr, len));
	const instance = await WebAssembly.instantiate(await wasm, {
		host: {
			write: (fd, ptr, len) => host.write(fd, bytes(ptr, len)),
			// wasm has written the error, unwind out of it
			fail() {
				throw new Fail();
			},
			read: (fd, ptr, len) => host.read(fd, bytes(ptr, len)),
			open: (ptr, len, kind) => host.open(text(ptr, len), kind),
			close: fd => host.close(fd),
			system: (ptr, len) => host.system(text(ptr, len)),
			env: () => put(host.env()),
			fmod: (a, b) => a % b,
			pow: Math.pow,
			sin: Math.sin,
			cos: Math.cos,
			atan2: Math.atan2,
			exp: Math.exp,
			log: Math.log,
			time: () => Math.floor(Date.now() / 1000),
		},
	});
	const x = instance.exports;
	mem = x.mem;
	// puts b (a Uint8Array) at 0 in memory, returns its length
	const put = b => {
		const need = Math.ceil(b.length / 65536) - mem.buffer.byteLength / 65536;
		if (need > 0) mem.grow(need);
		bytes(0, b.length).set(b);
		return b.length;
	};
	// runs f, false if wasm failed with an error it has written
	const guard = f => {
		try {
			return f();
		} catch (e) {
			if (e instanceof Fail) return false;
			throw e;
		}
	};
	return {
		exports: x,
		// src is a Uint8Array. Returns false on a syntax error
		parse: src => guard(() => x.parse(put(src)) === 1),
		dump() {
			x.dump();
		},
		// the program's module as bytes, or null on an error
		compile: () => guard(() => bytes(0, x.compile()).slice()) || null,
		// instantiates the program's module & hands its functions to the runtime
		link(code) {
			const m = new WebAssembly.Instance(new WebAssembly.Module(code), { rt: x }).exports;
			x.link(m.begin, m.main, m.end, m.setvar);
		},
		// name=value, false if it isn't one
		assign: b => x.assign(put(b)) === 1,
		addarg(b) {
			x.addarg(put(b));
		},
		// the exit status, 2 on a runtime error
		run: () => {
			const r = guard(() => x.run());
			return r === false ? 2 : r;
		},
	};
}
