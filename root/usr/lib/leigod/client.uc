#!/usr/bin/ucode
// SPDX-License-Identifier: Apache-2.0
// Native OpenWrt ucode client for Leigod Companion & Emulate modes:
// multi-account QR auth & validity ping, persistent PC game catalog,
// Game Presets & MAC-based Device Presets with 4-tier dynamic IP mapping,
// timer pause/resume, router-side latency probe, and acc-gw control.
// Zero external runtime dependencies beyond OpenWrt built-ins (ucode, curl, gzip).

import * as fs from 'fs';

const SESSION_DIR   = '/etc/leigod';
const SESSION_FILE  = '/etc/leigod/session.json';
const SESSION_LOCK  = '/etc/leigod/.session.lock';
const PC_STATE_FILE = '/tmp/leigod_pc_state.json';
const GAME_INDEX    = '/tmp/leigod_games_index.json';
const GAME_INDEX_GZ = '/etc/leigod/games_index.json.gz';
const CORE_CONF     = '/tmp/acc/acc_core_conf.json';
const QR_TMP_FILE   = '/tmp/leigod_qr.jpg';
const QR_WEB_LINK   = '/www/luci-static/resources/leigod/qr.jpg';
const QR_HW_FILE    = '/tmp/leigod_qr_hw.txt';
const IP_GEO_CACHE  = '/tmp/leigod_ip_geo.json';
const PROV_DELAY_CACHE = '/tmp/leigod_province_delay.json';
const PROV_DELAY_URL = 'https://update.leigod.com/pc/game_list/province_delay/province_delay.json';
const IDLE_METER    = '/tmp/leigod_idle_meter.state';
const PING_CACHE    = '/tmp/leigod_ping_cache.json';
const CLIENT_VER    = '11.3.3.5';
const ENGINE_VER    = '2.1.26.2';
const GAME_LIST_URL = 'https://update.leigod.com/pc/game_list/pc_leigod2025v11301_game_list_zh_CN_1.json';

// ---------------------------------------------------------------------------
// Utility & Crypto: RC4(key="abc") + RFC 1950 zlib (via /bin/gzip) + Base64
// ---------------------------------------------------------------------------

let _rand_seed = time() ^ 0x5a5a;
try {
	let uf = fs.open('/dev/urandom', 'r');
	if (uf) {
		let ub = uf.read(4);
		uf.close();
		if (ub && length(ub) == 4)
			_rand_seed = ((ord(ub, 0) << 24) | (ord(ub, 1) << 16) | (ord(ub, 2) << 8) | ord(ub, 3)) & 0x7fffffff;
	}
} catch (e) {}
function math_rand() {
	_rand_seed = (_rand_seed * 1103515245 + 12345) & 0x7fffffff;
	return _rand_seed;
}

function tmp_path(tag) {
	return sprintf('/tmp/_lg_%s_%d_%d', tag, time(), math_rand());
}

function gen_id(prefix) {
	return sprintf('%s_%d_%04x', prefix || 'id', time(), math_rand() & 0xffff);
}

function is_ipv4(v) {
	let m = match(trim(sprintf('%s', v || '')), /^([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})$/);
	if (!m)
		return false;
	for (let i = 1; i <= 4; i++) {
		if (int(m[i]) > 255)
			return false;
	}
	return true;
}

function is_mac(v) {
	return match(lc(trim(sprintf('%s', v || ''))), /^([0-9a-f]{2}:){5}[0-9a-f]{2}$/) != null;
}

