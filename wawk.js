// Loads wawk.wasm. The host only moves bytes: source & args into memory, output out through write,
// input in through read. It also instantiates the module compile makes for the program.
// Commands run to the end when started, as node can only wait on them that way: a command read by
// getline runs when opened & its output is kept, one printed to gets all its input when closed
import fs from 'node:fs';
import os from 'node:os';
import { spawnSync } from 'node:child_process';

class Fail extends Error {}

export default async function load(write = (fd, bytes) => fs.writeSync(fd, bytes)) {
	const wasm = fs.readFileSync(new URL('wawk.wasm', import.meta.url));
	let mem;
	const bytes = (ptr, len) => new Uint8Array(mem.buffer, ptr, len);
	const text = (ptr, len) => Buffer.from(bytes(ptr, len)).toString();
	// commands by handle, numbered from 1<<20 to stay clear of fds.
	// { cmd, chunks } for output to one, { out, pos, status } for input from one
	const pipes = new Map();
	let npipe = 1 << 20;
	// runs cmd in sh with input, or our stdin, & writes its output. Gives its exit status
	const sh = (cmd, input) => {
		const r = spawnSync('/bin/sh', ['-c', cmd], {
			input,
			stdio: [input === undefined ? 'inherit' : 'pipe', 'pipe', 'inherit'],
			maxBuffer: Infinity,
		});
		if (r.error) return { out: Buffer.alloc(0), status: -1 };
		const status = r.status ?? 256 + (os.constants.signals[r.signal] ?? 0);
		return { out: r.stdout, status };
	};
	const { instance } = await WebAssembly.instantiate(wasm, {
		host: {
			// a failed write, such as EPIPE or a full disk, is an error, so the exit status is 2
			write(fd, ptr, len) {
				const p = pipes.get(fd);
				try {
					if (p) p.chunks.push(bytes(ptr, len).slice());
					else if (fd <= 2) write(fd, bytes(ptr, len).slice());
					else fs.writeSync(fd, bytes(ptr, len));
				} catch (e) {
					try {
						fs.writeSync(2, `wawk: write error: ${e.code ?? e.message}\n`);
					} catch {}
					throw new Fail();
				}
			},
			// wasm has written the error, unwind out of it
			fail() {
				throw new Fail();
			},
			read(fd, ptr, len) {
				const p = pipes.get(fd);
				if (p) {
					const n = Math.min(len, p.out.length - p.pos);
					bytes(ptr, n).set(p.out.subarray(p.pos, p.pos + n));
					p.pos += n;
					return n;
				}
				try {
					return fs.readSync(fd, bytes(ptr, len));
				} catch (e) {
					if (e.code === 'EOF') return 0;
					if (e.code === 'EAGAIN') return fs.readSync(fd, bytes(ptr, len));
					return -1;
				}
			},
			// kind: 0 < file, 1 > file, 2 >> file, 3 | cmd, 4 cmd |
			open(ptr, len, kind) {
				const name = text(ptr, len);
				if (kind === 3) {
					pipes.set(npipe, { cmd: name, chunks: [] });
					return npipe++;
				}
				if (kind === 4) {
					const r = sh(name);
					pipes.set(npipe, { out: r.out, pos: 0, status: r.status });
					return npipe++;
				}
				if (kind === 0 && (name === '-' || name === '/dev/stdin')) return 0;
				try {
					return fs.openSync(name, ['r', 'w', 'a'][kind]);
				} catch {
					return -1;
				}
			},
			close(fd) {
				const p = pipes.get(fd);
				if (p) {
					pipes.delete(fd);
					if (!p.chunks) return p.status;
					const r = sh(p.cmd, Buffer.concat(p.chunks));
					if (r.out.length) write(1, r.out);
					return r.status;
				}
				if (fd > 2) fs.closeSync(fd);
				return 0;
			},
			system(ptr, len) {
				const r = sh(text(ptr, len));
				if (r.out.length) write(1, r.out);
				return r.status;
			},
			env: () =>
				put(Buffer.from(Object.entries(process.env).map(([k, v]) => `${k}=${v}\0`).join(''))),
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
