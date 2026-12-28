/// 洛雪（LX Music）自定义源的宿主垫片。
///
/// LX 自定义源不是模块，而是一段「注册处理器 + 上报能力」的脚本：
///
/// ```js
/// const { EVENT_NAMES, request, on, send } = globalThis.lx
/// on(EVENT_NAMES.request, ({ source, action, info }) => { ... })
/// send(EVENT_NAMES.inited, { sources: { kw: { name, type, actions, qualitys } } })
/// ```
///
/// 所以在 LX 模式下不能走 MusicFree 的 CommonJS 包装，而是先把 `globalThis.lx`
/// 铺好，再原样执行脚本；脚本调用 `send(inited, ...)` 时报上来的能力清单会被
/// 宿主读走（`__lxInitedJson`），之后每次取址都走 `__cieloraLxInvoke`。
///
/// 只实现官方文档列出的宿主 API：`EVENT_NAMES / on / send / request / utils`，
/// 外加 `version / env / currentScriptInfo`。没有实现的（RSA）直接抛错，
/// 让脚本自己报出来，不静默返回错数据。
library;

const String kJsLxShim = r'''
(function () {
  var handlers = {};
  var EVENT_NAMES = { request: 'request', inited: 'inited', updateAlert: 'updateAlert' };

  function makeBuf(hex) {
    return {
      __hex: hex,
      byteLength: Math.floor(hex.length / 2),
      length: Math.floor(hex.length / 2),
      toString: function (enc) {
        if (enc === 'base64') return __cieloraHexToBase64(hex);
        if (enc === 'hex') return hex;
        return __cieloraHexToUtf8(hex);
      },
      toJSON: function () { return this.toString('base64'); }
    };
  }

  function hexOf(value) {
    if (value && typeof value === 'object' && value.__hex) return value.__hex;
    if (value === null || value === undefined) return '';
    return __cieloraUtf8ToHex(String(value));
  }

  var buffer = {
    from: function (input, encoding) {
      if (typeof input === 'string') {
        return makeBuf(encoding === 'base64' ? __cieloraBase64ToHex(input) : __cieloraUtf8ToHex(input));
      }
      if (Array.isArray(input)) {
        var hex = '';
        for (var i = 0; i < input.length; i++) {
          var b = input[i] & 255;
          hex += ('0' + b.toString(16)).slice(-2);
        }
        return makeBuf(hex);
      }
      return makeBuf(hexOf(input));
    },
    bufToString: function (buf, encoding) {
      var hex = buf && buf.__hex ? buf.__hex : '';
      if (encoding === 'base64') return __cieloraHexToBase64(hex);
      return __cieloraHexToUtf8(hex);
    }
  };

  var crypto = {
    md5: function (input) {
      return __cieloraDigest('md5', hexOf(input), true);
    },
    randomBytes: function (size) {
      var n = size || 16;
      var hex = '';
      for (var i = 0; i < n; i++) {
        var b = Math.floor(Math.random() * 256);
        hex += ('0' + b.toString(16)).slice(-2);
      }
      return makeBuf(hex);
    },
    aesEncrypt: function (bufferValue, mode, key, iv) {
      var modeName = mode || 'aes-128-cbc';
      return makeBuf(__cieloraAes(modeName, hexOf(key), hexOf(iv), hexOf(bufferValue), 0));
    },
    rsaEncrypt: function () {
      throw new Error('这个宿主还没有实现 RSA 加密，这个音源暂时用不了');
    }
  };

  // lx.request(url, options, callback)：回调风格，host 侧走同一条 HTTP 通道。
  function lxRequest(url, options, callback) {
    var opts = options || {};
    var headers = opts.headers || {};
    var data = opts.body;
    if (opts.form && typeof opts.form === 'object') {
      var pairs = [];
      for (var k in opts.form) {
        if (!Object.prototype.hasOwnProperty.call(opts.form, k)) continue;
        pairs.push(encodeURIComponent(k) + '=' + encodeURIComponent(opts.form[k]));
      }
      data = pairs.join('&');
      headers = Object.assign({ 'Content-Type': 'application/x-www-form-urlencoded' }, headers);
    }
    var promise = cielora.request({
      url: url,
      method: (opts.method || 'get').toUpperCase(),
      headers: headers,
      data: data || '',
      timeout: opts.timeout || 20000
    });
    return promise.then(function (resp) {
      var out = {
        statusCode: resp && resp.status ? resp.status : 0,
        headers: (resp && resp.headers) || {},
        body: resp && resp.body != null ? resp.body : ''
      };
      if (typeof callback === 'function') callback(null, out);
      return out;
    }, function (err) {
      if (typeof callback === 'function') {
        callback(err, null);
        return null;
      }
      throw err;
    });
  }

  globalThis.__lxInitedJson = null;

  var lx = {
    EVENT_NAMES: EVENT_NAMES,
    version: '1.0.0',
    env: 'desktop',
    currentScriptInfo: globalThis.__cieloraLxInfo || null,
    on: function (name, handler) {
      if (typeof handler === 'function') handlers[name] = handler;
      return handler;
    },
    send: function (name, data) {
      if (name === EVENT_NAMES.inited) {
        var json;
        try { json = JSON.stringify(data || {}); } catch (e) { json = '{}'; }
        globalThis.__lxInitedJson = json;
        try { sendMessage('__cielora_lx_inited', json); } catch (e) { /* 上报失败由宿主超时兜底 */ }
      }
      return true;
    },
    request: lxRequest,
    utils: { buffer: buffer, crypto: crypto }
  };
  globalThis.lx = lx;

  function errText(e) {
    if (e === null || e === undefined) return '音源没有给出原因';
    if (typeof e === 'string') return e;
    var msg = '';
    try { msg = e.message ? String(e.message) : String(e); } catch (_) { msg = '未知错误'; }
    return msg || '未知错误';
  }

  globalThis.__cieloraLxInvoke = function (token, source, action, info) {
    function done(ok, payload) {
      var body;
      try {
        body = JSON.stringify({
          token: token,
          ok: ok,
          data: ok ? payload : null,
          error: ok ? null : String(payload)
        });
      } catch (e) {
        body = JSON.stringify({ token: token, ok: false, data: null, error: '音源返回值无法序列化' });
      }
      sendMessage('__cielora_done', body);
    }
    try {
      var handler = handlers[EVENT_NAMES.request];
      if (typeof handler !== 'function') throw new Error('音源脚本没有注册 request 处理器');
      var ret = handler({ source: source, action: action, info: info || {} });
      Promise.resolve(ret).then(function (value) {
        done(true, value === undefined ? null : value);
      }, function (e) {
        done(false, errText(e));
      });
    } catch (e) {
      done(false, errText(e));
    }
  };
})();
''';