// POSIX single-quote escaping for values passed into a shell command line.
function sh_quote(s) {
	return "'" + replace(sprintf('%s', s || ''), /'/g, "'\\''") + "'";
}

function rc4(data, key) {
	let S = [];
	for (let i = 0; i < 256; i++)
		S[i] = i;
	let klen = length(key);
	let j = 0;
	for (let i = 0; i < 256; i++) {
		j = (j + S[i] + ord(key, i % klen)) & 255;
		let tmp = S[i]; S[i] = S[j]; S[j] = tmp;
	}
	let out = [];
	let i = 0; j = 0;
	let dlen = length(data);
	for (let n = 0; n < dlen; n++) {
		i = (i + 1) & 255;
		j = (j + S[i]) & 255;
		let tmp = S[i]; S[i] = S[j]; S[j] = tmp;
		push(out, chr(ord(data, n) ^ S[(S[i] + S[j]) & 255]));
	}
	return join('', out);
}

function adler32_be(data) {
	let a = 1, b = 0;
	let len = length(data);
	for (let i = 0; i < len; i++) {
		a = (a + ord(data, i)) % 65521;
		b = (b + a) % 65521;
	}
	return chr((b >> 8) & 255) + chr(b & 255) + chr((a >> 8) & 255) + chr(a & 255);
}

function zlib_deflate(plain) {
	let ti = tmp_path('zin');
	let tg = tmp_path('zgz');
	fs.writefile(ti, plain);
	system(['sh', '-c', 'gzip -c ' + ti + ' > ' + tg]);
	let gz = fs.readfile(tg);
	fs.unlink(ti);
	fs.unlink(tg);
	if (!gz || length(gz) < 18)
		return null;
	let flg = ord(gz, 3);
	let off = 10;
	if (flg & 4)
		off += 2 + (ord(gz, off) | (ord(gz, off + 1) << 8));
	if (flg & 8) {
		while (off < length(gz) && ord(gz, off) != 0) off++;
		off++;
	}
	if (flg & 16) {
		while (off < length(gz) && ord(gz, off) != 0) off++;
		off++;
	}
	if (flg & 2)
		off += 2;
	let raw = substr(gz, off, length(gz) - off - 8);
	return '\x78\x9c' + raw + adler32_be(plain);
}

function zlib_inflate(zdata) {
	if (!zdata || length(zdata) < 6)
		return null;
	let raw = substr(zdata, 2, length(zdata) - 6);
	let tg = tmp_path('igz');
	let to = tmp_path('iout');
	fs.writefile(tg, '\x1f\x8b\x08\x00\x00\x00\x00\x00\x00\x03' + raw + '\x00\x00\x00\x00\x00\x00\x00\x00');
	system(['sh', '-c', 'gzip -dc ' + tg + ' > ' + to + ' 2>/dev/null']);
	let plain = fs.readfile(to);
	fs.unlink(tg);
	fs.unlink(to);
	return plain;
}

function lg_encrypt(obj) {
	let z = zlib_deflate(sprintf('%J', obj));
	if (!z) return null;
	return b64enc(rc4(z, 'abc'));
}

function lg_decrypt(b64str) {
	if (!b64str) return null;
	let raw = b64dec(trim(b64str));
	if (!raw) return null;
	let plain = zlib_inflate(rc4(raw, 'abc'));
	if (!plain) return null;
	let idx = index(plain, '\r\n\r\n');
	if (idx > -1)
		plain = substr(plain, idx + 4);
	try { return json(plain); } catch (e) { return plain; }
}

// ---------------------------------------------------------------------------
// HTTP helpers
// ---------------------------------------------------------------------------

function http_post_raw(url, bodyStr, contentType, timeoutSec) {
	let tr = tmp_path('hreq');
	let ts = tmp_path('hres');
	fs.writefile(tr, bodyStr);
	system([
		'curl', '-sS', '--max-time', sprintf('%d', timeoutSec || 12),
		'-X', 'POST',
		'-H', 'Content-Type: ' + (contentType || 'text/plain; charset=utf-8'),
		'-H', 'User-Agent: Mozilla/5.0 (Windows NT 10.0; Win64; x64)',
		'--data-binary', '@' + tr,
		'-o', ts,
		url
	]);
	let res = fs.readfile(ts);
	fs.unlink(tr);
	fs.unlink(ts);
	return res;
}

function http_get_raw(url, timeoutSec) {
	let ts = tmp_path('hget');
	system([
		'curl', '-sSL', '--compressed', '--max-time', sprintf('%d', timeoutSec || 20),
		'-H', 'User-Agent: Mozilla/5.0 (Windows NT 10.0; Win64; x64)',
		'-o', ts,
		url
	]);
	let res = fs.readfile(ts);
	fs.unlink(ts);
	return res;
}

function urlencode(str) {
	let out = [];
	let s = sprintf('%s', str || '');
	for (let i = 0; i < length(s); i++) {
		let c = ord(s, i);
		if ((c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 45 || c == 95 || c == 46 || c == 126) {
			push(out, chr(c));
		} else {
			push(out, sprintf('%%%02X', c));
		}
	}
	return join('', out);
}

// ---------------------------------------------------------------------------
// Session, Multi-Account, Presets, UCI & GeoIP management
// ---------------------------------------------------------------------------

function uci_get(key, fallback) {
	let p = fs.popen(sprintf('uci -q get %s 2>/dev/null', key), 'r');
	let v = p ? trim(p.read('all') || '') : '';
	if (p) p.close();
	return (v != '') ? v : (fallback || '');
}

function normalize_control_mode(raw) {
	if (raw == 'emulate' || raw == 'revanced') return 'emulate';
	return 'companion';
}

function get_control_mode() {
	return normalize_control_mode(uci_get('leigod.base.control_mode', 'companion'));
}

function get_core_engine() {
	let rawCm = uci_get('leigod.base.control_mode', 'companion');
	if (rawCm == 'revanced') return 'oss';
	if (normalize_control_mode(rawCm) != 'emulate') return 'stock';
	let ce = uci_get('leigod.base.core_engine', 'stock');
	return (ce == 'oss') ? 'oss' : 'stock';
}

function get_tun_engine() {
	let te = uci_get('leigod.base.tun_engine', 'mihomo');
	if (te == 'sing-box' || te == 'clash-rs') return te;
	return 'mihomo';
}

function is_oss_mode() {
	return get_control_mode() == 'emulate' && get_core_engine() == 'oss';
}

function make_hardware_id(salt) {
	let mac = trim(fs.readfile('/sys/class/net/br-lan/address') || fs.readfile('/sys/class/net/eth0/address') || '');
	let clean = replace(mac, /[^0-9a-fA-F]/g, '');
	if (length(clean) < 12)
		clean = sprintf('%08x%08x', time(), math_rand());
	let seed = 'leigod_openwrt_' + lc(clean) + (salt ? ('_' + salt) : '');
	let hex = '';
	for (let i = 0; i < 32; i++) {
		let v = (ord(seed, i % length(seed)) * 31 + i * 17 + (i * i)) & 15;
		hex += substr('0123456789abcdef', v, 1);
	}
	return 'lgdv11_' + hex;
}

// Serialize session read-modify-write across concurrent client.uc processes
// (LuCI RPC, watchdog sync/keepalive). Lock is a directory: mkdir is atomic.
let _session_lock_held = false;
let _session_lock_token = null;

function acquire_session_lock() {
	if (_session_lock_held)
		return;
	fs.mkdir(SESSION_DIR);
	for (let w = 0; w < 100; w++) {
		if (fs.mkdir(SESSION_LOCK)) {
			_session_lock_token = sprintf('%d.%d', time(), math_rand());
			fs.writefile(SESSION_LOCK + '/owner', _session_lock_token);
			_session_lock_held = true;
			return;
		}
		let st = fs.stat(SESSION_LOCK);
		if (!st)
			return; // parent missing/read-only: do not stall the caller
		// Steal stale lock (crashed writer); future mtime means clock went backwards.
		if (st.mtime && (time() < st.mtime || (time() - st.mtime) > 120)) {
			fs.unlink(SESSION_LOCK + '/owner');
			fs.rmdir(SESSION_LOCK);
			continue;
		}
		sleep(50);
	}
	// Proceed unlocked rather than blocking the RPC forever; unique tmp names
	// still prevent partially written session files.
}

function release_session_lock() {
	if (!_session_lock_held)
		return;
	let owner = trim(fs.readfile(SESSION_LOCK + '/owner') || '');
	// Never remove a lock that was stolen and re-acquired by another process.
	if (_session_lock_token != null && owner == _session_lock_token) {
		fs.unlink(SESSION_LOCK + '/owner');
		fs.rmdir(SESSION_LOCK);
	}
	_session_lock_held = false;
	_session_lock_token = null;
}

function save_session(s) {
	fs.mkdir(SESSION_DIR);
	let tmp = sprintf('%s.tmp.%d.%d', SESSION_FILE, time(), math_rand());
	fs.writefile(tmp, sprintf('%J\n', s));
	fs.chmod(tmp, 0600);
	fs.rename(tmp, SESSION_FILE);
}

function load_session() {
	acquire_session_lock();
	let raw = fs.readfile(SESSION_FILE);
	let s = {};
	if (raw) {
		try { s = json(raw) || {}; } catch (e) { s = {}; }
	}
	let dirty = false;

	if (!s.province_code) { s.province_code = 'JS'; dirty = true; }
	if (!s.province_name) { s.province_name = '江苏'; dirty = true; }
	if (!s.city_name_cn)  { s.city_name_cn  = '南京'; dirty = true; }
	if (!s.isp)           { s.isp           = '电信'; dirty = true; }

	if (type(s.accounts) != 'array') { s.accounts = []; dirty = true; }
	if (type(s.game_presets) != 'array') { s.game_presets = []; dirty = true; }
	if (type(s.device_presets) != 'array') { s.device_presets = []; dirty = true; }
	if (type(s.active_account_id) != 'string') { s.active_account_id = sprintf('%s', s.active_account_id || ''); dirty = true; }
	if (type(s.active_game_preset_id) != 'string') { s.active_game_preset_id = sprintf('%s', s.active_game_preset_id || ''); dirty = true; }
	if (type(s.active_device_preset_id) != 'string') { s.active_device_preset_id = sprintf('%s', s.active_device_preset_id || ''); dirty = true; }

	// One-time destructive migration from pre-v1.5 single-account / legacy schema
	if (s.account_token) {
		let nnid = sprintf('%s', s.nn_id || '0');
		let exists = false;
		for (let a in s.accounts) {
			if (a && a.nn_id == nnid) { exists = true; break; }
		}
		if (!exists) {
			push(s.accounts, {
				nn_id: nnid,
				nickname: s.nickname || '',
				mobile_num: s.mobile_num || '',
				account_token: s.account_token,
				expired_time: s.expired_time || '',
				pause_status: s.pause_status,
				province_code: s.province_code,
				province_name: s.province_name,
				city_name_cn: s.city_name_cn,
				isp: s.isp,
				hardware_id: s.hardware_id || make_hardware_id(nnid),
				login_time: s.login_time || time(),
				last_ping_at: time(),
				valid: true,
				last_error: ''
			});
		} else if (s.account_token) {
			// Keep an existing account entry usable if its token was lost.
			for (let a in s.accounts) {
				if (a && a.nn_id == nnid && !a.account_token)
					a.account_token = s.account_token;
			}
		}
		if (!s.active_account_id)
			s.active_account_id = nnid;
		dirty = true;
	}

	if (type(s.favorites) == 'array' || s.last_selection || type(s.game_prefs) == 'object') {
		let seenGP = {};
		for (let gp in s.game_presets) {
			if (gp && gp.game_id && gp.area_id)
				seenGP[sprintf('%d_%d_%d', int(gp.game_id), int(gp.area_id), int(gp.line_id || 0))] = true;
		}
		if (s.last_selection && int(s.last_selection.game_id || 0) > 0 && int(s.last_selection.area_id || 0) > 0) {
			let ls = s.last_selection;
			let key = sprintf('%d_%d_%d', int(ls.game_id), int(ls.area_id), int(ls.line_id || 0));
			if (!seenGP[key]) {
				seenGP[key] = true;
				let gid = gen_id('gp');
				push(s.game_presets, {
					id: gid,
					name: (ls.game_title || sprintf('Game #%d', int(ls.game_id))) + (ls.area_title ? (' - ' + ls.area_title) : ''),
					game_id: int(ls.game_id),
					game_name: ls.game_title || sprintf('Game #%d', int(ls.game_id)),
					area_id: int(ls.area_id),
					region: ls.area_title || '',
					line_id: int(ls.line_id || 0),
					line: (int(ls.line_id || 0) > 0 && ls.line_title) ? ls.line_title : 'auto'
				});
				if (!s.active_game_preset_id)
					s.active_game_preset_id = gid;
			}
		}
		if (type(s.favorites) == 'array') {
			for (let f in s.favorites) {
				if (!f || int(f.game_id || 0) <= 0 || int(f.area_id || 0) <= 0) continue;
				let key = sprintf('%d_%d_%d', int(f.game_id), int(f.area_id), int(f.line_id || 0));
				if (seenGP[key]) continue;
				seenGP[key] = true;
				let pid = gen_id('gp');
				push(s.game_presets, {
					id: pid,
					name: (f.game_title || sprintf('Game #%d', int(f.game_id))) + (f.area_title ? (' - ' + f.area_title) : ''),
					game_id: int(f.game_id),
					game_name: f.game_title || sprintf('Game #%d', int(f.game_id)),
					area_id: int(f.area_id),
					region: f.area_title || '',
					line_id: int(f.line_id || 0),
					line: (int(f.line_id || 0) > 0 && f.line_title) ? f.line_title : 'auto'
				});
				if (!s.active_game_preset_id)
					s.active_game_preset_id = pid;
			}
		}
		dirty = true;
	}

	if (type(s.saved_devices) == 'array' && length(s.saved_devices) > 0 && length(s.device_presets) == 0) {
		let devs = [];
		for (let d in s.saved_devices) {
			let mac = lc(trim((d && (d.mac || d.device_mac)) || ''));
			let ip = trim((d && (d.ip || d.device_ip)) || '');
			if (mac != '' || ip != '') {
				push(devs, {
					mac: mac,
					name: (d && (d.hostname || d.name)) || ip || mac,
					last_ip: ip
				});
			}
		}
		if (length(devs) > 0) {
			let dpid = gen_id('dp');
			push(s.device_presets, { id: dpid, name: 'Default Devices', devices: devs });
			s.active_device_preset_id = dpid;
		}
		dirty = true;
	}

	// Destructively remove legacy keys
	let legacyKeys = ['account_token', 'nn_id', 'nickname', 'mobile_num', 'expired_time', 'pause_status', 'login_time', 'hardware_id', 'favorites', 'game_prefs', 'last_selection', 'saved_devices'];
	for (let lk in legacyKeys) {
		if (exists(s, lk)) {
			delete s[lk];
			dirty = true;
		}
	}

	if (!s.active_account_id && length(s.accounts) > 0) {
		s.active_account_id = s.accounts[0].nn_id || '';
		dirty = true;
	}
	if (!s.active_game_preset_id && length(s.game_presets) > 0) {
		s.active_game_preset_id = s.game_presets[0].id || '';
		dirty = true;
	}
	if (!s.active_device_preset_id && length(s.device_presets) > 0) {
		s.active_device_preset_id = s.device_presets[0].id || '';
		dirty = true;
	}

	if (dirty)
		save_session(s);

	return s;
}

function get_active_account(s) {
	if (!s || type(s.accounts) != 'array' || length(s.accounts) == 0)
		return null;
	for (let a in s.accounts) {
		if (a && a.nn_id == s.active_account_id)
			return a;
	}
	return s.accounts[0];
}

function find_game_preset(s, pid) {
	let targetId = pid || (s && s.active_game_preset_id) || '';
	for (let p in ((s && s.game_presets) || [])) {
		if (p && p.id == targetId)
			return p;
	}
	return (s && s.game_presets && length(s.game_presets) > 0) ? s.game_presets[0] : null;
}

function find_device_preset(s, pid) {
	let targetId = pid || (s && s.active_device_preset_id) || '';
	for (let p in ((s && s.device_presets) || [])) {
		if (p && p.id == targetId)
			return p;
	}
	return (s && s.device_presets && length(s.device_presets) > 0) ? s.device_presets[0] : null;
}

function mask_account(a, activeId) {
	return {
		nn_id: a.nn_id || '',
		nickname: a.nickname || '',
		mobile_num: a.mobile_num || '',
		expired_time: a.expired_time || '',
		expired_time_second: a.expired_time_second || '',
		expired_time_stamp: int(a.expired_time_stamp || 0),
		user_pause_time_stamp: int(a.user_pause_time_stamp || 0),
		is_pay_user: int(a.is_pay_user || 0),
		experience_time_stamp: int(a.expired_experience_time_stamp || 0),
		nn_number: a.nn_number || '',
		first_pay_time: a.first_pay_time || '',
		create_time: a.create_time || '',
		game_time: (type(a.game_time) == 'array') ? a.game_time : [],
		pause_status: a.pause_status,
		province_code: a.province_code || '',
		province_name: a.province_name || '',
		city_name_cn: a.city_name_cn || '',
		isp: a.isp || '',
		login_time: a.login_time || 0,
		last_ping_at: a.last_ping_at || 0,
		valid: (a.valid !== false),
		last_error: a.last_error || '',
		active: (a.nn_id == activeId)
	};
}

function mask_accounts(s) {
	let list = [];
	for (let a in (s.accounts || [])) {
		if (a && a.account_token)
			push(list, mask_account(a, s.active_account_id));
	}
	return list;
}

function refresh_geoip_ctx(ctx) {
	let raw = http_get_raw('https://geoip.leigod.com/geoip3/index.php', 6);
	if (!raw) return ctx;
	try {
		let g = json(raw);
		let d = (g && g.data) ? g.data : g;
		if (d && d.province_code) ctx.province_code = d.province_code;
		if (d && d.province)      ctx.province_name = d.province;
		if (d && d.city)          ctx.city_name_cn  = d.city;
		if (d && d.isp)           ctx.isp           = d.isp;
	} catch (e) {}
	return ctx;
}

function build_qs(ctx, includeToken) {
	let qs = sprintf(
		'region_code=1&area_code=%s&province=%s&city_name_cn=%s&os_type=0&product_type=0&src_channel=guanwang_nn&client_version=%s&engine_version=%s&hardware_id=%s&locale=zh_CN',
		urlencode(ctx.province_code || 'JS'),
		urlencode(ctx.province_name || '江苏'),
		urlencode(ctx.city_name_cn || '南京'),
		urlencode(CLIENT_VER),
		urlencode(ENGINE_VER),
		urlencode(ctx.hardware_id || make_hardware_id('base'))
	);
	if (includeToken && ctx.account_token)
		qs += '&account_token=' + urlencode(ctx.account_token);
	return qs;
}

function api_post_host(host, path, bodyObj, ctx, includeToken) {
	let url = host + path + '?' + build_qs(ctx, includeToken);
	let enc = lg_encrypt(bodyObj || {});
	if (!enc)
		return { code: -1, msg: 'Failed to encrypt request payload' };
	let res = http_post_raw(url, enc, 'text/plain; charset=utf-8', 12);
	if (!res)
		return { code: -1, msg: 'Empty response from api1.leigod.com' };
	if (substr(res, 0, 1) == '{') {
		try { return json(res); } catch (e) {}
	}
	let dec = lg_decrypt(res);
	if (type(dec) == 'object')
		return dec;
	return { code: -1, msg: 'Failed to decrypt response' };
}

function api1_post(path, bodyObj, ctx, includeToken) {
	return api_post_host('https://api1.leigod.com', path, bodyObj, ctx, includeToken);
}

function secapi1_post(path, bodyObj, ctx, includeToken) {
	return api_post_host('https://secapi1.leigod.com', path, bodyObj, ctx, includeToken);
}

function secapiv11_post(path, bodyObj, ctx, includeToken) {
	return api_post_host('https://secapiv11.leigod.com', path, bodyObj, ctx, includeToken);
}

function acct_ctx(acct, s) {
	return {
		province_code: (acct && acct.province_code) || (s && s.province_code) || 'JS',
		province_name: (acct && acct.province_name) || (s && s.province_name) || '江苏',
		city_name_cn:  (acct && acct.city_name_cn)  || (s && s.city_name_cn)  || '南京',
		isp:           (acct && acct.isp)           || (s && s.isp)           || '电信',
		hardware_id:   (acct && acct.hardware_id)   || make_hardware_id((acct && acct.nn_id) || 'base'),
		account_token: (acct && acct.account_token) || ''
	};
}

// ---------------------------------------------------------------------------
// LAN, Dynamic MAC -> IP Resolution, & Router helpers
// ---------------------------------------------------------------------------

function get_lan_ip() {
	let p = fs.popen('. /usr/lib/leigod/common.sh; leigod_get_lan_ip 2>/dev/null', 'r');
	let ip = p ? trim(p.read('all') || '') : '';
	if (p) p.close();
	return ip;
}

function read_uci_static_hosts() {
	let out = {};
	let p = fs.popen('uci -q show dhcp 2>/dev/null', 'r');
	let txt = p ? (p.read('all') || '') : '';
	if (p) p.close();

	let bySec = {};
	for (let line in split(txt, '\n')) {
		let m = match(trim(line), /^dhcp\.(@host\[\d+\]|[A-Za-z0-9_]+)\.([a-z]+)=(.+)$/);
		if (!m) continue;
		let sec = m[1], opt = m[2], val = trim(m[3], "'\"");
		if (!bySec[sec]) bySec[sec] = {};
		bySec[sec][opt] = val;
	}
	for (let _, h in bySec) {
		if (!h || !h.mac) continue;
		let ip = trim(h.ip || '');
		let name = trim(h.name || '');
		for (let macPart in split(h.mac, /\s+/)) {
			let mc = lc(trim(macPart));
			if (match(mc, /^([0-9a-f]{2}:){5}[0-9a-f]{2}$/)) {
				out[mc] = { ip: ip, name: name };
			}
		}
	}
	return out;
}

function build_mac_ip_table() {
	let router_ip = get_lan_ip();
	let arpByMac = {};
	let leaseByMac = {};
	let staticByMac = read_uci_static_hosts();

	let ltxt = fs.readfile('/tmp/dhcp.leases') || '';
	for (let line in split(ltxt, '\n')) {
		let parts = split(trim(line), /\s+/);
		if (length(parts) >= 4) {
			let mac = lc(parts[1]);
			let ip  = parts[2];
			let host = (parts[3] == '*') ? '' : parts[3];
			if (ip != router_ip)
				leaseByMac[mac] = { ip: ip, hostname: host };
		}
	}

	let arp = fs.readfile('/proc/net/arp') || '';
	let first = true;
	for (let line in split(arp, '\n')) {
		if (first) { first = false; continue; }
		let parts = split(trim(line), /\s+/);
		if (length(parts) < 6) continue;
		let ip = parts[0], flags = parts[2], mac = lc(parts[3]), dev = parts[5];
		if (flags == '0x0' || mac == '00:00:00:00:00:00' || ip == router_ip)
			continue;
		if (dev != 'br-lan' && substr(dev, 0, 3) != 'lan')
			continue;
		arpByMac[mac] = ip;
	}

	return {
		router_ip: router_ip,
		arp: arpByMac,
		leases: leaseByMac,
		static_hosts: staticByMac
	};
}

function resolve_mac_entry(macRaw, fallbackName, fallbackIp, tbl) {
	let mac = lc(trim(macRaw || ''));
	let arpIp = (mac != '' && tbl.arp[mac]) ? tbl.arp[mac] : '';
	let lease = (mac != '' && tbl.leases[mac]) ? tbl.leases[mac] : null;
	let st    = (mac != '' && tbl.static_hosts[mac]) ? tbl.static_hosts[mac] : null;

	let liveIp = arpIp || (lease && lease.ip) || (st && st.ip) || '';
	let fallback = trim(sprintf('%s', fallbackIp || ''));
	let ip = liveIp || (is_ipv4(fallback) ? fallback : '');
	let name = trim(fallbackName || '') || (lease && lease.hostname) || (st && st.name) || '';
	let online = (arpIp != '');

	return {
		mac: mac,
		name: name,
		ip: ip,
		live_ip: liveIp,
		online: online
	};
}

function get_lan_devices() {
	let tbl = build_mac_ip_table();
	let s = load_session();
	let known = {};
	let devices = [];

	// 1. Live ARP on LAN
	for (let mac, ip in tbl.arp) {
		let r = resolve_mac_entry(mac, '', ip, tbl);
		known[mac] = true;
		push(devices, {
			mac: mac,
			name: r.name,
			ip: r.ip,
			online: true,
			source: 'arp'
		});
	}
	// 2. Active DHCP leases not currently in ARP
	for (let mac, info in tbl.leases) {
		if (known[mac]) continue;
		known[mac] = true;
		let r = resolve_mac_entry(mac, info.hostname, info.ip, tbl);
		push(devices, {
			mac: mac,
			name: r.name,
			ip: r.ip,
			online: false,
			source: 'dhcp'
		});
	}
	// 3. Static DHCP hosts not in ARP or leases
	for (let mac, info in tbl.static_hosts) {
		if (known[mac]) continue;
		known[mac] = true;
		let r = resolve_mac_entry(mac, info.name, info.ip, tbl);
		push(devices, {
			mac: mac,
			name: r.name,
			ip: r.ip,
			online: false,
			source: 'static'
		});
	}
	// 4. Preset devices not seen in ARP/leases/static
	for (let p in (s.device_presets || [])) {
		for (let d in (p.devices || [])) {
			let mac = lc(trim((d && d.mac) || ''));
			if (!mac || known[mac]) continue;
			known[mac] = true;
			let r = resolve_mac_entry(mac, d.name, d.last_ip, tbl);
			push(devices, {
				mac: mac,
				name: r.name,
				ip: r.ip,
				online: false,
				source: 'preset'
			});
		}
	}

	return devices;
}

function load_pc_state() {
	let raw = fs.readfile(PC_STATE_FILE);
	if (!raw) return null;
	try { return json(raw); } catch (e) { return null; }
}

function acceleration_active() {
	let st = load_pc_state();
	return !!(st && st.active);
}

// ---------------------------------------------------------------------------
// Commands: QR Multi-Account & Validity Ping
// ---------------------------------------------------------------------------

function cmd_qr_create() {
	let body = sprintf('%J', { os_type: 0, lang: 'zh_CN', src_channel: 'guanwang_nn' });
	let raw = http_post_raw('https://webapi.leigod.com/api/auth/micro/qrcode', body, 'application/json', 12);
	if (!raw)
		return { code: 1, message: 'Failed to reach webapi.leigod.com' };
	let res;
	try { res = json(raw); } catch (e) { return { code: 1, message: 'Invalid JSON from qrcode API' }; }
	if (!res || res.code != 0 || !res.data || !res.data.qrcode_image)
		return { code: 1, message: (res && res.msg) || 'QR code generation failed' };

	let imgUri = res.data.qrcode_image;
	let comma = index(imgUri, ',');
	let b64 = (comma > -1) ? substr(imgUri, comma + 1) : imgUri;
	let imgBin = b64dec(b64);
	if (!imgBin || length(imgBin) < 100)
		return { code: 1, message: 'Failed to decode QR image payload' };

	let tmpQr = QR_TMP_FILE + '.tmp';
	fs.writefile(tmpQr, imgBin);
	fs.chmod(tmpQr, 0644);
	fs.rename(tmpQr, QR_TMP_FILE);
	if (!fs.lstat(QR_WEB_LINK))
		fs.symlink(QR_TMP_FILE, QR_WEB_LINK);

	// Persist a per-QR hardware_id so multiple accounts keep independent hardware bindings
	let qrHw = make_hardware_id(res.data.qrcode_code);
	fs.writefile(QR_HW_FILE, sprintf('%s|%s\n', res.data.qrcode_code, qrHw));

	return {
		code: 0,
		qrcode_code: res.data.qrcode_code,
		qrcode_url: sprintf('/luci-static/resources/leigod/qr.jpg?t=%d', time()),
		expired_time: res.data.expired_time || 0
	};
}

function save_logged_in_account(s, u, ctx, hwId) {
	refresh_geoip_ctx(ctx);
	s.province_code = ctx.province_code;
	s.province_name = ctx.province_name;
	s.city_name_cn  = ctx.city_name_cn;
	s.isp           = ctx.isp;

	let nnid = sprintf('%s', u.nn_id || u.user_id || '');
	let newAcct = {
		nn_id: nnid,
		nickname: u.nickname || '',
		mobile_num: u.mobile_num || '',
		account_token: u.account_token,
		expired_time: u.expired_time || '',
		expired_time_second: u.expired_time_second || '',
		expired_time_stamp: int(u.expired_time_stamp || 0),
		user_pause_time_stamp: int(u.user_pause_time_stamp || 0),
		is_pay_user: int(u.is_pay_user || 0),
		expired_experience_time_stamp: int(u.expired_experience_time_stamp || 0),
		nn_number: u.nn_number || '',
		first_pay_time: u.first_pay_time || '',
		create_time: u.create_time || '',
		pause_status: u.pause_status,
		province_code: ctx.province_code,
		province_name: ctx.province_name,
		city_name_cn: ctx.city_name_cn,
		isp: ctx.isp,
		hardware_id: hwId || ctx.hardware_id || make_hardware_id(nnid || 'base'),
		login_time: time(),
		last_ping_at: time(),
		valid: true,
		last_error: ''
	};

	let replaced = false;
	for (let i = 0; i < length(s.accounts); i++) {
		if (s.accounts[i] && s.accounts[i].nn_id == nnid) {
			s.accounts[i] = newAcct;
			replaced = true;
			break;
		}
	}
	if (!replaced)
		push(s.accounts, newAcct);

	s.active_account_id = nnid;
	save_session(s);
	return newAcct;
}

function cmd_qr_poll(qcode) {
	if (!qcode)
		return { code: 1, message: 'Missing qrcode_code' };
	let s = load_session();
	let qrHw = make_hardware_id(qcode);
	let hwRaw = trim(fs.readfile(QR_HW_FILE) || '');
	if (hwRaw != '') {
		let hp = split(hwRaw, '|');
		if (length(hp) == 2 && hp[0] == qcode && hp[1] != '')
			qrHw = hp[1];
	}
	let ctx = {
		province_code: s.province_code,
		province_name: s.province_name,
		city_name_cn: s.city_name_cn,
		isp: s.isp,
		hardware_id: qrHw
	};

	let res = api1_post('/client/micro/qrcode/listen', { qrcode_code: qcode }, ctx, false);
	if (!res || res.code != 0 || !res.data)
		return { code: 1, state: -1, message: (res && res.msg) || 'Poll failed' };

	let st = res.data.state;
	if (st == 2 && res.data.access_code) {
		let login = api1_post('/client/micro_qrcode', { access_code: res.data.access_code }, ctx, false);
		if (!login || login.code != 0 || !login.data || !login.data.account_token)
			return { code: 1, state: -1, message: (login && login.msg) || 'Token exchange failed' };

		let newAcct = save_logged_in_account(s, login.data, ctx, qrHw);
		fs.unlink(QR_TMP_FILE);
		fs.unlink(QR_HW_FILE);

		return {
			code: 0,
			state: 2,
			logged_in: true,
			user: mask_account(newAcct, newAcct.nn_id),
			accounts: mask_accounts(s),
			active_account_id: newAcct.nn_id
		};
	}

	return {
		code: 0,
		state: st,
		logged_in: false,
		expired_time: res.data.expired_time || 0
	};
}

function cmd_login_password(params) {
	let cc  = trim(sprintf('%s', (params && params.country_code) || '86')) || '86';
	let mob = trim(sprintf('%s', (params && params.mobile_num) || ''));
	let pwd = lc(trim(sprintf('%s', (params && params.password_md5) || '')));
	if (!mob)
		return { code: 1, message: 'Missing mobile number' };
	if (!match(pwd, /^[0-9a-f]{32}$/))
		return { code: 1, message: 'Invalid password hash' };

	let s = load_session();
	let hwId = make_hardware_id('mob_' + cc + '_' + mob);
	let ctx = acct_ctx(null, s);
	ctx.hardware_id = hwId;

	let res = api1_post('/client/login', {
		country_code: cc,
		mobile_num: mob,
		password: pwd,
		user_type: 0,
		device_info: 'OpenWrt'
	}, ctx, false);

	if (!res)
		return { code: 1, message: 'Empty response from login API' };
	if (res.code == 4009691 || res.code == 400969) {
		return {
			code: res.code,
			need_sms_verify: true,
			tip: (res.code == 4009691) ? 'New device login' : 'Remote location login',
			message: res.msg || 'SMS verification required'
		};
	}
	if (res.code != 0 || !res.data || !res.data.account_token)
		return { code: res.code || 1, message: res.msg || 'Login failed' };

	let newAcct = save_logged_in_account(s, res.data, ctx, hwId);
	return {
		code: 0,
		logged_in: true,
		user: mask_account(newAcct, newAcct.nn_id),
		accounts: mask_accounts(s),
		active_account_id: newAcct.nn_id
	};
}

function cmd_sms_send(params) {
	let cc  = trim(sprintf('%s', (params && params.country_code) || '86')) || '86';
	let mob = trim(sprintf('%s', (params && params.mobile_num) || ''));
	let state = int((params && params.state) || 4);
	if (!mob)
		return { code: 1, message: 'Missing mobile number' };

	let body = {
		country_code: cc,
		mobile_num: mob,
		phone: mob,
		state: state,
		refer_code: ''
	};
	let randStr = trim(sprintf('%s', (params && params.rand_str) || ''));
	let ticket  = trim(sprintf('%s', (params && params.behavior_ticket) || ''));
	if (randStr != '') body.rand_str = randStr;
	if (ticket != '')  body.behavior_ticket = ticket;

	let raw = http_post_raw('https://webapi.leigod.com/tools/smscode', sprintf('%J', body), 'application/json', 12);
	let res = null;
	try { res = json(raw); } catch (e) {}
	if (!res)
		return { code: 1, message: 'Empty response from SMS API' };
	if (res.code != 0 || !res.data || !res.data.smscode_key)
		return { code: res.code || 1, message: res.msg || 'Failed to send SMS code' };

	return {
		code: 0,
		smscode_key: res.data.smscode_key,
		bind_status: res.data.bind_status || 0,
		message: res.msg || 'SMS code sent'
	};
}

function cmd_login_sms(params) {
	let cc   = trim(sprintf('%s', (params && params.country_code) || '86')) || '86';
	let mob  = trim(sprintf('%s', (params && params.mobile_num) || ''));
	let code = trim(sprintf('%s', (params && params.smscode) || ''));
	let key  = trim(sprintf('%s', (params && params.smscode_key) || ''));
	let state = int((params && params.state) || 4);
	if (!mob)  return { code: 1, message: 'Missing mobile number' };
	if (!key)  return { code: 1, message: 'Please request SMS code first' };
	if (!code) return { code: 1, message: 'Missing SMS verification code' };

	let s = load_session();
	let hwId = make_hardware_id('mob_' + cc + '_' + mob);
	let ctx = acct_ctx(null, s);
	ctx.hardware_id = hwId;

	let res = api1_post('/client/login/code', {
		country_code: cc,
		mobile_num: mob,
		smscode: code,
		smscode_key: key,
		state: state,
		refer_code: '',
		device_info: 'OpenWrt'
	}, ctx, false);

	if (!res)
		return { code: 1, message: 'Empty response from SMS login API' };
	if (res.code != 0 || !res.data || !res.data.account_token)
		return { code: res.code || 1, message: res.msg || 'SMS login failed' };

	let newAcct = save_logged_in_account(s, res.data, ctx, hwId);
	return {
		code: 0,
		logged_in: true,
		user: mask_account(newAcct, newAcct.nn_id),
		accounts: mask_accounts(s),
		active_account_id: newAcct.nn_id
	};
}

function _acct_sig(a) {
	return sprintf('%s|%s|%s|%s', a.valid, a.last_error, a.expired_time, a.pause_status);
}

// Format remaining seconds like the server does ("8752小时19分50秒").
function fmt_duration_zh(sec) {
	let n = int(sec || 0);
	if (n < 0) n = 0;
	let h = int(n / 3600), m = int((n % 3600) / 60), s = n % 60;
	return (h > 0) ? sprintf('%d小时%d分%d秒', h, m, s) : sprintf('%d分%d秒', m, s);
}

function detect_telecom_isp(acct, s) {
	let res = secapiv11_post('/client/user/telecom/state/v2', {}, acct_ctx(acct, s), true);
	if (res && res.code == 0 && res.data && int(res.data.is_telecom_user || 0) == 1)
		return '电信';
	return '';
}

function ping_single_account(acct, s) {
	if (!acct || !acct.account_token) {
		let changed = false;
		if (acct) {
			let before = _acct_sig(acct);
			acct.valid = false;
			acct.last_error = 'Missing token';
			acct.last_ping_at = time();
			changed = (_acct_sig(acct) != before);
		}
		return { ok: false, network_error: false, error: 'Missing token', changed: changed };
	}

	let before = _acct_sig(acct);
	let res = api1_post('/client/pause/status', {}, acct_ctx(acct, s), true);
	acct.last_ping_at = time();

	if (!res || res.code == -1) {
		// Keep previous validity on network timeout
		return { ok: false, network_error: true, error: (res && res.msg) || 'Network unreachable', changed: false };
	}

	if (res.code == 0 && res.data) {
		acct.valid = true;
		acct.last_error = '';
		acct.expired_time = res.data.expired_time || acct.expired_time || '';
		acct.expired_time_second = res.data.expired_time_second || acct.expired_time_second || '';
		acct.expired_time_stamp = int(res.data.expired_time_stamp || 0);
		acct.user_pause_time_stamp = int(res.data.user_pause_time_stamp || 0);
		acct.is_pay_user = int(res.data.is_pay_user || 0);
		acct.experience_time = int(res.data.experience_time || 0);
		acct.expired_experience_time_stamp = int(res.data.expired_experience_time_stamp || 0);
		acct.expired_experience_time_name = res.data.expired_experience_time_name || '';
		acct.nn_number = res.data.nn_number || acct.nn_number || '';
		acct.first_pay_time = res.data.first_pay_time || acct.first_pay_time || '';
		acct.create_time = res.data.create_time || acct.create_time || '';
		if (type(res.data.game_time) == 'array')
			acct.game_time = res.data.game_time;
		acct.pause_status = res.data.pause_status;
		// One-time ISP correction from telecom state (secapiv11).
		let ispChanged = false;
		if (!acct.isp_checked) {
			acct.isp_checked = true;
			let det = detect_telecom_isp(acct, s);
			if (det && det != acct.isp) {
				acct.isp = det;
				ispChanged = true;
			}
		}
		return { ok: true, network_error: false, data: res.data, changed: ((_acct_sig(acct) != before) || ispChanged) };
	}

	// Explicit authentication/token rejection from Leigod API
	acct.valid = false;
	acct.last_error = (res && res.msg) || sprintf('Auth error (%d)', int(res.code || -1));
	return { ok: false, network_error: false, error: acct.last_error, changed: (_acct_sig(acct) != before) };
}

// Short-lived ping cache in tmpfs: the overview polls account_status frequently
// and must not hit the cloud API (or flash) on every tick.
function ping_cache_read() {
	let raw = fs.readfile(PING_CACHE);
	if (!raw) return {};
	try {
		let c = json(raw);
		return (c && type(c) == 'object') ? c : {};
	} catch (e) {
		return {};
	}
}

function ping_cache_store(c) {
	let out = {}, n = 0, now = time();
	for (let k, v in c) {
		if (!v || (now - int(v.ts || 0)) >= 86400) continue;
		if (n >= 50) break;
		out[k] = v;
		n++;
	}
	fs.writefile(PING_CACHE, sprintf('%J\n', out));
	fs.chmod(PING_CACHE, 0600);
}

function ping_account_cached(acct, s, maxAge, force) {
	if (!acct || !acct.account_token)
		return ping_single_account(acct, s);

	let key = sprintf('%s', acct.nn_id || '');
	// login_time changes on every re-login, so the cache invalidates on new tokens
	// without persisting any token material in /tmp.
	let fingerprint = sprintf('%s', acct.login_time || '');
	let c = ping_cache_read();
	let e = (key != '') ? c[key] : null;

	if (!force && e && e.tk == fingerprint && (time() - int(e.ts || 0)) < maxAge) {
		acct.valid = e.valid;
		acct.last_error = e.error || '';
		acct.expired_time = e.expired_time || acct.expired_time || '';
		acct.pause_status = e.pause_status;
		// Recompute the live remaining seconds from the cached stamp:
		// it only counts down while the timer is running.
		let stamp = int(e.stamp || 0);
		if (stamp > 0) {
			let live = stamp;
			if (int(e.pause_status || 0) == 0) {
				live = stamp - (time() - int(e.ts || 0));
				if (live < 0) live = 0;
			}
			acct.expired_time_stamp = live;
			acct.expired_time_second = fmt_duration_zh(live);
		} else {
			acct.expired_time_second = e.second || acct.expired_time_second || '';
			acct.expired_time_stamp = int(acct.expired_time_stamp || 0);
		}
		acct.user_pause_time_stamp = int(e.user_pause_stamp || acct.user_pause_time_stamp || 0);
		acct.is_pay_user = int(e.is_pay_user || 0);
		acct.expired_experience_time_stamp = int(e.exp_stamp || 0);
		acct.nn_number = e.nn_number || acct.nn_number || '';
		acct.first_pay_time = e.first_pay_time || acct.first_pay_time || '';
		acct.create_time = e.create_time || acct.create_time || '';
		return { ok: (e.valid !== false), network_error: false, changed: false, cached: true };
	}

	let pr = ping_single_account(acct, s);
	if (key != '') {
		c[key] = {
			ts: time(),
			tk: fingerprint,
			valid: acct.valid,
			error: acct.last_error || '',
			expired_time: acct.expired_time || '',
			second: acct.expired_time_second || '',
			stamp: int(acct.expired_time_stamp || 0),
			user_pause_stamp: int(acct.user_pause_time_stamp || 0),
			is_pay_user: int(acct.is_pay_user || 0),
			exp_stamp: int(acct.expired_experience_time_stamp || 0),
			nn_number: acct.nn_number || '',
			first_pay_time: acct.first_pay_time || '',
			create_time: acct.create_time || '',
			pause_status: acct.pause_status
		};
		ping_cache_store(c);
	}
	return pr;
}

function cmd_ping_accounts(params) {
	let s = load_session();
	let targetId = (params && params.nn_id) ? sprintf('%s', params.nn_id) : '';
	let results = [];
	let anyChanged = false;

	for (let i = 0; i < length(s.accounts); i++) {
		let a = s.accounts[i];
		if (!a) continue;
		if (targetId != '' && a.nn_id != targetId) continue;
		let pr = ping_account_cached(a, s, 60, targetId != '');
		if (pr.changed) anyChanged = true;
		push(results, {
			nn_id: a.nn_id,
			valid: (a.valid !== false),
			network_error: !!pr.network_error,
			error: pr.error || ''
		});
	}

	if (anyChanged)
		save_session(s);

	return {
		code: 0,
		accounts: mask_accounts(s),
		active_account_id: s.active_account_id || '',
		results: results
	};
}

function cmd_switch_account(params) {
	let s = load_session();
	let targetId = (params && params.nn_id) ? sprintf('%s', params.nn_id) : '';
	if (targetId == '')
		return { code: 1, message: 'Missing nn_id' };

	let found = null;
	for (let a in s.accounts) {
		if (a && a.nn_id == targetId) { found = a; break; }
	}
	if (!found)
		return { code: 1, message: 'Account instance not found' };
	if (acceleration_active())
		return { code: 1, message: 'Acceleration is active; stop it before switching accounts' };

	s.active_account_id = targetId;
	save_session(s);

	return {
		code: 0,
		message: sprintf('Switched active account to %s (%s)', found.nickname || targetId, targetId),
		active_account_id: targetId,
		accounts: mask_accounts(s)
	};
}

function cmd_delete_account(params) {
	let s = load_session();
	let targetId = (params && params.nn_id) ? sprintf('%s', params.nn_id) : s.active_account_id;
	if (!targetId)
		return { code: 1, message: 'No account specified' };
	if (acceleration_active())
		return { code: 1, message: 'Acceleration is active; stop it before removing accounts' };

	let next = [];
	for (let a in s.accounts) {
		if (a && a.nn_id != targetId)
			push(next, a);
	}
	s.accounts = next;
	if (s.active_account_id == targetId) {
		s.active_account_id = (length(next) > 0) ? (next[0].nn_id || '') : '';
	}
	save_session(s);

	return {
		code: 0,
		message: 'Account instance removed (presets preserved)',
		active_account_id: s.active_account_id,
		accounts: mask_accounts(s)
	};
}

function read_idle_meter() {
	let txt = fs.readfile(IDLE_METER);
	let m = { bytes: 0, delta: 0, idle_secs: 0, timeout: int(uci_get('leigod.base.idle_timeout', '300')) || 300, interval: 10 };
	if (!txt) return m;
	for (let line in split(txt, '\n')) {
		let kv = split(trim(line), '=');
		if (length(kv) == 2)
			m[kv[0]] = int(kv[1]);
	}
	return m;
}

function read_start_guard() {
	let enabled = (uci_get('leigod.base.start_guard', '0') == '1');
	let timeout = int(uci_get('leigod.base.start_timeout', '600')) || 600;
	if (timeout < 15) timeout = 15;
	if (timeout > 7200) timeout = 7200;

	let armedAt = 0, seen = 0, started = false;
	let txt = fs.readfile('/tmp/leigod_start_guard.state');
	if (txt) {
		for (let line in split(txt, '\n')) {
			let kv = split(trim(line), '=');
			if (length(kv) != 2) continue;
			if (kv[0] == 'armed_at') armedAt = int(kv[1]);
			else if (kv[0] == 'seen') seen = int(kv[1]);
			else if (kv[0] == 'started') started = (kv[1] == '1');
		}
	}

	let armed = (armedAt > 0 && !started);
	let remaining = 0;
	if (armed) {
		remaining = timeout - (time() - armedAt);
		if (remaining < 0) remaining = 0;
	}
	return {
		enabled: enabled,
		timeout: timeout,
		armed: armed,
		started: started,
		remaining: remaining,
		seen_bytes: seen
	};
}

function _oss_running() {
	let p = fs.popen('/usr/lib/leigod/oss.sh status 2>/dev/null', 'r');
	let out = p ? trim(p.read('all') || '') : '';
	if (p) p.close();
	return out == 'running';
}

function _stock_running() {
	let p = fs.popen('. /usr/lib/leigod/common.sh; leigod_is_running && echo yes 2>/dev/null', 'r');
	let out = p ? trim(p.read('all') || '') : '';
	if (p) p.close();
	return out == 'yes';
}

function _nft_counter_bytes(tableName, counterName) {
	let p = fs.popen(sprintf('nft list counter %s %s 2>/dev/null', tableName, counterName), 'r');
	let txt = p ? (p.read('all') || '') : '';
	if (p) p.close();
	let m = match(txt, /bytes\s+([0-9]+)/);
	return m ? int(m[1]) : -1;
}

function _oss_byte_counter() {
	let p = fs.popen('/usr/lib/leigod/oss.sh bytes 2>/dev/null', 'r');
	let out = p ? trim(p.read('all') || '') : '';
	if (p) p.close();
	return match(out, /^[0-9]+$/) ? int(out) : -1;
}

// Shared "is the game actually accelerated" detector used by the UI check and
// by the startup guard. It reports evidence, not just a boolean.
function detect_game_activity() {
	let st = load_pc_state();
	let active = !!(st && st.active);
	let ossMode = is_oss_mode();
	let ossRunning = ossMode ? _oss_running() : false;
	let stockRunning = ossMode ? false : _stock_running();
	let coreRunning = ossRunning || stockRunning;

	let accConns = 0, bypassConns = 0, fallbackConns = 0, accBytes = 0;
	let targets = [], seenTarget = {};

	if (ossRunning) {
		let cj = null;
		let craw = http_get_raw('http://127.0.0.1:19093/connections', 2);
		if (craw) {
			try { cj = json(craw); } catch (e) {}
		}
		for (let conn in ((cj && cj.connections) || [])) {
			let md = conn && conn.metadata;
			if (!md) continue;
			let act = md.action || 'ACC';
			let nbytes = int(conn.upload || 0) + int(conn.download || 0);
			if (act == 'ACC') { accConns++; accBytes = accBytes + nbytes; }
			else if (act == 'BYPASS') bypassConns++;
			else fallbackConns++;
			let host = md.host || '';
			let dest = sprintf('%s:%s', md.destinationIP || '', md.destinationPort || '');
			let key = act + '|' + host + '|' + dest;
			if (!seenTarget[key] && length(targets) < 12) {
				seenTarget[key] = true;
				push(targets, { action: act, host: host, dest: dest, bytes: nbytes });
			}
		}
	} else if (stockRunning) {
		// Stock core: approximate from the tunnel log (no structured API).
		let p = fs.popen('tail -n 200 /tmp/acc/log/acc_PC.log 2>/dev/null', 'r');
		let txt = p ? (p.read('all') || '') : '';
		if (p) p.close();
		for (let line in split(txt, '\n')) {
			let isAcc = (index(line, 'is_acc(1)') > -1);
			let isBy = (index(line, 'is_acc(0)') > -1);
			if (!isAcc && !isBy) continue;
			if (isAcc) accConns++; else bypassConns++;
			let mdst = match(line, /to dest ([0-9.]+:[0-9]+)/);
			let mhost = match(line, /domain\(([^)]*)\)/);
			let dest = mdst ? mdst[1] : '';
			let host = mhost ? mhost[1] : '';
			let key = (isAcc ? 'ACC' : 'BYPASS') + '|' + host + '|' + dest;
			if (!seenTarget[key] && length(targets) < 12) {
				seenTarget[key] = true;
				push(targets, { action: (isAcc ? 'ACC' : 'BYPASS'), host: host, dest: dest, bytes: 0 });
			}
		}
	}

	// Live byte delta over a 2s sample of the cumulative tunnel counter.
	let totalBytes = -1, liveDelta = -1;
	let readBytes = ossRunning
		? _oss_byte_counter
		: () => _nft_counter_bytes('inet leigod_meter', 'tunnel_bytes');
	let b1 = coreRunning ? readBytes() : -1;
	if (b1 >= 0) {
		sleep(2000);
		let b2 = readBytes();
		if (b2 >= b1) {
			totalBytes = b2;
			liveDelta = b2 - b1;
		}
	}

	let verdict;
	if (!active && !coreRunning) verdict = 'INACTIVE';
	else if (active && !coreRunning) verdict = 'STATE_STALE';
	else if (accConns > 0 && (liveDelta > 0 || accBytes > 0)) verdict = 'ACC_ACTIVE';
	else if (accConns > 0) verdict = 'ACC_IDLE';
	else if (bypassConns > 0) verdict = 'BYPASS_ONLY';
	else verdict = 'NO_TRAFFIC';

	return {
		code: 0,
		verdict: verdict,
		core_engine: get_core_engine(),
		core_running: coreRunning,
		pc_state_active: active,
		acc_conns: accConns,
		bypass_conns: bypassConns,
		fallback_conns: fallbackConns,
		acc_bytes: accBytes,
		total_bytes: totalBytes,
		live_delta_bytes: liveDelta,
		targets: targets,
		start_guard: read_start_guard(),
		checked_at: time()
	};
}

function lookup_ip_geo(ip) {
	if (!ip || !match(ip, /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/))
		return '';
	let cache = {};
	let rawCache = fs.readfile(IP_GEO_CACHE);
	if (rawCache) {
		try { cache = json(rawCache) || {}; } catch (e) { cache = {}; }
	}
	let hit = cache[ip];
	if (hit) {
		if (substr(hit, 0, 2) == '- ') {
			// Negative cache: do not hammer geo providers for unknown IPs.
			if ((time() - int(substr(hit, 2))) < 600)
				return '';
		} else {
			return hit;
		}
	}

	let desc = '';

	// Provider 1: uapis.cn (HTTPS)
	let r1 = http_get_raw('https://uapis.cn/api/v1/network/ipinfo?ip=' + ip, 3);
	if (r1) {
		try {
			let j = json(r1);
			if (j && (j.region || j.isp || j.llc)) {
				let parts = [];
				if (j.region) push(parts, trim(j.region));
				let org = j.llc || j.isp || '';
				if (org && index(j.region || '', org) == -1) push(parts, trim(org));
				if (j.asn) push(parts, trim(j.asn));
				desc = join(' ', parts);
			}
		} catch (e) {}
	}

	// Provider 2: ipwho.is (HTTPS)
	if (desc == '') {
		let r2 = http_get_raw('https://ipwho.is/' + ip, 3);
		if (r2) {
			try {
				let j = json(r2);
				if (j && j.success === true) {
					let parts = [];
					if (j.country) push(parts, j.country);
					if (j.region && j.region != j.country) push(parts, j.region);
					if (j.city && j.city != j.region) push(parts, j.city);
					let isp = (j.connection && (j.connection.isp || j.connection.org)) || '';
					if (isp) push(parts, isp);
					desc = join(' ', parts);
				}
			} catch (e) {}
		}
	}

	// Bound the tmpfs cache; drop it entirely on overflow.
	let entries = 0;
	for (let _k in cache)
		entries++;
	if (entries > 200)
		cache = {};

	cache[ip] = (desc != '') ? desc : sprintf('- %d', time());
	fs.writefile(IP_GEO_CACHE, sprintf('%J\n', cache));
	return desc;
}

function cmd_tunnel_info() {
	let pcState = load_pc_state();
	let meter = read_idle_meter();
	let isOss = (pcState && pcState.active && (pcState.engine == 'oss' || pcState.engine == 'revanced'));
	let info = {
		code: 0,
		active: false,
		source: isOss ? 'oss' : ((pcState && pcState.active) ? 'emulate' : 'none'),
		core_engine: get_core_engine(),
		tun_engine: get_tun_engine(),
		mode: uci_get('leigod.base.mode', 'tproxy'),
		node_ip: (pcState && pcState.speed_ip) || '',
		node_port: (pcState && pcState.pc_port) || 5438,
		node_geo: '',
		exit_ip: '',
		node_delay_ms: -1,
		all_nodes: [],
		recent_targets: [],
		idle_stop: uci_get('leigod.base.idle_stop', '0') == '1',
		idle_meter: meter,
		start_guard: read_start_guard()
	};

	if (isOss) {
		let rp = fs.popen('/usr/lib/leigod/oss.sh status 2>/dev/null', 'r');
		let rstat = rp ? trim(rp.read('all') || '') : '';
		if (rp) rp.close();
		if (rstat == 'running') {
			info.active = true;
			// Read live active node and routing stats from leigod-oss-core HTTP /status API
			let sraw = http_get_raw('http://127.0.0.1:19093/status', 2);
			if (sraw) {
				try {
					let sj = json(sraw);
					if (sj) {
						if (sj.active_node) {
							let mp = match(sj.active_node, /^([0-9]+\.[0-9]+\.[0-9]+\.[0-9]+):([0-9]+)/);
							if (mp) {
								info.node_ip = mp[1];
								info.node_port = int(mp[2]);
							}
						}
						info.oss_routing = {
							mode: sj.routing_mode || 'smart',
							tcp_fallback: !!sj.tcp_fallback,
							lrs1_allow: int(sj.lrs1_allow_rules || 0),
							lrs1_deny: int(sj.lrs1_deny_rules || 0),
							allow_rules: int(sj.allow_rules || 0),
							base_allow_mode: sj.base_allow_mode || '',
							hosts_mode: sj.hosts_mode || '',
							blocked_rules: int(sj.blocked_rules || 0),
							blocked_conns: int(sj.blocked_conns || 0),
							cdn_redirect_rules: int(sj.cdn_redirect_rules || 0),
							direct_cn: !!sj.direct_cn,
							fake_ping_port: int(sj.fake_ping_port || 0),
							acc_conns: int(sj.acc_conns || 0),
							bypass_conns: int(sj.bypass_conns || 0),
							fallback_conns: int(sj.fallback_conns || 0),
							bypass_cache: int(sj.bypass_cache_size || 0)
						};
					}
				} catch (e) {}
			}
			if (info.node_ip)
				push(info.all_nodes, info.node_ip + ':' + info.node_port);
			for (let sn in (pcState.spare_nodes || [])) {
				if (sn && sn != (info.node_ip + ':' + info.node_port)) push(info.all_nodes, sn);
			}
			let craw = http_get_raw('http://127.0.0.1:19093/connections', 2);
			if (craw) {
				try {
					let cj = json(craw);
					let seenT = {};
					for (let conn in ((cj && cj.connections) || [])) {
						let m = conn && conn.metadata;
						if (!m) continue;
						let host = m.host || '';
						let act = m.action || 'ACC';
						let dst = (m.destinationIP || host) + ':' + (m.destinationPort || '');
						let key = act + '|' + host + '|' + dst;
						if (!dst || seenT[key]) continue;
						seenT[key] = true;
						push(info.recent_targets, {
							dest: dst,
							action: act,
							domain: (host ? (host + ' ') : '') + (m.network ? ('[' + uc(m.network) + ']') : '')
						});
						if (length(info.recent_targets) >= 16) break;
					}
				} catch (e) {}
			}
		}
	}

	let coreRaw = isOss ? null : fs.readfile(CORE_CONF);
	if (coreRaw) {
		try {
			let c = json(coreRaw);
			if (c && type(c.acceleration) == 'array' && length(c.acceleration) > 0) {
				info.active = true;
				if (info.source == 'none') info.source = 'companion';
				let seenN = {};
				let parts = split(coreRaw, '@');
				for (let i = 1; i < length(parts); i++) {
					let mp = match(parts[i], /^([0-9]+\.[0-9]+\.[0-9]+\.[0-9]+):([0-9]+)/);
					if (mp && !seenN[mp[1]]) {
						seenN[mp[1]] = true;
						push(info.all_nodes, mp[1] + ':' + mp[2]);
						if (!info.node_ip) {
							info.node_ip = mp[1];
							info.node_port = int(mp[2]);
						}
					}
				}
			}
		} catch (e) {}
	}

	let logP = isOss ? null : fs.popen('tail -n 120 /tmp/acc/log/acc_PC.log 2>/dev/null', 'r');
	let logTxt = logP ? (logP.read('all') || '') : '';
	if (logP) logP.close();
	if (logTxt != '') {
		let seenDst = {};
		let lines = split(logTxt, '\n');
		for (let i = length(lines) - 1; i >= 0; i--) {
			let l = lines[i];
			if (info.node_delay_ms < 0) {
				let md = match(l, /server\(fd:\d+\):([0-9.]+):\d+.*average_delay:(\d+)\s*ms/);
				if (md) {
					info.node_ip = md[1];
					info.node_delay_ms = int(md[2]);
				} else {
					let mf = match(l, /best node ip:([0-9.]+), port:(\d+).*total_delay:(\d+)ms/);
					if (mf) {
						info.node_ip = mf[1];
						info.node_port = int(mf[2]);
						info.node_delay_ms = int(mf[3]);
					}
				}
			}
			if (length(info.recent_targets) < 12 && index(l, 'is_acc(1)') > -1) {
				let mt = match(l, /to dest ([0-9.]+:\d+).*domain\(([^)]*)\)/);
				if (mt && !seenDst[mt[1]]) {
					seenDst[mt[1]] = true;
					push(info.recent_targets, { dest: mt[1], domain: mt[2] || '' });
				}
			}
		}
	}

	if (isOss && info.active) {
		// Probe real overseas exit IP through local leigod-oss-core SOCKS5 (:17894), cached 60s
		let cacheFile = '/tmp/leigod_oss/exit_geo.json';
		let exitGeo = null;
		let nowTs = time();
		let cachedRaw = fs.readfile(cacheFile);
		let negativeCache = false;
		if (cachedRaw) {
			try {
				let c = json(cachedRaw);
				if (c && c.node_ip == info.node_ip && (nowTs - int(c.ts || 0)) < 60 && c.geo) {
					exitGeo = c.geo;
					if (c.exit_ip) info.exit_ip = c.exit_ip;
				} else if (c && c.node_ip == info.node_ip && c.fail_ts && (nowTs - int(c.fail_ts)) < 20) {
					negativeCache = true;
				}
			} catch (e) {}
		}
		if (!exitGeo && !negativeCache) {
			// Primary: ipwho.is (more accurate for Zenlayer/Asia game transit IPs), fallback: ip-api.com
			let ep = fs.popen('curl -sS --connect-timeout 1 --max-time 2 --socks5 127.0.0.1:17894 "https://ipwho.is/" 2>/dev/null', 'r');
			let eraw = ep ? trim(ep.read('all') || '') : '';
			if (ep) ep.close();
			if (eraw) {
				try {
					let ej = json(eraw);
					if (ej && ej.success) {
						let parts = [];
						if (ej.country) push(parts, ej.country);
						if (ej.region && ej.region != ej.country) push(parts, ej.region);
						if (ej.city && ej.city != ej.region) push(parts, ej.city);
						if (ej.connection && ej.connection.isp) push(parts, ej.connection.isp);
						exitGeo = join(' · ', parts);
						if (ej.ip) info.exit_ip = ej.ip;
					}
				} catch (e) {}
			}
			if (!exitGeo) {
				let ep2 = fs.popen('curl -sS --connect-timeout 1 --max-time 2 --socks5 127.0.0.1:17894 "http://ip-api.com/json?lang=zh-CN" 2>/dev/null', 'r');
				let eraw2 = ep2 ? trim(ep2.read('all') || '') : '';
				if (ep2) ep2.close();
				if (eraw2) {
					try {
						let ej = json(eraw2);
						if (ej && ej.status == 'success') {
							let parts = [];
							if (ej.country) push(parts, ej.country);
							if (ej.regionName && ej.regionName != ej.country) push(parts, ej.regionName);
							if (ej.city && ej.city != ej.regionName) push(parts, ej.city);
							if (ej.isp) push(parts, ej.isp);
							exitGeo = join(' · ', parts);
							if (ej.query) info.exit_ip = ej.query;
						}
					} catch (e) {}
				}
			}
			if (exitGeo) {
				fs.writefile(cacheFile, sprintf('%J', { ts: nowTs, node_ip: info.node_ip, geo: exitGeo, exit_ip: info.exit_ip || '' }));
			} else {
				fs.writefile(cacheFile, sprintf('%J', { fail_ts: nowTs, node_ip: info.node_ip }));
			}
		}
		if (exitGeo)
			info.node_geo = exitGeo;
	}

	if (!info.node_geo && info.node_ip)
		info.node_geo = lookup_ip_geo(info.node_ip);

	return info;
}

