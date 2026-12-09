'use strict';

// rpcd object "numa" for the LuCI page: status, start/stop/restart, read and save the config.
import { popen, open, readfile, rename, stat, readlink, unlink } from 'fs';

const CONF = '/etc/numa/numa.toml', BIN = '/usr/bin/numa', INIT = '/etc/init.d/numa';
const MAX = 65536;

let ver = {};

function run(cmd) {
	let p = popen(cmd + ' 2>&1');
	let out = p ? p.read('all') : '';
	return { ok: p ? p.close() == 0 : false, out: trim(out ?? '') };
}

// Only the numa binary counts: `pidof numa` also matches the init script and the boot wrapper.
// After a package upgrade the running numa still has the old binary, which reads "<path> (deleted)".
// A zombie (exited, not yet reaped) is not running.
function pid() {
	for (let p in split(run('pidof numa').out, ' '))
		if (+p > 0 && replace(readlink(`/proc/${p}/exe`) ?? '', / \(deleted\)$/, '') == BIN &&
		    !match(readfile(`/proc/${p}/status`) ?? '', /\nState:\s+Z/)) return +p;
	return null;
}

// Dashboard address from the [server] table, with numa's defaults.
// shortcut: a line starting with "[" inside a multi-line array reads as a table header; fine for numa.toml.
function api() {
	let r = { addr: '127.0.0.1', port: 5380 }, sec = '';
	for (let l in split(readfile(CONF) ?? '', '\n')) {
		// ucode regex: no \s inside [...] (it means a literal s)
		let h = match(l, /^\s*\[\[?\s*([A-Za-z0-9_.-]+)/);
		if (h) { sec = h[1]; continue; }
		if (sec != 'server') continue;
		// TOML basic or literal string
		let m = match(l, /^\s*api_bind_addr\s*=\s*(["'])([^"']*)["']/);
		if (m) r.addr = m[2];
		m = match(l, /^\s*api_port\s*=\s*(\d+)/);
		if (m) r.port = +m[1];
	}
	return r;
}

function procinfo(p) {
	if (!p || !stat('/proc/' + p)) return {};
	let rss = match(readfile(`/proc/${p}/status`) ?? '', /VmRSS:\s+(\d+)/)?.[1];
	// shortcut: assumes 100 clock ticks per second, fix if a target differs.
	let st = split(replace(readfile(`/proc/${p}/stat`) ?? '', /^.*\) /, ''), ' ')[19];
	let up = +split(readfile('/proc/uptime') ?? '', ' ')[0];
	return { rss_kb: rss ? +rss : null, uptime_s: st ? int(up - +st / 100) : null };
}

function version() {
	let s = stat(BIN), key = `${s?.mtime}:${s?.size}`;
	// `numa --version` only runs again when the binary changed
	if (ver.key != key) ver = { key: key, v: match(run(BIN + ' --version').out, /^numa (\S+)/)?.[1] };
	return ver.v;
}

// Up means the same process is still there 3 s after the restart: a bad config exits at once.
// old: the pid before the restart, which must not count (e.g. a numa started by hand).
function healthy(old) {
	system('sleep 1');
	let p = pid();
	if (!p || p == old) return false;
	system('sleep 2');
	return pid() == p;
}

// The file can hold api_token: born 0600, then 0640 root:numa like the init sets, then it replaces the old one.
function put(s) {
	let f = CONF + '.new';
	unlink(f);
	let h = open(f, 'w', 0600), ok = h != null;
	if (ok) { ok = h.write(s) == length(s); ok = h.close() && ok; }
	ok = ok && system([ 'chgrp', 'numa', f ]) == 0 && system([ 'chmod', '0640', f ]) == 0 && rename(f, CONF);
	if (!ok) unlink(f);
	return ok;
}

const methods = {
	status: {
		call: function() {
			let p = pid(), pi = procinfo(p);
			return { running: p != null, version: version(), uptime_s: pi.uptime_s ?? null, rss_kb: pi.rss_kb ?? null, api: api() };
		}
	},

	config: {
		call: function() {
			let s = readfile(CONF);
			return s == null ? { error: 'cannot read ' + CONF } : { content: s };
		}
	},

	service: {
		args: { action: 'start' },
		call: function(req) {
			let a = req.args?.action;
			if (a != 'start' && a != 'stop' && a != 'restart') return { ok: false, error: 'bad action' };
			// detached: the init script must not block rpcd; the page re-reads status
			system(`( ${INIT} ${a} </dev/null >/dev/null 2>&1 & )`);
			return { ok: true };
		}
	},

	// Writes the file and restarts numa; if numa does not stay up, the old file goes back.
	// rpcd runs ucode calls one at a time, so a second save or a service call waits for this one.
	save: {
		args: { content: '', base: '' },
		call: function(req) {
			let s = req.args?.content, base = req.args?.base;
			if (type(s) != 'string' || length(s) > MAX || index(s, '\0') >= 0) return { ok: false, error: 'bad content' };
			let old = readfile(CONF);
			if (old == null) return { ok: false, error: 'cannot read ' + CONF };
			// base is the file as the editor loaded it: another save in between must not be lost
			if (type(base) == 'string' && base != old) return { ok: false, error: 'the file changed on the router since this page loaded. Copy your edits, then reload the page.' };
			if (s == old) return { ok: true, restarted: false };
			if (!put(s)) return { ok: false, error: 'cannot write ' + CONF };
			// a stopped numa stays stopped; the file is checked on its next start
			let before = pid();
			if (!before) return { ok: true, restarted: false };
			run(INIT + ' restart');
			if (healthy(before)) return { ok: true, restarted: true };
			// numa prints the reason (a TOML parse error has the line) and exits
			let why = run(`RUST_LOG=off timeout 3 ${BIN} -c ${CONF}`).out;
			let back = put(old);
			run(INIT + ' restart');
			return { ok: false, error: why || 'numa did not stay up with the new config', restored: back && healthy() };
		}
	}
};

return { numa: methods };
