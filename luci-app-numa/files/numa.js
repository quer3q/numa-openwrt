'use strict';
'require view';
'require rpc';
'require poll';
'require ui';
'require dom';

var CONF = '/etc/numa/numa.toml';

var callStatus = rpc.declare({ object: 'numa', method: 'status' });
var callConfig = rpc.declare({ object: 'numa', method: 'config' });
var callService = rpc.declare({ object: 'numa', method: 'service', params: [ 'action' ] });
var callSave = rpc.declare({ object: 'numa', method: 'save', params: [ 'content', 'base' ] });

function css() {
	if (!document.querySelector('link[data-numa]'))
		// ?v= changes with each package, so an upgrade skips the cached copy
		document.head.appendChild(E('link', { rel: 'stylesheet', href: L.resource('numa/numa.css') + '?v=@VERSION@', 'data-numa': '1' }));
}

function uptime(s) {
	if (s == null) return '?';
	var d = Math.floor(s / 86400), h = Math.floor(s % 86400 / 3600), m = Math.floor(s % 3600 / 60);
	return d ? d + ' d ' + h + ' h' : h ? h + ' h ' + m + ' min' : m + ' min';
}

// Dashboard host:port from api_bind_addr/api_port; null when it listens on loopback only.
function dash(a) {
	if (!a) return null;
	var h = a.addr;
	if (h == '' || h == '0.0.0.0' || h == '::' || h == '[::]') h = location.hostname;
	else if (/^(127\.|::1$|\[::1\]$|localhost$)/.test(h)) return null;
	if (h.indexOf(':') >= 0 && h[0] != '[') h = '[' + h + ']';
	return h + ':' + a.port;
}

function muted(t) { return E('span', { 'class': 'muted' }, [ t ]); }

// Every action asks first; Cancel has focus, so Enter or Esc never runs it by accident.
function confirm(title, text, label, danger, fn) {
	var no = E('button', { 'class': 'btn cbi-button', 'click': ui.hideModal }, [ _('Cancel') ]);
	ui.showModal(title, [
		E('p', [ text ]),
		E('div', { 'class': 'right' }, [ no, ' ',
			E('button', { 'class': 'btn cbi-button ' + (danger ? 'cbi-button-negative' : 'cbi-button-action'),
				'click': ui.createHandlerFn(this, function() { ui.hideModal(); return fn(); }) }, [ label ]) ])
	]);
	no.focus();
}