function stop_acc_local() {
	let pcState = load_pc_state();
	let wasOss = is_oss_mode() || (pcState && (pcState.engine == 'oss' || pcState.engine == 'revanced'));

	system(['/usr/lib/leigod/oss.sh', 'stop']);
	fs.unlink(PC_STATE_FILE);

	if (!wasOss) {
		let lan_ip = get_lan_ip();
		let modeP = fs.popen('. /usr/lib/leigod/common.sh; leigod_get_configured_mode', 'r');
		let cfgMode = modeP ? trim(modeP.read('all') || 'tproxy') : 'tproxy';
		if (modeP) modeP.close();
		let accMode = (cfgMode == 'tun') ? 1 : 2;

		system(['/etc/init.d/leigod', 'stop']);
		fs.mkdir('/tmp/acc');
		fs.writefile(CORE_CONF, sprintf('{"acc_mode":%d,"acceleration":[],"owner_type":1,"tproxy_ip":"%s"}\n',
			accMode, (accMode == 2) ? lan_ip : ''));

		if (uci_get('leigod.base.enabled', '1') != '0') {
			system(['/etc/init.d/leigod', 'start']);
		}
	}
}

function cmd_account_status() {
	let s = load_session();
	let pcState = load_pc_state();
	let cm = get_control_mode();
	let ce = get_core_engine();
	let te = get_tun_engine();
	let idleStop = uci_get('leigod.base.idle_stop', '0') == '1';
	let idleTimeout = int(uci_get('leigod.base.idle_timeout', '300')) || 300;
	let meter = read_idle_meter();
	let acct = get_active_account(s);

	if (!acct || !acct.account_token) {
		return {
			code: 0,
			logged_in: false,
			control_mode: cm,
			core_engine: ce,
			tun_engine: te,
			idle_stop: idleStop,
			idle_timeout: idleTimeout,
			idle_meter: meter,
			active_acc: pcState,
			accounts: mask_accounts(s),
			active_account_id: s.active_account_id || '',
			game_presets: s.game_presets || [],
			active_game_preset_id: s.active_game_preset_id || '',
			device_presets: s.device_presets || [],
			active_device_preset_id: s.active_device_preset_id || ''
		};
	}

	let pr = ping_account_cached(acct, s, 60, false);
	if (pr.changed) save_session(s);

	// Official Leigod rule: when timer is paused (locally or from another client),
	// acceleration MUST be stopped so UI/runtime state never diverges.
	if (int(acct.pause_status || 0) == 1 && pcState && pcState.active) {
		stop_acc_local();
		pcState = null;
	}

	let valid = (acct.valid !== false);
	return {
		code: 0,
		logged_in: valid,
		token_expired: !valid,
		valid: valid,
		control_mode: cm,
		core_engine: ce,
		tun_engine: te,
		idle_stop: idleStop,
		idle_timeout: idleTimeout,
		idle_meter: meter,
		nickname: acct.nickname || '',
		nn_id: acct.nn_id || '',
		mobile_num: acct.mobile_num || '',
		expired_time: acct.expired_time || '',
		expired_time_second: acct.expired_time_second || '',
		expired_time_stamp: int(acct.expired_time_stamp || 0),
		user_pause_time_stamp: int(acct.user_pause_time_stamp || 0),
		is_pay_user: int(acct.is_pay_user || 0),
		experience_time_stamp: int(acct.expired_experience_time_stamp || 0),
		nn_number: acct.nn_number || '',
		first_pay_time: acct.first_pay_time || '',
		create_time: acct.create_time || '',
		game_time: (type(acct.game_time) == 'array') ? acct.game_time : [],
		pause_status: acct.pause_status,
		province_code: acct.province_code || s.province_code,
		province_name: acct.province_name || s.province_name,
		city_name_cn: acct.city_name_cn || s.city_name_cn,
		isp: acct.isp || s.isp,
		error: pr.ok ? '' : (pr.error || acct.last_error || ''),
		active_acc: pcState,
		accounts: mask_accounts(s),
		active_account_id: s.active_account_id || '',
		game_presets: s.game_presets || [],
		active_game_preset_id: s.active_game_preset_id || '',
		device_presets: s.device_presets || [],
		active_device_preset_id: s.active_device_preset_id || ''
	};
}

