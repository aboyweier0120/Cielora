/// 注入到每个插件 QuickJS 运行时里的 JS 引导层（prelude）。
///
/// 职责：
/// 1. 暴露 `cielora` 宿主桥（request / storage / log / now），全部走 Promise；
/// 2. 提供最小 CommonJS 环境所需的 `require`，内置 `axios`、`qs` 两个最常用依赖；
/// 3. 定义 `__cieloraInvoke`（Dart 调用插件方法）与 `__cieloraHostResolve`（宿主回调插件）。
///
/// 说明：`crypto-js`、`cheerio`、`dayjs`、`he` 这类重依赖当前只给出明确报错，
/// 等 M1-3 接入真实插件时按实际需要再逐个补（cheerio 依赖 Node 的 Buffer/stream，
/// 在 QuickJS 里需要专门适配，不适合赶工硬塞）。
library;

const String kJsPrelude = r'''
(function () {
  var hostSeq = 0;
  var hostPending = {};

  function hostCall(method, params) {
    var rid = ++hostSeq;
    return new Promise(function (resolve, reject) {
      hostPending[rid] = { resolve: resolve, reject: reject };
      sendMessage('__cielora_host', JSON.stringify({
        rid: rid,
        method: method,
        params: params || {}
      }));
    });
  }

  // Dart 侧把宿主调用结果回灌进来（字符串形式，避免对象跨边界序列化问题）
  globalThis.__cieloraHostResolve = function (json) {
    var m;
    try { m = JSON.parse(json); } catch (e) { return; }
    var p = hostPending[m.rid];
    if (!p) return;
    delete hostPending[m.rid];
    if (m.ok) p.resolve(m.data);
    else p.reject(new Error(m.error || 'host error'));
  };

  // ---------- qs ----------
  function qsEncode(v) { return encodeURIComponent(v); }
  function qsStringify(obj, prefix) {
    var out = [];
    function walk(o, key) {
      if (o === null || o === undefined) { out.push(qsEncode(key) + '='); return; }
      if (typeof o === 'object') {
        for (var k in o) {
          if (!Object.prototype.hasOwnProperty.call(o, k)) continue;
          walk(o[k], key ? key + '[' + k + ']' : k);
        }
        return;
      }
      out.push(qsEncode(key) + '=' + qsEncode(String(o)));
    }
    walk(obj, prefix || '');
    return out.join('&');
  }
  function qsParse(str) {
    var ret = {};
    if (!str) return ret;
    var parts = String(str).split('&');
    for (var i = 0; i < parts.length; i++) {
      if (!parts[i]) continue;
      var idx = parts[i].indexOf('=');
      var k = idx < 0 ? parts[i] : parts[i].slice(0, idx);
      var v = idx < 0 ? '' : parts[i].slice(idx + 1);
      ret[decodeURIComponent(k)] = decodeURIComponent(v);
    }
    return ret;
  }

  var cielora = {
    version: '0.1.0',
    request: function (opts) { return hostCall('request', opts || {}); },
    storage: {
      get: function (key) { return hostCall('storage.get', { key: key }); },
      set: function (key, value) { return hostCall('storage.set', { key: key, value: value }); },
      remove: function (key) { return hostCall('storage.remove', { key: key }); },
      keys: function () { return hostCall('storage.keys', {}); }
    },
    log: function (level, message) {
      try {
        sendMessage('__cielora_log', JSON.stringify({
          level: level || 'info',
          message: typeof message === 'string' ? message : String(message)
        }));
      } catch (e) { /* 日志失败不影响主流程 */ }
    },
    now: function () { return Date.now(); }
  };
  globalThis.cielora = cielora;

  // ---------- axios shim ----------
  function toResponse(res, config) {
    var data = res.body;
    var rt = config.responseType || 'json';
    if (rt !== 'text' && rt !== 'arraybuffer' && data !== null && data !== undefined && data !== '') {
      try { data = JSON.parse(data); } catch (e) { /* 保持原文字 */ }
    }
    return {
      data: data,
      status: res.status,
      statusText: res.statusText || '',
      headers: res.headers || {},
      config: config,
      request: {}
    };
  }

  function makeAxios(defaults) {
    function axios(config) {
      if (typeof config === 'string') config = { url: config };
      config = config || {};
      var merged = {};
      for (var k in defaults) merged[k] = defaults[k];
      for (var k2 in config) merged[k2] = config[k2];
      if (merged.params) {
        var q = qsStringify(merged.params);
        if (q) merged.url += (merged.url.indexOf('?') >= 0 ? '&' : '?') + q;
      }
      var payload = merged.data;
      if (payload !== null && payload !== undefined && typeof payload !== 'string') {
        payload = JSON.stringify(payload);
      }
      return cielora.request({
        url: merged.url,
        method: (merged.method || 'GET').toUpperCase(),
        headers: merged.headers || {},
        data: payload === undefined ? null : payload,
        timeout: merged.timeout || 15000,
        responseType: merged.responseType || 'json'
      }).then(function (res) {
        var r = toResponse(res, merged);
        var ok = merged.validateStatus
          ? merged.validateStatus(res.status)
          : (res.status >= 200 && res.status < 400);
        if (ok) return r;
        var err = new Error('Request failed with status code ' + res.status);
        err.response = r;
        err.config = merged;
        throw err;
      });
    }
    axios.request = axios;
    axios.get = function (url, config) {
      config = config || {}; config.url = url; config.method = 'GET'; return axios(config);
    };
    axios.post = function (url, data, config) {
      config = config || {}; config.url = url; config.method = 'POST'; config.data = data; return axios(config);
    };
    axios.create = function (cfg) { return makeAxios(cfg || {}); };
    axios.default = axios;
    return axios;
  }

  // ---------- 定时器 shim ----------
  // QuickJS 本身没有 setTimeout/setInterval，但插件里到处是
  // `await new Promise(r => setTimeout(r, 300))`、`clearTimeout(t)`、
  // `queueMicrotask(...)`。宿主每 25ms 调一次 __cieloraRunTimers 把到期的回调放出去。
  var __timers = { seq: 1, items: [] };

  function __addTimer(fn, ms, repeat, extraArgs) {
    var id = __timers.seq++;
    var delay = typeof ms === 'number' && ms >= 0 ? ms : 0;
    __timers.items.push({
      id: id,
      at: Date.now() + delay,
      delay: delay,
      repeat: repeat ? Math.max(delay, 1) : 0,
      fn: fn,
      args: extraArgs || []
    });
    return id;
  }

  function __clearTimer(id) {
    for (var i = 0; i < __timers.items.length; i++) {
      if (__timers.items[i].id === id) {
        __timers.items.splice(i, 1);
        return;
      }
    }
  }

  globalThis.setTimeout = function (fn, ms) {
    return __addTimer(fn, ms, false, Array.prototype.slice.call(arguments, 2));
  };
  globalThis.setInterval = function (fn, ms) {
    return __addTimer(fn, ms, true, Array.prototype.slice.call(arguments, 2));
  };
  globalThis.clearTimeout = __clearTimer;
  globalThis.clearInterval = __clearTimer;
  globalThis.setImmediate = function (fn) {
    return __addTimer(fn, 0, false, Array.prototype.slice.call(arguments, 1));
  };
  globalThis.clearImmediate = __clearTimer;
  if (typeof globalThis.queueMicrotask === 'undefined') {
    globalThis.queueMicrotask = function (fn) {
      Promise.resolve().then(fn);
    };
  }

  globalThis.__cieloraRunTimers = function () {
    var now = Date.now();
    var due = [];
    var rest = [];
    for (var i = 0; i < __timers.items.length; i++) {
      var t = __timers.items[i];
      if (t.at <= now) due.push(t);
      else rest.push(t);
    }
    __timers.items = rest;
    for (var j = 0; j < due.length; j++) {
      var timer = due[j];
      try {
        timer.fn.apply(null, timer.args);
      } catch (e) {
        try { cielora.log('warn', '定时器回调异常: ' + __errText(e)); } catch (_) {}
      }
      if (timer.repeat > 0) {
        timer.at = Date.now() + timer.repeat;
        __timers.items.push(timer);
      }
    }
    return due.length;
  };

  // ---------- process shim ----------
  // 插件打包产物里常见 `typeof process !== 'undefined' && process.env.XXX`，
  // 真给一个空环境比让它 ReferenceError 友好得多。
  if (typeof globalThis.process === 'undefined') {
    var __env = {};
    globalThis.process = {
      env: __env,
      argv: ['cielora', 'plugin'],
      platform: 'linux',
      version: 'v18.0.0',
      versions: { node: '18.0.0' },
      cwd: function () { return '/'; },
      nextTick: function (fn) {
        setTimeout(fn, 0);
      }
    };
  }

  // ---------- crypto-js shim ----------
  // 真正的计算在 Dart（crypto 包）里做，JS 这层只负责保持 crypto-js 的
  // 同步调用语义：CryptoJS.MD5(x).toString() 必须立刻拿到值。
  var __enc = {
    Hex: { __enc: 'hex' },
    Base64: { __enc: 'base64' },
    Utf8: { __enc: 'utf8' },
    Latin1: { __enc: 'latin1' }
  };

  function __waString(hex, enc) {
    var type = (enc && enc.__enc) || 'hex';
    if (type === 'base64') return __cieloraHexToBase64(hex);
    if (type === 'utf8' || type === 'latin1') return __cieloraHexToUtf8(hex);
    return hex;
  }

  function __wordArray(hex) {
    var wa = {
      __hex: hex || '',
      toString: function (enc) { return __waString(this.__hex, enc); },
      concat: function (other) {
        this.__hex += (other && other.__hex) || '';
        this.sigBytes = this.__hex.length / 2;
        return this;
      },
      clamp: function () { return this; }
    };
    wa.sigBytes = wa.__hex.length / 2;
    return wa;
  }

  function __isWordArray(value) {
    return value && typeof value === 'object' && typeof value.__hex === 'string';
  }

  function __toHex(value) {
    if (__isWordArray(value)) return value.__hex;
    return __cieloraUtf8ToHex(String(value));
  }

  function __hashValue(algo, message) {
    if (__isWordArray(message)) return __wordArray(__cieloraDigest(algo, message.__hex, true));
    return __wordArray(__cieloraDigest(algo, String(message), false));
  }

  function __hmacValue(algo, message, key) {
    var keySpec = __isWordArray(key) ? 'hex:' + key.__hex : String(key);
    if (__isWordArray(message)) {
      return __wordArray(__cieloraHmacHex(algo, keySpec, message.__hex));
    }
    return __wordArray(__cieloraHmac(algo, keySpec, String(message)));
  }

  // AES：crypto-js 的入参可以是 WordArray，也可以是 base64/utf8 字符串。
  // 约定：key/iv 为 WordArray 时按二进制；为字符串时按 UTF-8 字节。
  function __aes(decrypt, message, key, cfg) {
    cfg = cfg || {};
    var modeName = (cfg.mode && cfg.mode.name) || 'CBC';
    var keyHex;
    if (__isWordArray(key)) keyHex = key.__hex;
    else if (cfg.key && __isWordArray(cfg.key)) keyHex = cfg.key.__hex;
    else keyHex = __cieloraUtf8ToHex(String(key));
    var ivHex = cfg.iv ? __toHex(cfg.iv) : '';

    var dataHex;
    if (decrypt) {
      // crypto-js 的密文一般是 base64 字符串，也可能是 encrypt() 返回的 CipherParams
      if (__isWordArray(message)) dataHex = message.__hex;
      else if (message && __isWordArray(message.ciphertext)) dataHex = message.ciphertext.__hex;
      else if (typeof message === 'string') dataHex = __cieloraBase64ToHex(message);
      else dataHex = __toHex(message);
    } else {
      dataHex = __toHex(message);
    }

    var outHex = __cieloraAes(modeName, keyHex, ivHex, dataHex, decrypt ? 1 : 0);
    if (!outHex && !decrypt) {
      throw new Error('AES 加密失败（key 长度需为 16/24/32 字节，iv 需为 16 字节）');
    }
    if (decrypt) return __wordArray(outHex);

    // 对齐 crypto-js：encrypt() 返回 CipherParams，插件常取 .ciphertext 或直接 toString()
    var wa = __wordArray(outHex);
    return {
      ciphertext: wa,
      key: __wordArray(keyHex),
      iv: ivHex ? __wordArray(ivHex) : undefined,
      __hex: outHex,
      toString: function (enc) { return __waString(outHex, enc); }
    };
  }

  function buildCryptoJs() {
    var CryptoJS = {
      lib: {
        WordArray: {
          create: function (input) {
            if (__isWordArray(input)) return __wordArray(input.__hex);
            if (Array.isArray(input)) {
              var hex = '';
              for (var i = 0; i < input.length; i++) {
                var b = input[i] & 0xff;
                hex += ('0' + b.toString(16)).slice(-2);
              }
              return __wordArray(hex);
            }
            if (input && typeof input.words === 'object') return __wordArray('');
            return __wordArray('');
          }
        }
      },
      enc: __enc,
      MD5: function (m) { return __hashValue('md5', m); },
      SHA1: function (m) { return __hashValue('sha1', m); },
      SHA224: function (m) { return __hashValue('sha224', m); },
      SHA256: function (m) { return __hashValue('sha256', m); },
      SHA384: function (m) { return __hashValue('sha384', m); },
      SHA512: function (m) { return __hashValue('sha512', m); },
      HmacMD5: function (m, k) { return __hmacValue('md5', m, k); },
      HmacSHA1: function (m, k) { return __hmacValue('sha1', m, k); },
      HmacSHA224: function (m, k) { return __hmacValue('sha224', m, k); },
      HmacSHA256: function (m, k) { return __hmacValue('sha256', m, k); },
      HmacSHA384: function (m, k) { return __hmacValue('sha384', m, k); },
      HmacSHA512: function (m, k) { return __hmacValue('sha512', m, k); },
      mode: { CBC: { name: 'CBC' }, ECB: { name: 'ECB' } },
      pad: { Pkcs7: { name: 'Pkcs7' }, NoPadding: { name: 'NoPadding' } },
      AES: {
        encrypt: function (message, key, cfg) {
          return __aes(false, message, key, cfg);
        },
        decrypt: function (ciphertext, key, cfg) {
          return __aes(true, ciphertext, key, cfg);
        }
      }
    };

    __enc.Hex.parse = function (text) { return __wordArray(String(text)); };
    __enc.Hex.stringify = function (wa) { return __toHex(wa); };
    __enc.Base64.parse = function (text) { return __wordArray(__cieloraBase64ToHex(String(text))); };
    __enc.Base64.stringify = function (wa) { return __cieloraHexToBase64(__toHex(wa)); };
    __enc.Utf8.parse = function (text) { return __wordArray(__cieloraUtf8ToHex(String(text))); };
    __enc.Utf8.stringify = function (wa) { return __cieloraHexToUtf8(__toHex(wa)); };
    __enc.Latin1.parse = __enc.Utf8.parse;
    __enc.Latin1.stringify = __enc.Utf8.stringify;

    CryptoJS.default = CryptoJS;
    return CryptoJS;
  }

  // ---------- Web / Node 常见全局 ----------
  // 插件打包产物按浏览器或 Node 环境写，缺一个全局就整只插件起不来。
  // 这里只补「纯计算」的那几个，桥到 Dart 现有的编解码实现上。
  if (typeof globalThis.TextEncoder === 'undefined') {
    globalThis.TextEncoder = function TextEncoder() {
      this.encoding = 'utf-8';
      this.encode = function (input) {
        var hex = __cieloraUtf8ToHex(input === undefined || input === null ? '' : String(input));
        var bytes = new Uint8Array(hex.length / 2);
        for (var i = 0; i < bytes.length; i++) {
          bytes[i] = parseInt(hex.substr(i * 2, 2), 16);
        }
        return bytes;
      };
    };
  }
  if (typeof globalThis.TextDecoder === 'undefined') {
    globalThis.TextDecoder = function TextDecoder() {
      this.encoding = 'utf-8';
      this.decode = function (input) {
        if (!input) return '';
        var bytes = input instanceof ArrayBuffer ? new Uint8Array(input) : input;
        var hex = '';
        for (var i = 0; i < bytes.length; i++) {
          var part = bytes[i].toString(16);
          hex += part.length === 1 ? '0' + part : part;
        }
        return __cieloraHexToUtf8(hex);
      };
    };
  }
  if (typeof globalThis.atob === 'undefined') {
    globalThis.atob = function (b64) {
      return __cieloraHexToUtf8(__cieloraBase64ToHex(String(b64)));
    };
    globalThis.btoa = function (text) {
      return __cieloraHexToBase64(__cieloraUtf8ToHex(String(text)));
    };
  }

  // ---------- URLSearchParams / URL ----------
  // 不少插件（如「快音」）用 URLSearchParams 拼参、用 new URL(...) 拆地址，
  // 缺这两个全局会直接抛 ReferenceError，整只插件连 search 都跑不起来。
  if (typeof globalThis.URLSearchParams === 'undefined') {
    function URLSearchParams(init) {
      this._list = [];
      if (init === undefined || init === null) return;
      if (typeof init === 'string') {
        var text = init.charAt(0) === '?' ? init.slice(1) : init;
        if (!text) return;
        var chunks = text.split('&');
        for (var i = 0; i < chunks.length; i++) {
          if (!chunks[i]) continue;
          var eq = chunks[i].indexOf('=');
          var rawKey = eq < 0 ? chunks[i] : chunks[i].slice(0, eq);
          var rawValue = eq < 0 ? '' : chunks[i].slice(eq + 1);
          this._list.push([__formDecode(rawKey), __formDecode(rawValue)]);
        }
        return;
      }
      if (Object.prototype.toString.call(init) === '[object Array]') {
        for (var j = 0; j < init.length; j++) {
          if (init[j] && init[j].length === 2) {
            this._list.push([String(init[j][0]), String(init[j][1])]);
          }
        }
        return;
      }
      if (typeof init === 'object') {
        for (var key in init) {
          if (!Object.prototype.hasOwnProperty.call(init, key)) continue;
          var value = init[key];
          if (Object.prototype.toString.call(value) === '[object Array]') {
            for (var k = 0; k < value.length; k++) {
              this._list.push([String(key), String(value[k])]);
            }
          } else {
            this._list.push([String(key), String(value)]);
          }
        }
      }
    }
    URLSearchParams.prototype.append = function (name, value) {
      this._list.push([String(name), String(value)]);
    };
    URLSearchParams.prototype['delete'] = function (name) {
      var key = String(name);
      this._list = this._list.filter(function (pair) { return pair[0] !== key; });
    };
    URLSearchParams.prototype.get = function (name) {
      var key = String(name);
      for (var i = 0; i < this._list.length; i++) {
        if (this._list[i][0] === key) return this._list[i][1];
      }
      return null;
    };
    URLSearchParams.prototype.getAll = function (name) {
      var key = String(name);
      var out = [];
      for (var i = 0; i < this._list.length; i++) {
        if (this._list[i][0] === key) out.push(this._list[i][1]);
      }
      return out;
    };
    URLSearchParams.prototype.has = function (name) {
      return this.get(name) !== null;
    };
    URLSearchParams.prototype.set = function (name, value) {
      var key = String(name);
      var replaced = false;
      var next = [];
      for (var i = 0; i < this._list.length; i++) {
        if (this._list[i][0] === key) {
          if (!replaced) {
            next.push([key, String(value)]);
            replaced = true;
          }
          continue;
        }
        next.push(this._list[i]);
      }
      if (!replaced) next.push([key, String(value)]);
      this._list = next;
    };
    URLSearchParams.prototype.sort = function () {
      this._list.sort(function (a, b) {
        return a[0] < b[0] ? -1 : a[0] > b[0] ? 1 : 0;
      });
    };
    URLSearchParams.prototype.forEach = function (cb, thisArg) {
      for (var i = 0; i < this._list.length; i++) {
        cb.call(thisArg, this._list[i][1], this._list[i][0], this);
      }
    };
    URLSearchParams.prototype.entries = function () {
      return this._list.slice();
    };
    URLSearchParams.prototype.keys = function () {
      return this._list.map(function (pair) { return pair[0]; });
    };
    URLSearchParams.prototype.values = function () {
      return this._list.map(function (pair) { return pair[1]; });
    };
    URLSearchParams.prototype.toString = function () {
      var parts = [];
      for (var i = 0; i < this._list.length; i++) {
        parts.push(
          encodeURIComponent(this._list[i][0]) + '=' + encodeURIComponent(this._list[i][1])
        );
      }
      return parts.join('&');
    };
    Object.defineProperty(URLSearchParams.prototype, 'size', {
      get: function () { return this._list.length; }
    });
    globalThis.URLSearchParams = URLSearchParams;
  }

  if (typeof globalThis.URL === 'undefined') {
    function URL(input, base) {
      var text = String(input === undefined ? '' : input);
      if (base && text.indexOf('://') < 0) {
        var baseText = String(base);
        var schemeEnd = baseText.indexOf('://');
        if (schemeEnd > 0 && text.charAt(0) !== '/') {
          var cut = baseText.lastIndexOf('/');
          text = (cut > schemeEnd + 2 ? baseText.slice(0, cut + 1) : baseText + '/') + text;
        } else if (schemeEnd > 0) {
          text = baseText.slice(0, baseText.indexOf('/', schemeEnd + 3)) + text;
        }
      }
      var match = /^([a-zA-Z][a-zA-Z0-9+.-]*:)?(?:\/\/([^/?#]*))?([^?#]*)(?:\?([^#]*))?(?:#(.*))?$/.exec(text);
      match = match || [];
      this.href = text;
      this.protocol = match[1] || '';
      this.host = match[2] || '';
      var host = this.host;
      var at = host.lastIndexOf('@');
      var hostname = at >= 0 ? host.slice(at + 1) : host;
      this.port = '';
      var colon = hostname.lastIndexOf(':');
      if (colon >= 0 && hostname.indexOf(']') < colon) {
        this.port = hostname.slice(colon + 1);
        hostname = hostname.slice(0, colon);
      }
      this.hostname = hostname;
      this.pathname = match[3] || '';
      this.search = match[4] === undefined ? '' : '?' + match[4];
      this.hash = match[5] === undefined ? '' : '#' + match[5];
      this.origin = this.protocol + (this.host ? '//' + this.host : '');
      var self = this;
      this.searchParams = new globalThis.URLSearchParams(match[4] || '');
      this.toString = function () { return self.href; };
      this.toJSON = function () { return self.href; };
    }
    globalThis.URL = URL;
  } else if (typeof globalThis.URLSearchParams === 'undefined') {
    // 宿主自带的 URL 一定带 searchParams，这里只是防御性兜底。
    globalThis.URLSearchParams = function () {
      this.get = function () { return null; };
      this.getAll = function () { return []; };
      this.has = function () { return false; };
      this.toString = function () { return ''; };
    };
  }


  // 有些插件用浏览器原生的 fetch 而不是 axios。宿主侧的网络能力走同一条
  // cielora.request 桥，这里只把 fetch 的形状对上：OK 就返回带 text/json 的对象。
  if (typeof globalThis.Headers === 'undefined') {
    function Headers(init) {
      this._map = {};
      if (init) {
        if (typeof init.forEach === 'function' && init._map) {
          for (var k in init._map) this._map[k.toLowerCase()] = init._map[k];
        } else if (Object.prototype.toString.call(init) === '[object Array]') {
          for (var i = 0; i < init.length; i++) {
            if (init[i] && init[i].length === 2) this._map[String(init[i][0]).toLowerCase()] = String(init[i][1]);
          }
        } else {
          for (var key in init) {
            if (Object.prototype.hasOwnProperty.call(init, key)) this._map[String(key).toLowerCase()] = String(init[key]);
          }
        }
      }
    }
    Headers.prototype.get = function (name) {
      var v = this._map[String(name).toLowerCase()];
      return v === undefined ? null : v;
    };
    Headers.prototype.has = function (name) {
      return Object.prototype.hasOwnProperty.call(this._map, String(name).toLowerCase());
    };
    Headers.prototype.set = function (name, value) {
      this._map[String(name).toLowerCase()] = String(value);
    };
    Headers.prototype.append = function (name, value) {
      var key = String(name).toLowerCase();
      this._map[key] = this._map[key] ? this._map[key] + ', ' + value : String(value);
    };
    Headers.prototype.forEach = function (cb) {
      for (var k in this._map) cb(this._map[k], k, this);
    };
    Headers.prototype.entries = function () {
      var out = [];
      for (var k in this._map) out.push([k, this._map[k]]);
      return out;
    };
    globalThis.Headers = Headers;
  }

  if (typeof globalThis.fetch === 'undefined') {
    globalThis.fetch = function (input, init) {
      init = init || {};
      var url = typeof input === 'string' ? input : (input && input.url) || String(input);
      var headerMap = {};
      var rawHeaders = init.headers !== undefined && init.headers !== null
        ? init.headers
        : (input && input.headers);
      if (rawHeaders) {
        if (rawHeaders instanceof globalThis.Headers) {
          rawHeaders.forEach(function (value, key) { headerMap[key] = value; });
        } else if (Object.prototype.toString.call(rawHeaders) === '[object Array]') {
          for (var i = 0; i < rawHeaders.length; i++) {
            if (rawHeaders[i] && rawHeaders[i].length === 2) headerMap[String(rawHeaders[i][0])] = String(rawHeaders[i][1]);
          }
        } else {
          for (var key in rawHeaders) {
            if (Object.prototype.hasOwnProperty.call(rawHeaders, key)) headerMap[key] = String(rawHeaders[key]);
          }
        }
      }
      var body = init.body;
      if (body !== null && body !== undefined && typeof body !== 'string') {
        body = JSON.stringify(body);
      }
      return cielora.request({
        url: url,
        method: String(init.method || (input && input.method) || 'GET').toUpperCase(),
        headers: headerMap,
        data: body === undefined ? null : body,
        timeout: init.timeout || 20000,
        responseType: 'text'
      }).then(function (res) {
        var text = res.body === null || res.body === undefined ? '' : String(res.body);
        var status = res.status || 0;
        return {
          ok: status >= 200 && status < 300,
          status: status,
          statusText: res.statusText || '',
          url: url,
          redirected: false,
          type: 'basic',
          headers: new globalThis.Headers(res.headers || {}),
          text: function () { return Promise.resolve(text); },
          json: function () {
            return Promise.resolve().then(function () { return JSON.parse(text); });
          },
          arrayBuffer: function () {
            return Promise.resolve().then(function () {
              var bytes = __cieloraUtf8ToHex(text);
              var buf = new Uint8Array(bytes.length / 2);
              for (var i = 0; i < buf.length; i++) buf[i] = parseInt(bytes.substr(i * 2, 2), 16);
              return buf.buffer;
            });
          },
          clone: function () { return this; }
        };
      });
    };
  }

  // MusicFree 注入的 env：插件用它读版本号、用户变量之类。
  // 缺失字段一律给 undefined，别让插件因为读一个没实现的字段就整只崩。
  if (typeof globalThis.env === 'undefined') {
    var envBase = {
      name: 'Cielora',
      appName: 'Cielora',
      version: '0.5.0',
      appVersion: '0.5.0',
      platform: 'windows',
      os: 'windows',
      isMobile: false,
      getUserVariables: function () { return {}; },
      getDeviceInfo: function () { return { os: 'windows', platform: 'windows' }; }
    };
    try {
      globalThis.env = new Proxy(envBase, {
        get: function (target, key) {
          return key in target ? target[key] : undefined;
        },
        has: function () { return true; }
      });
    } catch (_) {
      globalThis.env = envBase;
    }
  }

  // ---------- require ----------

  // he（HTML 实体库）：插件用它清理标题里的 &amp; &#39; 之类。
  // 只实现编解码本身，够插件拼接口地址和洗标题用。
  function buildHe() {
    var table = {
      amp: '&', lt: '<', gt: '>', quot: '"', apos: "'", nbsp: '\u00a0',
      copy: '\u00a9', reg: '\u00ae', trade: '\u2122', hellip: '\u2026',
      mdash: '\u2014', ndash: '\u2013', lsquo: '\u2018', rsquo: '\u2019',
      ldquo: '\u201c', rdquo: '\u201d', middot: '\u00b7', bull: '\u2022',
      times: '\u00d7', divide: '\u00f7', deg: '\u00b0', plusmn: '\u00b1',
      laquo: '\u00ab', raquo: '\u00bb', sect: '\u00a7', para: '\u00b6'
    };
    var reverse = {};
    for (var k in table) reverse[table[k]] = '&' + k + ';';

    function decode(input) {
      var text = String(input === undefined || input === null ? '' : input);
      return text.replace(/&(#[xX]?[0-9a-fA-F]+|[a-zA-Z][a-zA-Z0-9]*);/g, function (match, body) {
        if (body.charAt(0) === '#') {
          var isHex = body.charAt(1) === 'x' || body.charAt(1) === 'X';
          var code = isHex ? parseInt(body.slice(2), 16) : parseInt(body.slice(1), 10);
          if (isNaN(code) || code < 0) return match;
          try {
            return String.fromCodePoint ? String.fromCodePoint(code) : String.fromCharCode(code);
          } catch (_) {
            return match;
          }
        }
        return Object.prototype.hasOwnProperty.call(table, body) ? table[body] : match;
      });
    }

    function encode(input) {
      var text = String(input === undefined || input === null ? '' : input);
      return text.replace(/[&<>"']/g, function (ch) {
        return reverse[ch] || ch;
      });
    }

    return {
      decode: decode,
      encode: encode,
      escape: encode,
      unescape: decode,
      decodeStrict: decode,
      encodeStrict: encode,
      version: '1.2.0'
    };
  }

  var factories = {
    'axios': function () { return makeAxios({}); },
    'qs': function () { return { stringify: qsStringify, parse: qsParse, stringify_: qsStringify }; },
    'crypto-js': function () { return buildCryptoJs(); },
    'crypto': function () { return buildCryptoJs(); },
    'he': function () { return buildHe(); }
  };
  var cache = {};
  globalThis.__cieloraRequire = function (name) {
    var key = String(name).replace(/^node:/, '');
    if (cache[key]) return cache[key];
    var f = factories[key];
    if (!f) {
      throw new Error('Cielora 暂不支持依赖 "' + name + '"，该音源需要等运行时补齐后再试');
    }
    var mod = f();
    cache[key] = mod;
    return mod;
  };
  globalThis.require = globalThis.__cieloraRequire;

  // 调试/探针用：跑一段 async 函数体（可含 await），结果放进 __probeValue。
  // 宿主按 __probeDone 轮询取值，避免在顶层 evaluate 里写 await。
  globalThis.__probeDone = false;
  globalThis.__probeValue = '';
  globalThis.__probeRun = function (body) {
    globalThis.__probeDone = false;
    globalThis.__probeValue = '';
    var finish = function (v) {
      try {
        globalThis.__probeValue = typeof v === 'string' ? v : JSON.stringify(v);
      } catch (e) {
        globalThis.__probeValue = 'ERR 结果无法序列化: ' + __errText(e);
      }
      globalThis.__probeDone = true;
    };
    try {
      var fn = new Function('return (async function () {' + body + '\n})()');
      Promise.resolve(fn()).then(finish, function (e) {
        finish('ERR ' + __errText(e));
      });
    } catch (e) {
      finish('ERR ' + __errText(e));
    }
    return 0;
  };

  globalThis.__pluginExports = null;

  function __errText(e) {
    if (e === null || e === undefined) return '未知错误（音源未给出原因）';
    if (typeof e === 'string') return e;
    var msg;
    try {
      msg = e.message ? String(e.message) : String(e);
    } catch (_) {
      msg = '未知错误';
    }
    var stack = '';
    try { stack = e.stack ? String(e.stack) : ''; } catch (_) { stack = ''; }
    if (!msg && !stack) msg = '未知错误';
    return stack && stack.indexOf(msg) < 0 ? msg + '\n' + stack : (msg || stack);
  }

  globalThis.__cieloraInvoke = function (token, method, args) {
    function done(ok, payload) {
      var body;
      try {
        body = JSON.stringify({ token: token, ok: ok, data: ok ? payload : null, error: ok ? null : String(payload) });
      } catch (e) {
        body = JSON.stringify({ token: token, ok: false, data: null, error: '插件返回值无法序列化为 JSON: ' + String(e) });
      }
      sendMessage('__cielora_done', body);
    }
    try {
      var exp = globalThis.__pluginExports || {};
      var fn = exp[method];
      if (typeof fn !== 'function') throw new Error('音源未实现方法: ' + method);
      var ret = fn.apply(exp, args || []);
      Promise.resolve(ret).then(function (v) {
        done(true, v === undefined ? null : v);
      }, function (e) {
        done(false, __errText(e));
      });
    } catch (e) {
      done(false, __errText(e));
    }
  };
})();
''';