// Small TOML highlighter: comments, [sections], keys, strings, numbers, booleans.
function esc(s) { return s.replace(/&/g, '&amp;').replace(/</g, '&lt;'); }
function com(s) {
	var i = s.indexOf('#');
	return i < 0 ? esc(s) : esc(s.slice(0, i)) + '<span class="t-com">' + esc(s.slice(i)) + '</span>';
}
function val(s) {
	var out = '', i = 0, j, n;
	while (i < s.length) {
		if (s[i] == '#') { out += '<span class="t-com">' + esc(s.slice(i)) + '</span>'; break; }
		if (s[i] == '"' || s[i] == "'") {
			j = s.indexOf(s[i], i + 1);
			j = j < 0 ? s.length : j + 1;
			out += '<span class="t-str">' + esc(s.slice(i, j)) + '</span>';
			i = j;
			continue;
		}
		n = s.slice(i).match(/^(true|false|-?\d[\d_.]*)/);
		if (n && !/[A-Za-z0-9]/.test(s[i - 1] || '')) { out += '<span class="t-num">' + n[0] + '</span>'; i += n[0].length; continue; }
		out += esc(s[i]);
		i++;
	}
	return out;
}
function line(l) {
	var m;
	if (/^\s*\[/.test(l)) {
		m = l.match(/^(\s*\[\[?[^\]]*\]\]?)(.*)$/);
		return m ? '<span class="t-sec">' + esc(m[1]) + '</span>' + com(m[2]) : esc(l);
	}
	m = l.match(/^(\s*)([A-Za-z0-9_.\-"]+)(\s*=\s*)(.*)$/);
	return m ? esc(m[1]) + '<span class="t-key">' + esc(m[2]) + '</span>' + esc(m[3]) + val(m[4]) : com(l);
}

return view.extend({
	load: function() {
		css();
		// config needs write access (the file can hold api_token)
		return Promise.all([ callStatus().catch(function() { return null; }), callConfig().catch(function(e) { return { error: e.message }; }) ]);
	},

	render: function(data) {
		var st = data[0], cfg = data[1] || {}, saved = cfg.content || '', errLine = 0;

		var pill = E('span', { 'class': 'pill wait' }, [ _('Checking') ]);
		var vVer = E('dd'), vUp = E('dd'), vMem = E('dd'), vDash = E('dd');
		var bStop = E('button', { 'type': 'button', 'class': 'danger' }, [ _('Stop') ]);
		var bStart = E('button', { 'type': 'button', 'class': 'primary', 'hidden': '' }, [ _('Start') ]);
		var bRestart = E('button', { 'type': 'button' }, [ _('Restart') ]);

		function show(s) {
			var run = s && s.running;
			pill.className = 'pill' + (!s ? ' wait' : run ? '' : ' off');
			pill.textContent = !s ? _('No answer') : run ? _('Running') : _('Stopped');
			dom.content(vVer, (s && s.version) || '?');
			dom.content(vUp, run ? uptime(s.uptime_s) : muted(_('none')));
			dom.content(vMem, run && s.rss_kb != null ? Math.round(s.rss_kb / 1024) + ' MB' : muted(_('none')));
			var d = run ? dash(s.api) : null;
			dom.content(vDash, d ? E('a', { 'class': 'dash', 'href': 'http://' + d, 'target': '_blank', 'rel': 'noreferrer' }, [ d ])
				: muted(run ? _('router only') : _('none')));
			bStop.hidden = !run;
			bStart.hidden = run || !s;
			bRestart.disabled = !run;
		}
		function refresh() { return callStatus().then(show, function() { show(null); }); }

		function act(btn, action) {
			btn.setAttribute('aria-busy', 'true');
			btn.disabled = true;
			return callService(action).then(function(r) {
				if (!r || !r.ok) ui.addNotification(null, E('p', [ _('numa %s failed: %s').format(action, (r && r.error) || '?') ]), 'danger');
				// the init script runs detached; give it a moment before reading status
				return new Promise(function(ok) { setTimeout(ok, 1500); });
			}).finally(function() { btn.removeAttribute('aria-busy'); btn.disabled = false; }).then(refresh);
		}

		bStop.addEventListener('click', function() {
			confirm(_('Stop numa?'), _('dnsmasq forwards every DNS query to numa. While it is stopped, names do not resolve on the LAN or on the router.'),
				_('Stop numa'), true, function() { return act(bStop, 'stop'); });
		});
		bStart.addEventListener('click', function() {
			confirm(_('Start numa?'), _('numa starts with the current config and loads the blocklist from disk.'),
				_('Start numa'), false, function() { return act(bStart, 'start'); });
		});
		bRestart.addEventListener('click', function() {
			confirm(_('Restart numa?'), _('DNS pauses for about a second while numa restarts. The cache is emptied.'),
				_('Restart numa'), false, function() { return act(bRestart, 'restart'); });
		});

		// editor
		var src = E('textarea', { 'spellcheck': 'false', 'autocomplete': 'off', 'autocapitalize': 'off', 'wrap': 'off', 'aria-label': 'numa.toml' });
		var hl = E('pre', { 'aria-hidden': 'true' }), gut = E('pre', { 'class': 'gutter', 'aria-hidden': 'true' });
		var msg = E('p', { 'class': 'msg', 'role': 'status' }), why = E('pre', { 'class': 'why', 'hidden': '' });
		var bRevert = E('button', { 'type': 'button', 'disabled': '' }, [ _('Discard') ]);
		var bSave = E('button', { 'type': 'button', 'class': 'primary', 'disabled': '' }, [ _('Save') ]);
		src.value = saved;

		function paint() {
			var ls = src.value.split('\n');
			hl.innerHTML = ls.map(function(l, i) {
				return i + 1 == errLine ? '<span class="t-err">' + line(l) + '</span>' : line(l);
			}).join('\n') + '\n';
			gut.textContent = ls.map(function(_, i) { return i + 1; }).join('\n');
		}
		function note(cls, text, detail) {
			msg.className = 'msg' + (cls ? ' ' + cls : '');
			msg.textContent = text;
			why.textContent = detail || '';
			why.hidden = !detail;
		}
		function dirty() {
			var d = src.value != saved;
			bSave.disabled = bRevert.disabled = !d;
			if (!errLine) note(d ? 'dirty' : '', d ? _('Unsaved changes.') : _('No changes.'));
		}

		src.addEventListener('input', function() { errLine = 0; paint(); dirty(); });
		src.addEventListener('keydown', function(e) {
			if (e.key == 'Tab' && !e.shiftKey && !e.ctrlKey && !e.metaKey && !e.altKey) { e.preventDefault(); document.execCommand('insertText', false, '\t'); }
			if ((e.metaKey || e.ctrlKey) && e.key == 's') { e.preventDefault(); if (!bSave.disabled) bSave.click(); }
		});
		bRevert.addEventListener('click', function() {
			confirm(_('Discard changes?'), _('The editor goes back to the file as it is on the router. Your edits are lost.'),
				_('Discard'), true, function() {
					// re-read: after a refused stale save, the router's file is newer than the page's copy.
					// If the read fails, the loaded copy is used: the user already confirmed losing the edits.
					return callConfig().catch(function() { return null; }).then(function(c) {
						if (c && c.content != null) saved = c.content;
						src.value = saved; errLine = 0; paint(); dirty();
					});
				});
		});
		bSave.addEventListener('click', function() {
			confirm(_('Save and restart numa?'), _('The new config is written to %s and numa restarts. DNS pauses for about a second. If numa does not stay up, the old file is put back.').format(CONF),
				_('Save and restart'), false, doSave);
		});

		function doSave() {
			var text = src.value;
			bSave.setAttribute('aria-busy', 'true');
			bSave.disabled = bRevert.disabled = true;
			note('', _('Saving and restarting numa...'));
			return callSave(text, saved).then(function(r) {
				if (r && r.ok) {
					saved = text;
					errLine = 0;
					paint();
					dirty();
					note('good', r.restarted ? _('Saved. numa restarted with the new config.') : _('Saved. numa is stopped; it uses the new config when it starts.'));
				} else {
					var err = (r && r.error) || '?', m = err.match(/at line (\d+)/);
					errLine = m ? +m[1] : 0;
					paint();
					bSave.disabled = bRevert.disabled = false;
					note('bad', !r || r.restored == null ? _('Not saved: ') + err
						: r.restored ? _('Not saved: numa did not stay up with this config. The old file is back and numa runs it.')
						: _('Not saved: numa did not stay up with this config, and the old file did not start either. Check the router.'),
						r && r.restored != null ? err : null);
				}
			}, function(e) {
				bSave.disabled = bRevert.disabled = false;
				note('bad', _('Save failed: %s').format(e.message));
			}).finally(function() { bSave.removeAttribute('aria-busy'); refresh(); });
		}

		paint();
		if (cfg.content == null) {
			src.disabled = true;
			note('bad', (cfg.error || _('Cannot read %s.').format(CONF)));
		}
		else dirty();
		show(st);
		poll.add(refresh, 5);

		return E('div', { 'class': 'numa-ui' }, [
			E('section', { 'class': 'group', 'aria-labelledby': 'numa-st' }, [
				E('h3', { 'id': 'numa-st' }, [ _('Status') ]),
				E('div', { 'class': 'status' }, [
					E('dl', { 'class': 'stats' }, [
						E('div', [ E('dt', { 'class': 'visually-hidden' }, [ _('State') ]), E('dd', [ pill ]) ]),
						E('div', [ E('dt', [ _('Version') ]), vVer ]),
						E('div', [ E('dt', [ _('Uptime') ]), vUp ]),
						E('div', [ E('dt', [ _('Memory') ]), vMem ]),
						E('div', [ E('dt', [ _('Dashboard') ]), vDash ])
					]),
					E('div', { 'class': 'btns' }, [ bStop, bStart, bRestart ])
				])
			]),
			E('section', { 'class': 'group', 'aria-labelledby': 'numa-cf' }, [
				E('h3', { 'id': 'numa-cf' }, [ _('Config') ]),
				E('div', { 'class': 'ed-head' }, [
					E('p', [ E('code', [ CONF ]), '. ', _('Save writes the file and restarts numa.') ]),
					E('a', { 'href': 'https://github.com/razvandimescu/numa/blob/main/numa.toml', 'target': '_blank', 'rel': 'noreferrer' }, [ _('All options') ])
				]),
				E('div', { 'class': 'editor' }, [ gut, E('div', { 'class': 'code' }, [ hl, src ]) ]),
				E('div', { 'class': 'ed-foot' }, [ E('div', { 'class': 'msgs' }, [ msg, why ]), E('div', { 'class': 'btns' }, [ bRevert, bSave ]) ])
			])
		]);
	},

	handleSaveApply: null,
	handleSave: null,
	handleReset: null
});