// Keep the 60s ping cache consistent after an explicit pause/resume action,
// otherwise the UI keeps showing the old timer state until the cache expires.
function ping_cache_update_pause(acct, paused) {
	if (!acct || !acct.nn_id)
		return;
	let c = ping_cache_read();
	let e = c[acct.nn_id] || {};
	e.ts = time();
	e.tk = sprintf('%s', acct.login_time || '');
	e.valid = true;
	e.error = '';
	e.expired_time = acct.expired_time || '';
	e.second = acct.expired_time_second || '';
	e.stamp = int(acct.expired_time_stamp || 0);
	e.pause_status = paused ? 1 : 0;
	c[acct.nn_id] = e;
	ping_cache_store(c);
}

function _absorb_expired_fields(acct, data) {
	if (!data)
		return;
	if (data.expired_time) acct.expired_time = data.expired_time;
	if (data.expired_time_second) acct.expired_time_second = data.expired_time_second;
	if (data.expired_time_stamp) acct.expired_time_stamp = int(data.expired_time_stamp);
}

function cmd_pause_time() {
	let s = load_session();
	let acct = get_active_account(s);
	if (!acct || !acct.account_token)
		return { code: 1, message: 'No active Emulate account signed in' };
	let res = api1_post('/client/pause', {}, acct_ctx(acct, s), true);
	if (!res)
		return { code: 1, message: 'Pause request failed' };
	if (res.code == 0 || res.code == 400803) {
		acct.pause_status = 1;
		acct.valid = true;
		_absorb_expired_fields(acct, res.data);
		save_session(s);
		ping_cache_update_pause(acct, true);
		let stoppedAcc = false;
		let stRaw = fs.readfile(PC_STATE_FILE);
		if (stRaw) {
			try {
				let stObj = json(stRaw);
				if (stObj && stObj.active) {
					stop_acc_local();
					stoppedAcc = true;
				}
			} catch (e) {}
		}
		return {
			code: 0,
			stopped_acc: stoppedAcc,
			message: stoppedAcc ? 'Timer paused and acceleration stopped' : (res.msg || 'Timer paused')
		};
	}
	if (res.code == 400006 || res.code == 400005 || res.code == 400001) {
		acct.valid = false;
		acct.last_error = res.msg || 'Token expired';
		save_session(s);
	}
	return { code: 1, message: res.msg || sprintf('Pause failed (code %d)', res.code) };
}

function cmd_resume_time() {
	let s = load_session();
	let acct = get_active_account(s);
	if (!acct || !acct.account_token)
		return { code: 1, message: 'No active Emulate account signed in' };
	let res = api1_post('/client/recover', {}, acct_ctx(acct, s), true);
	if (!res)
		return { code: 1, message: 'Resume request failed' };
	if (res.code == 0 || res.code == 400802) {
		acct.pause_status = 0;
		acct.valid = true;
		_absorb_expired_fields(acct, res.data);
		save_session(s);
		ping_cache_update_pause(acct, false);
		return { code: 0, message: res.msg || 'Timer resumed' };
	}
	if (res.code == 400006 || res.code == 400005 || res.code == 400001) {
		acct.valid = false;
		acct.last_error = res.msg || 'Token expired';
		save_session(s);
	}
	return { code: 1, message: res.msg || sprintf('Resume failed (code %d)', res.code) };
}

// Per-game cumulative acceleration time from secapi speed/stats.
// Returns { stats: { "<game_id>": <speed_time seconds> } }.
function cmd_speed_stats(params) {
	let s = load_session();
	let acct = get_active_account(s);
	if (!acct || !acct.account_token)
		return { code: 1, message: 'No active Emulate account signed in' };

	let ids = [], seen = {};
	let addId = (raw) => {
		let n = int(raw || 0);
		if (n > 0 && !seen[n]) {
			seen[n] = true;
			push(ids, n);
		}
	};
	for (let id in ((params && params.game_ids) || []))
		addId(id);
	if (length(ids) == 0) {
		for (let gp in (s.game_presets || []))
			addId(gp && gp.game_id);
	}
	if (length(ids) == 0)
		return { code: 0, stats: {} };
	if (length(ids) > 50)
		ids = slice(ids, 0, 50);

	let res = secapi1_post('/client/user/speed/stats', { game_ids: ids }, acct_ctx(acct, s), true);
	if (!res || res.code != 0 || type(res.data) != 'array')
		return { code: 1, message: (res && res.msg) || 'Failed to fetch game speed stats' };

	let stats = {};
	for (let id in ids)
		stats[sprintf('%s', id)] = 0;
	for (let row in res.data) {
		if (row && row.game_id)
			stats[sprintf('%s', int(row.game_id))] = int(row.speed_time || 0);
	}
	return { code: 0, stats: stats };
}

// ---------------------------------------------------------------------------
// PC Game Catalog Cache & Line Probe
// ---------------------------------------------------------------------------

function cmd_sync_games() {
	let tmp_raw = '/tmp/_lg_raw_games.json';
	let rc = system([
		'curl', '-sSL', '--compressed', '--max-time', '45',
		'-H', 'User-Agent: Mozilla/5.0 (Windows NT 10.0; Win64; x64)',
		'-o', tmp_raw,
		GAME_LIST_URL
	]);
	if (rc != 0) {
		fs.unlink(tmp_raw);
		return { code: 1, message: 'Failed to download PC game catalog' };
	}
	let raw = fs.readfile(tmp_raw);
	fs.unlink(tmp_raw);
	if (!raw)
		return { code: 1, message: 'Downloaded game catalog is empty' };

	let parsed;
	try { parsed = json(raw); } catch (e) { return { code: 1, message: 'Failed to parse game catalog JSON' }; }
	let glist = (parsed && parsed.game_list) ? parsed.game_list : [];
	let compact = [];
	for (let g in glist) {
		if (!g || !g.id || !g.title) continue;
		let areas = [];
		for (let a in (g.area || [])) {
			if (a && a.id && a.title)
				push(areas, { id: int(a.id), t: a.title });
		}
		if (length(areas) == 0) continue;
		push(compact, {
			id: int(g.id),
			t: g.title,
			e: g.game_title_en || '',
			a: substr(g.alias || '', 0, 120),
			l: g.game_label || '',
			s: int(g.sort_num || 999999),
			r: areas
		});
	}
	sort(compact, (x, y) => x.s - y.s);
	let indexObj = {
		version: parsed.game_list_version || sprintf('%d', time()),
		updated_at: time(),
		count: length(compact),
		games: compact
	};
	let tmp_idx = GAME_INDEX + '.tmp';
	fs.writefile(tmp_idx, sprintf('%J', indexObj));
	fs.rename(tmp_idx, GAME_INDEX);
	fs.mkdir(SESSION_DIR);
	system(['sh', '-c', sprintf('gzip -c %s > %s.tmp && mv %s.tmp %s', GAME_INDEX, GAME_INDEX_GZ, GAME_INDEX_GZ, GAME_INDEX_GZ)]);
	return { code: 0, count: indexObj.count, version: indexObj.version, updated_at: indexObj.updated_at };
}

function ensure_game_index() {
	let raw = fs.readfile(GAME_INDEX);
	if (raw) return raw;
	if (fs.stat(GAME_INDEX_GZ)) {
		system(['sh', '-c', sprintf('gzip -dc %s > %s.tmp 2>/dev/null && mv %s.tmp %s', GAME_INDEX_GZ, GAME_INDEX, GAME_INDEX, GAME_INDEX)]);
		raw = fs.readfile(GAME_INDEX);
		if (raw) return raw;
	}
	// Never download the catalog implicitly inside an RPC: the Mode page would
	// block for up to 45s. The UI triggers cmd_sync_games explicitly instead.
	return null;
}

// Official recent-games list (secapi1), returns ordered game ids.
function cmd_recent_games() {
	let s = load_session();
	let acct = get_active_account(s);
	if (!acct || !acct.account_token)
		return { code: 1, message: 'No active Emulate account signed in' };
	let res = secapi1_post('/client/user/recent/query_log/v2', {}, acct_ctx(acct, s), true);
	if (!res || res.code != 0 || !res.data)
		return { code: 1, message: (res && res.msg) || 'Failed to fetch recent games' };
	let ids = [];
	for (let id in (res.data.game_list || [])) {
		let n = int(id || 0);
		if (n > 0)
			push(ids, n);
	}
	return { code: 0, game_ids: ids };
}

function cmd_search_games(query, limit, ids) {
	let maxItems = int(limit || 25);
	if (maxItems < 1) maxItems = 25;
	if (maxItems > 25) maxItems = 25;

	let raw = ensure_game_index();
	if (!raw)
		return { code: 1, message: 'Game catalog not downloaded yet; use Refresh Game Catalog' };
	let idx;
	try { idx = json(raw); } catch (e) { return { code: 1, message: 'Corrupt game index cache' }; }

	let q = lc(trim(query || ''));
	let items = [];
	let games = idx.games || [];
	let approxBytes = 256;

	// Explicit id list (e.g. official recent games): resolve in given order.
	if (ids && type(ids) == 'array' && length(ids) > 0) {
		let byId = {};
		for (let g in games)
			byId[g.id] = g;
		for (let rawId in ids) {
			let g = byId[int(rawId || 0)];
			if (!g) continue;
			let areas = [];
			for (let a in g.r)
				push(areas, { id: a.id, title: a.t });
			let item = {
				id: g.id,
				title: g.t,
				title_en: g.e,
				label: g.l,
				areas: areas
			};
			let est = length(sprintf('%J', item));
			if (approxBytes + est > 48000 && length(items) > 0)
				break;
			approxBytes += est;
			push(items, item);
			if (length(items) >= maxItems)
				break;
		}
		return {
			code: 0,
			is_recent_view: false,
			total_catalog: idx.count || length(games),
			updated_at: idx.updated_at || 0,
			items: items
		};
	}

	if (q == '') {
		let s = load_session();
		let wantIds = [];
		let seenId = {};
		let addId = (id) => {
			let n = int(id || 0);
			if (n > 0 && !seenId[n]) {
				seenId[n] = true;
				push(wantIds, n);
			}
		};
		let activeGP = find_game_preset(s);
		if (activeGP && activeGP.game_id)
			addId(activeGP.game_id);
		for (let gp in (s.game_presets || [])) {
			if (gp && gp.game_id) addId(gp.game_id);
		}

		if (length(wantIds) > 0) {
			let byId = {};
			for (let g in games) {
				if (seenId[g.id])
					byId[g.id] = g;
			}
			for (let wid in wantIds) {
				let g = byId[wid];
				if (!g) continue;
				let areas = [];
				for (let a in g.r)
					push(areas, { id: a.id, title: a.t });
				let item = {
					id: g.id,
					title: g.t,
					title_en: g.e,
					label: g.l,
					areas: areas
				};
				let est = length(sprintf('%J', item));
				if (approxBytes + est > 48000 && length(items) > 0)
					break;
				approxBytes += est;
				push(items, item);
				if (length(items) >= maxItems)
					break;
			}
		}

		return {
			code: 0,
			is_recent_view: true,
			total_catalog: idx.count || length(games),
			updated_at: idx.updated_at || 0,
			items: items
		};
	}

	for (let g in games) {
		let hay = lc(sprintf('%s %s %s %d', g.t, g.e, g.a, g.id));
		if (index(hay, q) == -1)
			continue;
		let areas = [];
		for (let a in g.r)
			push(areas, { id: a.id, title: a.t });
		let item = {
			id: g.id,
			title: g.t,
			title_en: g.e,
			label: g.l,
			areas: areas
		};
		let est = length(sprintf('%J', item));
		if (approxBytes + est > 48000 && length(items) > 0)
			break;
		approxBytes += est;
		push(items, item);
		if (length(items) >= maxItems)
			break;
	}

	return {
		code: 0,
		is_recent_view: false,
		total_catalog: idx.count || length(games),
		updated_at: idx.updated_at || 0,
		items: items
	};
}

function load_province_delay() {
	let st = fs.stat(PROV_DELAY_CACHE);
	if (st && (time() - (st.mtime || 0)) < 86400) {
		let cached = fs.readfile(PROV_DELAY_CACHE);
		if (cached) {
			try {
				let obj = json(cached);
				if (type(obj) == 'object') return obj;
			} catch (e) {}
		}
	}
	let raw = http_get_raw(PROV_DELAY_URL, 6);
	if (raw) {
		try {
			let obj = json(raw);
			if (type(obj) == 'object') {
				fs.writefile(PROV_DELAY_CACHE, raw);
				return obj;
			}
		} catch (e) {}
	}
	return {};
}

function line_type_info(lt) {
	let t = int(lt || 0);
	if (t == 0)  return { type: 0,  name: 'Mode 1',     is_ai: false, prio: 0 };
	if (t == 12) return { type: 12, name: 'Mode 2',     is_ai: false, prio: 1 };
	if (t == 13) return { type: 13, name: 'Mode 3',     is_ai: false, prio: 2 };
	if (t == 3)  return { type: 3,  name: 'Mode 4',     is_ai: false, prio: 3 };
	if (t == 7)  return { type: 7,  name: 'Mode 7',     is_ai: false, prio: 4 };
	if (t == 8)  return { type: 8,  name: 'Mode 8',     is_ai: false, prio: 5 };
	if (t == 9)  return { type: 9,  name: 'Mode 9',     is_ai: false, prio: 6 };
	if (t == 10) return { type: 10, name: 'Mode 10',    is_ai: false, prio: 7 };
	if (t == 21 || t == 31) return { type: t, name: 'AI Loss Guard 1', is_ai: true, prio: 10 };
	if (t == 22 || t == 32) return { type: t, name: 'AI Loss Guard 2', is_ai: true, prio: 11 };
	if (t == 23 || t == 33) return { type: t, name: 'AI Loss Guard 3', is_ai: true, prio: 12 };
	return { type: t, name: sprintf('Mode %d', t), is_ai: false, prio: 20 };
}

function province_to_region(enterCode, userProv) {
	let ec = uc(trim(enterCode || ''));
	let up = uc(trim(userProv || ''));
	if (ec != '' && up != '' && ec == up)
		return { key: 'OPTIMAL', label: 'Local Line', district: 5, order: 0 };
	if (ec == 'SH' || ec == 'JS' || ec == 'ZJ' || ec == 'FJ' || ec == 'AH' || ec == 'JX')
		return { key: 'DONGNAN', label: 'Southeast Line', district: 4, order: 1 };
	if (ec == 'GD' || ec == 'GX' || ec == 'HI' || ec == 'HK' || ec == 'MO')
		return { key: 'HUANAN', label: 'South Line', district: 1, order: 2 };
	if (ec == 'BJ' || ec == 'TJ' || ec == 'HE' || ec == 'SX' || ec == 'NM' || ec == 'LN' || ec == 'JL' || ec == 'HL' || ec == 'SD')
		return { key: 'BEIFANG', label: 'North Line', district: 2, order: 3 };
	if (ec == 'HA' || ec == 'HB' || ec == 'HN')
		return { key: 'ZHONGBU', label: 'Central Line', district: 0, order: 4 };
	if (ec == 'CQ' || ec == 'SC' || ec == 'GZ' || ec == 'YN' || ec == 'XZ' || ec == 'SN' || ec == 'GS' || ec == 'QH' || ec == 'NX' || ec == 'XJ')
		return { key: 'XINAN', label: 'Southwest Line', district: 3, order: 5 };
	return { key: 'OTHER', label: 'Other Lines', district: 6, order: 6 };
}

function estimate_enter_delay(userProv, enterCode, pdMap) {
	let up = uc(trim(userProv || ''));
	let ec = uc(trim(enterCode || ''));
	if (up != '' && ec != '' && up == ec)
		return 8;
	let list = (pdMap && up != '' && type(pdMap[up]) == 'array') ? pdMap[up] : null;
	if (list) {
		for (let item in list) {
			if (item && uc(item.enter_city_code || '') == ec) {
				let v = int(item.monitor_value || 0);
				if (v > 0) return v;
			}
		}
	}
	let rUser = province_to_region(up, '');
	let rEnt  = province_to_region(ec, '');
	if (rUser.key != 'OTHER' && rUser.key == rEnt.key)
		return 18;
	return 45;
}

function cmd_line_list(game_id, area_id) {
	let s = load_session();
	let acct = get_active_account(s);
	if (!acct || !acct.account_token)
		return { code: 1, message: 'No active Emulate account signed in' };
	let gid = int(game_id || 0);
	let aid = int(area_id || 0);
	if (gid <= 0 || aid <= 0)
		return { code: 1, message: 'Invalid game_id or area_id' };

	let ctx = acct_ctx(acct, s);
	let res = api1_post('/client/linelist', {
		account_token: acct.account_token,
		game_id: gid,
		area_id: aid,
		os_type: 0,
		region_code: 1,
		province_code: ctx.province_code,
		isp: ctx.isp,
		client_version: CLIENT_VER,
		engine_version: ENGINE_VER,
		hardware_id: ctx.hardware_id
	}, ctx, true);

	if (!res || res.code != 0 || !res.data)
		return { code: 1, message: (res && res.msg) || 'Failed to fetch line list' };

	let rawList = res.data.list || [];
	let primaryRaw = [];
	let backupRaw = [];
	for (let l in rawList) {
		if (!l || !l.line_id || int(l.line_id) <= 0) continue;
		if (int(l.is_backup_line || 0) == 1)
			push(backupRaw, l);
		else
			push(primaryRaw, l);
	}
	let filteredRaw = (length(primaryRaw) > 0) ? primaryRaw : backupRaw;
	let pdMap = load_province_delay();

	let byId = {};
	for (let l in filteredRaw) {
		let lid = int(l.line_id);
		let ltInfo = line_type_info(l.line_type);
		let existing = byId[lid];
		if (!existing) {
			let reg = province_to_region(l.line_enter, ctx.province_code);
			let enterDelay = estimate_enter_delay(ctx.province_code, l.line_enter, pdMap);
			let srvDelay = int(l.server_delays || 0);
			let totalDelay = (int(l.leigod_total_delay || 0) > 0)
				? int(l.leigod_total_delay)
				: (enterDelay + srvDelay);
			let ispMatch = (ctx.isp && l.isp && index(l.isp, ctx.isp) > -1) ? 1 : 0;
			byId[lid] = {
				line_id: lid,
				line_title: l.line_title || sprintf('Line #%d', lid),
				line_enter: l.line_enter || '',
				line_exit: l.line_exit || '',
				line_exit_alias: l.line_exit_alias || res.data.line_exit_alias || '',
				provider: l.provider || l.in_line_type_name || '',
				isp: l.isp || '',
				isp_match: ispMatch,
				speed_ip: l.speed_ip || '',
				latitude: l.latitude || '',
				longitude: l.longitude || '',
				server_delays: srvDelay,
				enter_delay: enterDelay,
				leigod_total_delay: totalDelay,
				is_backup_line: int(l.is_backup_line || 0),
				region_key: reg.key,
				region_label: reg.label,
				district: reg.district,
				region_order: reg.order,
				line_type: ltInfo.type,
				_lt_prio: ltInfo.prio,
				line_types: [{ type: ltInfo.type, name: ltInfo.name, is_ai: ltInfo.is_ai }],
				_seen_lt: {}
			};
			byId[lid]._seen_lt[ltInfo.type] = true;
		} else {
			if (!existing._seen_lt[ltInfo.type]) {
				existing._seen_lt[ltInfo.type] = true;
				push(existing.line_types, { type: ltInfo.type, name: ltInfo.name, is_ai: ltInfo.is_ai });
			}
			if (ltInfo.prio < existing._lt_prio) {
				existing.line_type = ltInfo.type;
				existing._lt_prio = ltInfo.prio;
			}
			if (!existing.speed_ip && l.speed_ip)
				existing.speed_ip = l.speed_ip;
		}
	}

	let lines = values(byId);
	for (let ln in lines) {
		delete ln._lt_prio;
		delete ln._seen_lt;
		sort(ln.line_types, (a, b) => line_type_info(a.type).prio - line_type_info(b.type).prio);
	}

	sort(lines, (a, b) => {
		let aOpt = (a.region_key == 'OPTIMAL') ? 0 : 1;
		let bOpt = (b.region_key == 'OPTIMAL') ? 0 : 1;
		if (aOpt != bOpt) return aOpt - bOpt;
		let scoreA = a.leigod_total_delay - (a.isp_match ? 5 : 0);
		let scoreB = b.leigod_total_delay - (b.isp_match ? 5 : 0);
		if (scoreA != scoreB) return scoreA - scoreB;
		return a.region_order - b.region_order;
	});

	if (length(lines) > 50)
		lines = slice(lines, 0, 50);
	if (length(lines) > 0)
		lines[0].recommended = true;

	return {
		code: 0,
		exit_alias: res.data.line_exit_alias || '',
		is_udp_ping: int(res.data.is_udp_ping || 0),
		user_province: ctx.province_code || '',
		user_isp: ctx.isp || '',
		lines: lines
	};
}

function cmd_ping_lines(ips) {
	if (type(ips) != 'array' || length(ips) == 0)
		return { code: 0, results: {} };
	let validIps = [];
	for (let ip in ips) {
		if (length(validIps) >= 8) break;
		if (ip && match(ip, /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/))
			push(validIps, ip);
	}
	if (length(validIps) == 0)
		return { code: 0, results: {} };

	let results = {};
	for (let ip in validIps) results[ip] = -1;

	// Run all ICMP probes in parallel (~1s total instead of up to 8s sequential)
	let cmd = 'for ip in ' + join(' ', validIps) + '; do (ms=$(ping -c 1 -W 1 "$ip" 2>/dev/null | sed -n "s/.*time=\\([0-9.]*\\).*/\\1/p" | head -n 1); echo "$ip|${ms:- -1}") & done; wait';
	let p = fs.popen(cmd, 'r');
	let out = p ? (p.read('all') || '') : '';
	if (p) p.close();
	for (let line in split(out, '\n')) {
		let m = match(trim(line), /^([0-9.]+)\|([0-9.-]+)/);
		if (m && results[m[1]] !== undefined)
			results[m[1]] = int(m[2]);
	}
	return { code: 0, results: results };
}

// ---------------------------------------------------------------------------
// Game Presets & Device Presets CRUD
// ---------------------------------------------------------------------------

function cmd_get_presets() {
	let s = load_session();
	return {
		code: 0,
		game_presets: s.game_presets || [],
		active_game_preset_id: s.active_game_preset_id || '',
		device_presets: s.device_presets || [],
		active_device_preset_id: s.active_device_preset_id || ''
	};
}

function cmd_save_game_preset(params) {
	let s = load_session();
	let gid = int((params && params.game_id) || 0);
	let aid = int((params && params.area_id) || 0);
	let lid = int((params && params.line_id) || 0);
	if (gid <= 0 || aid <= 0)
		return { code: 1, message: 'Select game and region before saving preset' };

	let gname = trim((params && (params.game_name || params.game_title)) || sprintf('Game #%d', gid));
	let reg   = trim((params && (params.region || params.area_title)) || '');
	let ltitle = (lid > 0) ? trim((params && (params.line || params.line_title)) || sprintf('Line #%d', lid)) : 'auto';
	let pname  = trim((params && params.name) || '') || (gname + (reg != '' ? (' - ' + reg) : ''));
	let pid    = trim((params && params.id) || '') || gen_id('gp');

	let ltype = int((params && params.line_type !== undefined && params.line_type !== null) ? params.line_type : 0);
	let preset = {
		id: pid,
		name: pname,
		game_id: gid,
		game_name: gname,
		area_id: aid,
		region: reg,
		line_id: lid,
		line_type: ltype,
		line: ltitle
	};

	let replaced = false;
	for (let i = 0; i < length(s.game_presets); i++) {
		if (s.game_presets[i] && s.game_presets[i].id == pid) {
			s.game_presets[i] = preset;
			replaced = true;
			break;
		}
	}
	if (!replaced)
		unshift(s.game_presets, preset);

	if (length(s.game_presets) > 30)
		s.game_presets = slice(s.game_presets, 0, 30);

	if ((params && params.activate !== false) || !s.active_game_preset_id)
		s.active_game_preset_id = pid;

	save_session(s);
	return {
		code: 0,
		message: 'Game preset saved',
		preset: preset,
		game_presets: s.game_presets,
		active_game_preset_id: s.active_game_preset_id
	};
}

function cmd_delete_game_preset(params) {
	let s = load_session();
	let pid = trim((params && params.id) || '');
	if (!pid)
		return { code: 1, message: 'Missing preset id' };

	let next = [];
	for (let p in s.game_presets) {
		if (p && p.id != pid) push(next, p);
	}
	s.game_presets = next;
	if (s.active_game_preset_id == pid)
		s.active_game_preset_id = (length(next) > 0) ? (next[0].id || '') : '';
	save_session(s);
	return {
		code: 0,
		message: 'Game preset deleted',
		game_presets: s.game_presets,
		active_game_preset_id: s.active_game_preset_id
	};
}

function cmd_activate_game_preset(params) {
	let s = load_session();
	let pid = trim((params && params.id) || '');
	let found = null;
	for (let p in s.game_presets) {
		if (p && p.id == pid) { found = p; break; }
	}
	if (!found)
		return { code: 1, message: 'Game preset not found' };
	s.active_game_preset_id = pid;
	save_session(s);
	return {
		code: 0,
		message: 'Active game preset updated',
		active_game_preset_id: pid,
		game_presets: s.game_presets
	};
}

function cmd_save_device_preset(params) {
	let s = load_session();
	let pname = trim((params && params.name) || '') || 'Device Group';
	let pid = trim((params && params.id) || '') || gen_id('dp');
	let rawDevs = (params && type(params.devices) == 'array') ? params.devices : [];
	let tbl = build_mac_ip_table();

	let clean = [];
	let seenMac = {};
	for (let d in rawDevs) {
		let mac = lc(trim((d && (d.mac || d.device_mac)) || ''));
		if (!match(mac, /^([0-9a-f]{2}:){5}[0-9a-f]{2}$/) || seenMac[mac])
			continue;
		seenMac[mac] = true;
		let r = resolve_mac_entry(mac, (d && (d.name || d.hostname)) || '', (d && (d.last_ip || d.ip)) || '', tbl);
		push(clean, {
			mac: mac,
			name: r.name || mac,
			last_ip: r.ip
		});
	}

	let preset = {
		id: pid,
		name: pname,
		devices: clean
	};

	let replaced = false;
	for (let i = 0; i < length(s.device_presets); i++) {
		if (s.device_presets[i] && s.device_presets[i].id == pid) {
			s.device_presets[i] = preset;
			replaced = true;
			break;
		}
	}
	if (!replaced)
		unshift(s.device_presets, preset);

	if (length(s.device_presets) > 20)
		s.device_presets = slice(s.device_presets, 0, 20);

	if ((params && params.activate !== false) || !s.active_device_preset_id)
		s.active_device_preset_id = pid;

	save_session(s);
	return {
		code: 0,
		message: 'Device preset saved',
		preset: preset,
		device_presets: s.device_presets,
		active_device_preset_id: s.active_device_preset_id
	};
}

function cmd_delete_device_preset(params) {
	let s = load_session();
	let pid = trim((params && params.id) || '');
	if (!pid)
		return { code: 1, message: 'Missing preset id' };

	let next = [];
	for (let p in s.device_presets) {
		if (p && p.id != pid) push(next, p);
	}
	s.device_presets = next;
	if (s.active_device_preset_id == pid)
		s.active_device_preset_id = (length(next) > 0) ? (next[0].id || '') : '';
	save_session(s);
	return {
		code: 0,
		message: 'Device preset deleted',
		device_presets: s.device_presets,
		active_device_preset_id: s.active_device_preset_id
	};
}

function cmd_activate_device_preset(params) {
	let s = load_session();
	let pid = trim((params && params.id) || '');
	let found = null;
	for (let p in s.device_presets) {
		if (p && p.id == pid) { found = p; break; }
	}
	if (!found)
		return { code: 1, message: 'Device preset not found' };
	s.active_device_preset_id = pid;
	save_session(s);
	return {
		code: 0,
		message: 'Active device preset updated',
		active_device_preset_id: pid,
		device_presets: s.device_presets
	};
}

// ---------------------------------------------------------------------------
// Acceleration Control (Start / Stop / Control Mode / Hot MAC->IP Sync / Keepalive)
// ---------------------------------------------------------------------------

function cmd_stop_acc(params) {
	let s = load_session();
	let acct = get_active_account(s);

	stop_acc_local();

	let pauseMsg = '';
	let doPause = (params && params.auto_pause !== undefined && params.auto_pause !== null)
		? !!params.auto_pause
		: (uci_get('leigod.base.auto_pause', '1') != '0');
	if (doPause && acct && acct.account_token) {
		let pr = cmd_pause_time();
		pauseMsg = (pr.code == 0) ? ' (timer paused)' : (' (pause warning: ' + pr.message + ')');
	}

	return {
		code: 0,
		message: 'Acceleration stopped and rules cleaned' + pauseMsg
	};
}

function cmd_set_control_mode(params) {
	let prevMode = get_control_mode();
	let mode = normalize_control_mode(params && params.control_mode);
	let pcState = load_pc_state();
	let doPause = (params && params.auto_pause !== undefined && params.auto_pause !== null)
		? !!params.auto_pause
		: (uci_get('leigod.base.auto_pause', '1') != '0');

	if (prevMode != mode && pcState && pcState.active) {
		cmd_stop_acc({ auto_pause: doPause });
	}

	system(['uci', 'set', 'leigod.base.control_mode=' + mode]);
	if (mode == 'companion') {
		// Companion Mode strictly binds to Stock Core (acc-gw)
		system(['uci', 'set', 'leigod.base.core_engine=stock']);
	}
	system(['uci', 'commit', 'leigod']);

	if (mode == 'companion') {
		system(['/usr/lib/leigod/oss.sh', 'stop']);
		system(['uci', 'set', 'leigod.base.enabled=1']);
		system(['uci', 'commit', 'leigod']);
		system(['/etc/init.d/leigod', 'restart']);
		return {
			code: 0,
			control_mode: 'companion',
			core_engine: 'stock',
			message: 'Switched to Companion Mode (Stock Core; TCP 5588 / UDP 6066 ready)'
		};
	}

	if (get_core_engine() == 'oss') {
		system(['/etc/init.d/leigod', 'stop']);
		system(['/etc/init.d/leigod', 'start']);
		return {
			code: 0,
			control_mode: 'emulate',
			core_engine: 'oss',
			message: 'Switched to Emulate Mode (OSS Core)'
		};
	}

	system(['/usr/lib/leigod/oss.sh', 'stop']);
	system(['/etc/init.d/leigod', 'restart']);
	return {
		code: 0,
		control_mode: 'emulate',
		core_engine: 'stock',
		message: 'Switched to Emulate Mode (Stock Core)'
	};
}

function cmd_set_core_engine(params) {
	let cm = get_control_mode();
	let reqCore = (params && params.core_engine == 'oss') ? 'oss' : 'stock';
	let reqTun = (params && params.tun_engine) ? trim(params.tun_engine) : get_tun_engine();
	if (reqTun != 'mihomo' && reqTun != 'sing-box' && reqTun != 'clash-rs')
		reqTun = 'mihomo';

	if (cm == 'companion' && reqCore == 'oss') {
		return { code: 1, message: 'OSS Core is only available in Emulate Mode' };
	}

	let prevCore = get_core_engine();
	let prevTun = get_tun_engine();
	let pcState = load_pc_state();
	let doPause = (params && params.auto_pause !== undefined && params.auto_pause !== null)
		? !!params.auto_pause
		: (uci_get('leigod.base.auto_pause', '1') != '0');

	if ((prevCore != reqCore || prevTun != reqTun) && pcState && pcState.active) {
		cmd_stop_acc({ auto_pause: doPause });
	}

	system(['uci', 'set', 'leigod.base.core_engine=' + reqCore]);
	system(['uci', 'set', 'leigod.base.tun_engine=' + reqTun]);
	system(['uci', 'commit', 'leigod']);

	if (reqCore == 'oss') {
		system(['/etc/init.d/leigod', 'stop']);
		system(['/etc/init.d/leigod', 'start']);
	} else {
		system(['/usr/lib/leigod/oss.sh', 'stop']);
		system(['/etc/init.d/leigod', 'restart']);
	}

	return {
		code: 0,
		core_engine: reqCore,
		tun_engine: reqTun,
		message: (reqCore == 'oss')
			? sprintf('Core switched to OSS (TPROXY: leigod-oss-core, TUN: %s)', reqTun)
			: 'Core switched to Stock (acc-gw)'
	};
}

function infer_area_geo(areaTitle, lineExit) {
	let ex = lc(lineExit || '');
	if (ex == 'jp') return 'jp';
	if (ex == 'kr') return 'kr';
	if (ex == 'hk') return 'hk';
	if (ex == 'tw') return 'tw';
	if (ex == 'sg' || ex == 'sea') return 'sea';
	if (ex == 'us') return 'us';
	if (ex == 'de') return 'de';
	if (ex == 'eu' || ex == 'uk' || ex == 'fr') return 'eu';
	if (ex == 'au') return 'au';
	if (ex == 'ru') return 'ru';

	let t = lc(areaTitle || '');
	if (index(t, '日') > -1 || index(t, '东京') > -1 || index(t, 'jp') > -1) return 'jp';
	if (index(t, '韩') > -1 || index(t, '首尔') > -1 || index(t, 'kr') > -1) return 'kr';
	if (index(t, '港') > -1 || index(t, 'hk') > -1) return 'hk';
	if (index(t, '台') > -1 || index(t, 'tw') > -1) return 'tw';
	if (index(t, '新') > -1 || index(t, '亚') > -1 || index(t, '东南亚') > -1) return 'sea';
	if (index(t, '美') > -1 || index(t, 'us') > -1) return 'us';
	if (index(t, '欧') > -1 || index(t, '德') > -1 || index(t, 'eu') > -1) return 'eu';
	if (index(t, '澳') > -1 || index(t, 'au') > -1) return 'au';
	if (index(t, '俄') > -1 || index(t, 'ru') > -1) return 'ru';
	return 'global';
}

function cmd_start_acc(params) {
	let s = load_session();
	let acct = get_active_account(s);
	if (!acct || !acct.account_token)
		return { code: 1, message: 'No active Emulate account; sign in via QR code in Mode tab first' };

	// Resolve Game Preset + optional explicit overrides
	let gp = find_game_preset(s, params && params.game_preset_id);
	let gid = int((params && params.game_id) || (gp && gp.game_id) || 0);
	let aid = int((params && params.area_id) || (gp && gp.area_id) || 0);
	let lid = int((params && params.line_id !== undefined && params.line_id !== null) ? params.line_id : ((gp && gp.line_id) || 0));
	let ltype = int((params && params.line_type !== undefined && params.line_type !== null) ? params.line_type : ((gp && gp.line_type) || 0));
	let gameTitle = (params && params.game_title) || (gp && gp.game_name) || '';
	let areaTitle = (params && params.area_title) || (gp && gp.region) || '';
	let lineTitle = (params && params.line_title) || (gp && gp.line) || '';
	let lineExit = '';

	if (gid <= 0 || aid <= 0)
		return { code: 1, message: 'No Game Preset selected; create and activate a Game Preset in the Mode tab first' };

	// Resolve Device Preset MACs through 4-tier dynamic MAC -> IP table (allows offline devices with static/last_ip!)
	let dp = find_device_preset(s, params && params.device_preset_id);
	let presetDevs = (dp && type(dp.devices) == 'array') ? dp.devices : [];
	if (length(presetDevs) == 0)
		return { code: 1, message: 'No devices in active Device Preset; select devices in the Devices tab first' };

	let tbl = build_mac_ip_table();
	let accDevices = [];
	let watchMacs = [];
	let sessionDirty = false;
	for (let i = 0; i < length(presetDevs); i++) {
		let d = presetDevs[i];
		if (!d || !is_mac(d.mac)) continue;
		let r = resolve_mac_entry(d.mac, d.name, d.last_ip, tbl);
		push(watchMacs, r.mac);
		if (r.live_ip != '' && r.live_ip != d.last_ip) {
			d.last_ip = r.live_ip;
			sessionDirty = true;
		}
		if (r.name != '' && r.name != d.name) {
			d.name = r.name;
			sessionDirty = true;
		}
		if (r.ip != '' && is_ipv4(r.ip)) {
			push(accDevices, {
				device_ip: r.ip,
				device_mac: r.mac
			});
		}
	}
	if (sessionDirty)
		save_session(s);

	let useOss = is_oss_mode();
	if (!useOss && length(accDevices) == 0)
		return { code: 1, message: 'Selected offline devices have no known or static IP yet; assign a fallback IP or connect them once' };

	let lan_ip = tbl.router_ip;
	if (!lan_ip)
		return { code: 1, message: 'Cannot resolve router LAN IPv4 address' };

	// Fast path: if preset already specifies a line_id > 0, skip cloud line_list lookup
	// and only fall back to line_list if /client/startacc rejects the line.
	let lineCache = null;
	let resolveBestLine = () => {
		let ll = lineCache || cmd_line_list(gid, aid);
		if (!ll || ll.code != 0 || !ll.lines || length(ll.lines) == 0)
			return { ok: false, msg: (ll && ll.message) || 'No available acceleration lines for selected region' };
		lineCache = ll;
		let matchedLine = null;
		if (lid > 0) {
			for (let ln in ll.lines) {
				if (ln && int(ln.line_id) == lid) {
					matchedLine = ln;
					break;
				}
			}
		}
		if (!matchedLine) {
			matchedLine = ll.lines[0];
			let wasExplicit = (lid > 0);
			lid = matchedLine.line_id;
			lineTitle = matchedLine.line_title + (wasExplicit ? ' (Auto fallback)' : ' (Auto)');
		} else {
			lineTitle = matchedLine.line_title;
		}
		lineExit = matchedLine.line_exit || '';
		return { ok: true };
	};

	if (lid <= 0) {
		let r = resolveBestLine();
		if (!r.ok) return { code: 1, message: r.msg };
	}

	// Official Leigod behavior: always auto-resume timer if paused (pre-resume saves 1 RTT)
	if (int(acct.pause_status || 0) == 1) {
		let rec = cmd_resume_time();
		if (rec.code != 0)
			return { code: 1, message: 'Timer is paused and auto-resume failed: ' + rec.message };
	}

	let ctx = acct_ctx(acct, s);
	let do_start = () => api1_post('/client/startacc', {
		account_token: acct.account_token,
		game_id: gid,
		area_id: aid,
		line_id: lid,
		line_type: ltype,
		os_type: 0,
		region_code: 1,
		client_version: CLIENT_VER,
		engine_version: ENGINE_VER,
		hardware_id: ctx.hardware_id
	}, ctx, true);

	let sa = do_start();
	if (sa && sa.code == 400212) {
		let rec = cmd_resume_time();
		if (rec.code != 0)
			return { code: 1, message: 'Timer is paused and auto-resume failed: ' + rec.message };
		sa = do_start();
	}
	if ((!sa || sa.code != 0 || !sa.data || !sa.data.line_user || !sa.data.speed_ip) && lid > 0) {
		// Cached line_id may have expired; fallback to live line_list once
		let r = resolveBestLine();
		if (r.ok) sa = do_start();
	}

	if (!sa || sa.code != 0 || !sa.data || !sa.data.line_user || !sa.data.speed_ip)
		return { code: 1, message: (sa && sa.msg) || 'Failed to acquire acceleration node from cloud' };

	let d = sa.data;
	let u = d.line_user;
	let p = d.line_token;
	let ip = d.speed_ip;
	let port = int(d.pc_port || 5438);
	let mainNode = sprintf('s5://%s:%s@%s:%d', u, p, ip, port);

	let allNode = [{ node: mainNode, ping: 20, speed_sign: '' }];
	let seenIp = {};
	seenIp[ip] = true;
	for (let sp in (d.spare_port_list || [])) {
		if (sp && sp.speed_ip && !seenIp[sp.speed_ip]) {
			seenIp[sp.speed_ip] = true;
			push(allNode, {
				node: sprintf('s5://%s:%s@%s:%d', u, p, sp.speed_ip, int(sp.pc_port || 5438)),
				ping: 25,
				speed_sign: ''
			});
		}
	}
	for (let al in (d.area_speed_line_list || [])) {
		if (al && al.speed_ip && !seenIp[al.speed_ip]) {
			seenIp[al.speed_ip] = true;
			push(allNode, {
				node: sprintf('s5://%s:%s@%s:%d', u, p, al.speed_ip, int(al.pc_port || 5438)),
				ping: 30,
				speed_sign: ''
			});
		}
	}

	let areaTag = infer_area_geo(areaTitle, lineExit);
	let geoMap = {
		'': [mainNode], 'cn': ['direct'], 'global': [mainNode], 'hk': [mainNode], 'tw': [mainNode],
		'jp': [mainNode], 'kr': [mainNode], 'sea': [mainNode], 'asia': [mainNode], 'us': [mainNode],
		'eu': [mainNode], 'de': [mainNode], 'au': [mainNode], 'ru': [mainNode], 'br': [mainNode],
		'tr': [mainNode], 'ua': [mainNode], 'ind': [mainNode], 'idn': [mainNode], 'ph': [mainNode],
		'pk': [mainNode], 'kaz': [mainNode], 'mx': [mainNode], 'arg': [mainNode], 'my': [mainNode],
		'vn': [mainNode], 'mc': [mainNode], 'sjjc': [mainNode], 'download': [mainNode]
	};
	geoMap[areaTag] = [mainNode];

	let innerConf = {
		game: {
			area: areaTag,
			dyn_line: false,
			dynamic_geo_threshold: '1,50',
			dynamic_geo_udp: false,
			id: sprintf('%d', gid),
			proxy: ''
		},
		ipdata: { path: '/etc/config/ipdatacloud_country.xdb' },
		limit: { cdn_kb: 0, data_kb: 0, down_kb: 0, play_kb: 0, up_kb: 0 },
		log: (uci_get('leigod.base.log_level', 'info') == 'none')
			? { level: 'error', outFile: false, path: '/tmp/acc/log/' }
			: { level: uci_get('leigod.base.log_level', 'info'), outFile: true, path: '/tmp/acc/log/' },
		report: {
			domain: { enable: false, interval: 0, url: '' },
			engineEventsReport: { enable: false, interval: 60, url: '' },
			flowReport: { enable: false, interval: 600, url: '' },
			heart: { enable: false, interval: 180, url: '' },
			ipPortProtocolReport: { enable: false, interval: 180, url: '' },
			statistics: { enable: false, interval: 600, url: '' }
		},
		rules: [],
		server: {
			allNode: allNode,
			auth: { s5: u + ':' + p, ss: 'aes-256-cfb:' + p },
			dns: ['114.114.114.114:53', '119.29.29.29:53', '223.5.5.5:53'],
			dynNode: [],
			geo: geoMap,
			tagNodeList: [],
			tcp: [mainNode]
		},
		user: {
			app_id: 'nnMobile_d0k3duup',
			id: acct.nn_id || '0',
			reqChannel: '2',
			speed_sign: '',
			token: acct.account_token,
			version: '710'
		}
	};

	let modeP = fs.popen('. /usr/lib/leigod/common.sh; leigod_get_configured_mode', 'r');
	let cfgMode = modeP ? trim(modeP.read('all') || 'tproxy') : 'tproxy';
	if (modeP) modeP.close();

	if (useOss) {
		let macCsv = join(',', watchMacs);
		let ipList = [];
		for (let ad in accDevices) {
			if (ad && ad.device_ip) push(ipList, ad.device_ip);
		}
		let ipCsv = join(',', ipList);
		let spareList = [];
		for (let sp in (d.spare_port_list || [])) {
			if (sp && sp.speed_ip && sp.speed_ip != ip) {
				push(spareList, sprintf('%s:%d', sp.speed_ip, int(sp.pc_port || 5438)));
			}
		}
		let spareCsv = join(',', spareList);
		let tunEng = get_tun_engine();

		// Export per-game lrs1 rules from /client/startacc + user custom domains for leigod-oss-core
		let lrs1Blobs = [];
		if (type(d.game_new_pc_rules) == 'string' && d.game_new_pc_rules != '')
			push(lrs1Blobs, d.game_new_pc_rules);
		if (type(d.game_ss_rules) == 'string' && d.game_ss_rules != '' && d.game_ss_rules != d.game_new_pc_rules)
			push(lrs1Blobs, d.game_ss_rules);
		for (let pr in (d.speed_platform_rules || [])) {
			if (pr && type(pr.speed_rules) == 'string' && pr.speed_rules != '')
				push(lrs1Blobs, pr.speed_rules);
		}
		let splitCustomDomains = (raw) => {
			let out = [];
			if (!raw) return out;
			for (let tok in split(replace(replace(replace(raw, ';', ','), '\n', ','), ' ', ','), ',')) {
				let v = trim(tok);
				if (v != '') push(out, v);
			}
			return out;
		};
		let rulesPayload = {
			lrs1_blobs: lrs1Blobs,
			custom_allow: splitCustomDomains(uci_get('leigod.base.oss_custom_allow', '')),
			custom_deny: splitCustomDomains(uci_get('leigod.base.oss_custom_deny', ''))
		};
		fs.writefile('/tmp/leigod_oss_rules.json', sprintf('%J\n', rulesPayload));

		// Only stop stock acc-gw if it is actually running (avoid unnecessary watchdog restart/sleep)
		system(['sh', '-c', '. /usr/lib/leigod/common.sh; leigod_is_running && leigod_graceful_kill_core || true']);
		let ossArgs = ['start', cfgMode, tunEng, ip, sprintf('%d', port), u, p, macCsv, ipCsv, spareCsv];
		let quotedArgs = [];
		for (let a in ossArgs) push(quotedArgs, sh_quote(a));
		let rvp = fs.popen(sprintf('sh -c %s sh %s 2>&1',
			sh_quote('exec /usr/lib/leigod/oss.sh "$@"'),
			join(' ', quotedArgs)), 'r');
		let rvOut = rvp ? trim(rvp.read('all') || '') : '';
		let rvRc = rvp ? rvp.close() : 1;
		if (rvRc != 0) {
			return { code: 1, message: rvOut || 'Failed to start OSS Core' };
		}

		let pcState = {
			active: true,
			engine: 'oss',
			tun_engine: (cfgMode == 'tun') ? tunEng : '',
			account_id: acct.nn_id || '',
			game_preset_id: (gp && gp.id) || '',
			game_preset_name: (gp && gp.name) || '',
			device_preset_id: (dp && dp.id) || '',
			device_preset_name: (dp && dp.name) || '',
			game_id: gid,
			game_title: gameTitle || sprintf('Game #%d', gid),
			area_id: aid,
			area_title: areaTitle || '',
			line_id: lid,
			line_type: ltype,
			line_title: lineTitle,
			line_user: u,
			speed_ip: ip,
			pc_port: port,
			spare_nodes: spareList,
			node_count: 1 + length(spareList),
			devices: accDevices,
			watch_macs: watchMacs,
			started_at: time(),
			last_keepalive: time()
		};
		fs.writefile(PC_STATE_FILE, sprintf('%J\n', pcState));

		if (uci_get('leigod.base.enabled', '1') == '0') {
			system(['uci', 'set', 'leigod.base.enabled=1']);
			system(['uci', 'commit', 'leigod']);
		}
		// Ensure watchdog is running without killing/restarting an already-live watchdog
		system(['sh', '-c', '. /usr/lib/leigod/common.sh; leigod_is_watchdog_running || /etc/init.d/leigod start']);

		return {
			code: 0,
			message: sprintf('OSS Core started: %s (%s / %s)', pcState.game_title, pcState.area_title || '-', pcState.line_title),
			state: pcState
		};
	}

	let accMode = (cfgMode == 'tun') ? 1 : 2;

	let coreConf = {
		acc_mode: accMode,
		acceleration: [{
			PC: {
				acc_conf: sprintf('%.J', innerConf),
				all_devices: accDevices,
				catalog_type: 2,
				device_ip: '',
				device_mac: '',
				device_type: 2,
				game_area: areaTag,
				name: gameTitle || sprintf('Game #%d', gid),
				server: sprintf('%d', gid),
				state: 1,
				sub_type: 0,
				sub_type_str: ''
			}
		}],
		owner_type: 1,
		tproxy_ip: (accMode == 2) ? lan_ip : ''
	};

	system(['uci', 'set', 'leigod.base.control_mode=emulate']);
	system(['uci', 'set', 'leigod.base.enabled=1']);
	system(['uci', 'commit', 'leigod']);

	system(['/etc/init.d/leigod', 'stop']);
	fs.mkdir('/tmp/acc');
	fs.mkdir('/tmp/acc/log');
	let tmp_conf = CORE_CONF + '.tmp';
	fs.writefile(tmp_conf, sprintf('%.J\n', coreConf));
	fs.rename(tmp_conf, CORE_CONF);

	let pcState = {
		active: true,
		account_id: acct.nn_id || '',
		game_preset_id: (gp && gp.id) || '',
		game_preset_name: (gp && gp.name) || '',
		device_preset_id: (dp && dp.id) || '',
		device_preset_name: (dp && dp.name) || '',
		game_id: gid,
		game_title: gameTitle || sprintf('Game #%d', gid),
		area_id: aid,
		area_title: areaTitle || '',
		line_id: lid,
		line_title: lineTitle,
		line_user: u,
		speed_ip: ip,
		pc_port: port,
		node_count: length(allNode),
		devices: accDevices,
		watch_macs: watchMacs,
		started_at: time(),
		last_keepalive: time()
	};
	fs.writefile(PC_STATE_FILE, sprintf('%J\n', pcState));

	system(['/etc/init.d/leigod', 'start']);

	let ok = false;
	for (let w = 0; w < 6; w++) {
		sleep(1000);
		let wp = fs.popen('. /usr/lib/leigod/common.sh; leigod_get_worker_pids', 'r');
		let wout = wp ? trim(wp.read('all') || '') : '';
		if (wp) wp.close();
		if (wout != '') {
			ok = true;
			break;
		}
	}

	for (let dev in accDevices) {
		if (!dev || !is_ipv4(dev.device_ip)) continue;
		system(['sh', '-c', '. /usr/lib/leigod/common.sh; leigod_flush_nss_conntrack "$1"', 'sh', dev.device_ip]);
	}

	let daemonUp = false;
	let dpg = fs.popen('. /usr/lib/leigod/common.sh; leigod_is_running && echo up', 'r');
	daemonUp = dpg ? (trim(dpg.read('all') || '') == 'up') : false;
	if (dpg) dpg.close();

	return {
		// A running daemon with a not-yet-spawned worker is "pending", not a failure.
		code: (ok || daemonUp) ? 0 : 1,
		pending: !ok,
		message: ok
			? sprintf('Acceleration started: %s (%s / %s)', pcState.game_title, pcState.area_title || '-', pcState.line_title)
			: (daemonUp
				? 'Acceleration requested; tunnel is still initializing (see Logs).'
				: 'acc-gw did not start within timeout; inspect Logs'),
		state: pcState
	};
}

function cmd_sync_active_devices() {
	if (get_control_mode() == 'companion')
		return { code: 0, skipped: true };
	let st = load_pc_state();
	if (!st || !st.active)
		return { code: 0, skipped: true };

	let s = load_session();
	let dp = find_device_preset(s, st.device_preset_id);
	if (!dp || type(dp.devices) != 'array')
		return { code: 0, skipped: true };

	let activeIps = {};
	for (let ad in (st.devices || [])) {
		if (ad && ad.device_ip) activeIps[ad.device_ip] = true;
	}

	let tbl = build_mac_ip_table();
	let added = [];
	let sessionDirty = false;

	for (let d in dp.devices) {
		if (!d || !is_mac(d.mac)) continue;
		let r = resolve_mac_entry(d.mac, d.name, d.last_ip, tbl);
		if (r.live_ip != '' && r.live_ip != d.last_ip) {
			d.last_ip = r.live_ip;
			sessionDirty = true;
		}
		if (r.live_ip != '' && is_ipv4(r.live_ip) && !activeIps[r.live_ip]) {
			activeIps[r.live_ip] = true;
			push(st.devices, { device_ip: r.live_ip, device_mac: r.mac });
			push(added, r.live_ip);
			// Hot-inject new IP into running ipset(s) and nftables target set + flush conntrack.
			// The address is passed as a positional parameter, never interpolated into shell code.
			system(['sh', '-c',
				'for s in $(ipset list -n 2>/dev/null | grep "^target_"); do ipset -exist add "$s" "$1" 2>/dev/null; done; ' +
				'nft add element inet tproxy_table target_src_ips_ { "$1" } 2>/dev/null || true; ' +
				'. /usr/lib/leigod/common.sh; leigod_flush_nss_conntrack "$1"',
				'sh', r.live_ip]);
		}
	}

	if (length(added) > 0)
		fs.writefile(PC_STATE_FILE, sprintf('%J\n', st));
	if (sessionDirty)
		save_session(s);

	return { code: 0, added: added };
}

function cmd_keepalive() {
	if (get_control_mode() == 'companion')
		return { code: 0, skipped: true };
	let st = load_pc_state();
	if (!st || !st.active)
		return { code: 0, skipped: true };
	let s = load_session();
	let acct = get_active_account(s);
	if (!acct || !acct.account_token)
		return { code: 1, message: 'No session token' };

	let ctx = acct_ctx(acct, s);
	let res = api1_post('/client/speedtoken', {
		account_token: acct.account_token,
		area_id: st.area_id,
		city_name_cn: ctx.city_name_cn,
		client_version: CLIENT_VER,
		delay_average: 15,
		delay_max: 20,
		delay_min: 10,
		engine_version: ENGINE_VER,
		game_id: st.game_id,
		hardware_id: ctx.hardware_id,
		is_exclusive: 0,
		isp: ctx.isp,
		line_cur: st.line_id,
		loss_rate: 0,
		os_type: 0,
		province_code: ctx.province_code,
		province_name: ctx.province_name,
		recv_bytes: 1024,
		region_code: 1,
		send_bytes: 1024
	}, ctx, true);

	st.last_keepalive = time();
	fs.writefile(PC_STATE_FILE, sprintf('%J\n', st));
	return { code: (res && res.code == 0) ? 0 : 1, msg: (res && res.msg) || '' };
}

// ---------------------------------------------------------------------------
// Entrypoint
// ---------------------------------------------------------------------------

function read_stdin_json() {
	let raw = fs.stdin.read('all') || '';
	if (!trim(raw)) return {};
	try { return json(raw) || {}; } catch (e) { return {}; }
}

let cmd = ARGV[0] || '';
let out;

if (cmd == 'qr_create') {
	out = cmd_qr_create();
} else if (cmd == 'qr_poll') {
	out = cmd_qr_poll(ARGV[1] || read_stdin_json().qrcode_code);
} else if (cmd == 'login_password') {
	out = cmd_login_password(read_stdin_json());
} else if (cmd == 'sms_send') {
	out = cmd_sms_send(read_stdin_json());
} else if (cmd == 'login_sms') {
	out = cmd_login_sms(read_stdin_json());
} else if (cmd == 'account_status') {
	out = cmd_account_status();
} else if (cmd == 'ping_accounts') {
	out = cmd_ping_accounts(read_stdin_json());
} else if (cmd == 'speed_stats') {
	out = cmd_speed_stats(read_stdin_json());
} else if (cmd == 'recent_games') {
	out = cmd_recent_games();
} else if (cmd == 'switch_account') {
	out = cmd_switch_account(read_stdin_json());
} else if (cmd == 'delete_account') {
	out = cmd_delete_account(read_stdin_json());
} else if (cmd == 'pause_time') {
	out = cmd_pause_time();
} else if (cmd == 'resume_time') {
	out = cmd_resume_time();
} else if (cmd == 'sync_games') {
	out = cmd_sync_games();
} else if (cmd == 'search_games') {
	let p = read_stdin_json();
	out = cmd_search_games(ARGV[1] ?? p.query ?? '', ARGV[2] ?? p.limit ?? 25, ARGV[3] ?? p.ids ?? null);
} else if (cmd == 'line_list') {
	let p = read_stdin_json();
	out = cmd_line_list(ARGV[1] ?? p.game_id, ARGV[2] ?? p.area_id);
} else if (cmd == 'ping_lines') {
	let p = read_stdin_json();
	out = cmd_ping_lines(p.ips || []);
} else if (cmd == 'lan_devices') {
	out = { code: 0, devices: get_lan_devices() };
} else if (cmd == 'set_control_mode') {
	out = cmd_set_control_mode(read_stdin_json());
} else if (cmd == 'set_core_engine') {
	out = cmd_set_core_engine(read_stdin_json());
} else if (cmd == 'get_presets') {
	out = cmd_get_presets();
} else if (cmd == 'save_game_preset') {
	out = cmd_save_game_preset(read_stdin_json());
} else if (cmd == 'delete_game_preset') {
	out = cmd_delete_game_preset(read_stdin_json());
} else if (cmd == 'activate_game_preset') {
	out = cmd_activate_game_preset(read_stdin_json());
} else if (cmd == 'save_device_preset') {
	out = cmd_save_device_preset(read_stdin_json());
} else if (cmd == 'delete_device_preset') {
	out = cmd_delete_device_preset(read_stdin_json());
} else if (cmd == 'activate_device_preset') {
	out = cmd_activate_device_preset(read_stdin_json());
} else if (cmd == 'tunnel_info') {
	out = cmd_tunnel_info();
} else if (cmd == 'game_check') {
	out = detect_game_activity();
} else if (cmd == 'start_acc') {
	out = cmd_start_acc(read_stdin_json());
} else if (cmd == 'stop_acc') {
	out = cmd_stop_acc(read_stdin_json());
} else if (cmd == 'sync_active_devices') {
	out = cmd_sync_active_devices();
} else if (cmd == 'keepalive') {
	out = cmd_keepalive();
} else {
	out = { code: 1, message: 'Unknown command: ' + cmd };
}

print(sprintf('%J\n', out));
release_session_lock();
