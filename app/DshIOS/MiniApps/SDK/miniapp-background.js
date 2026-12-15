// What a Mini App's background script has that a page would give it (MiniAppBackground.swift):
// `window`, timers, `console`, `fetch`, and the message handler the SDK (miniapp-sdk.js) talks
// through. Run first in the script's JavaScriptCore context, with `__fishpocketNative`: the app's
// side of each (post, timer, clear, log, fetch, language). The SDK runs next, then the script.
(function (native) {
  'use strict';
  var g = globalThis;
  g.window = g;
  g.self = g;
  g.navigator = { userAgent: 'FishPocket MiniApp background', language: native.language };
  if (typeof g.queueMicrotask !== 'function') g.queueMicrotask = function (fn) { Promise.resolve().then(fn); };

  function reportAsync(value) {
    if (value && typeof value.then === 'function') value.then(null, function (e) { console.error(e); });
  }

  var timers = {};
  var nextTimer = 0;
  function addTimer(fn, ms, repeats, args) {
    if (typeof fn !== 'function') throw new TypeError('a timer takes a function');
    var id = ++nextTimer;
    timers[id] = { fn: fn, args: args, repeats: repeats };
    native.timer(id, Number(ms) || 0, repeats);
    return id;
  }
  g.setTimeout = function (fn, ms) { return addTimer(fn, ms, false, Array.prototype.slice.call(arguments, 2)); };
  g.setInterval = function (fn, ms) { return addTimer(fn, ms, true, Array.prototype.slice.call(arguments, 2)); };
  g.clearTimeout = g.clearInterval = function (id) {
    if (!timers[id]) return;
    delete timers[id];
    native.clear(id);
  };
  g.__fishpocketFire = function (id) {
    var timer = timers[id];
    if (!timer) return;
    if (!timer.repeats) delete timers[id];
    reportAsync(timer.fn.apply(g, timer.args));
  };

  function show(value) {
    if (typeof value === 'string') return value;
    if (value instanceof Error) return value.name + ': ' + value.message + (value.stack ? '\n' + value.stack : '');
    try { return JSON.stringify(value); } catch (e) { return String(value); }
  }
  g.console = {};
  ['log', 'info', 'warn', 'error', 'debug'].forEach(function (level) {
    g.console[level] = function () { native.log(level, Array.prototype.map.call(arguments, show).join(' ')); };
  });

  function Headers(init) {
    var fields = {};
    if (init instanceof Headers) init = init._fields;
    if (init) Object.keys(init).forEach(function (name) { fields[String(name).toLowerCase()] = String(init[name]); });
    this._fields = fields;
  }
  Headers.prototype.get = function (name) {
    var value = this._fields[String(name).toLowerCase()];
    return value === undefined ? null : value;
  };
  Headers.prototype.has = function (name) { return Object.prototype.hasOwnProperty.call(this._fields, String(name).toLowerCase()); };
  Headers.prototype.set = function (name, value) { this._fields[String(name).toLowerCase()] = String(value); };
  Headers.prototype.forEach = function (fn, that) {
    var fields = this._fields;
    Object.keys(fields).forEach(function (name) { fn.call(that, fields[name], name, this); }, this);
  };
  function Response(result) {
    this.status = result.status;
    this.statusText = result.statusText || '';
    this.ok = result.status >= 200 && result.status < 300;
    this.url = result.url;
    this.redirected = !!result.redirected;
    this.headers = new Headers(result.headers);
    this._body = result.body;
  }
  Response.prototype.text = function () { return Promise.resolve(this._body); };
  Response.prototype.json = function () {
    var body = this._body;
    return new Promise(function (resolve) { resolve(JSON.parse(body)); });
  };
  g.Headers = Headers;
  g.Response = Response;

  var fetches = {};
  var nextFetch = 0;
  g.fetch = function (input, init) {
    init = init || {};
    return new Promise(function (resolve, reject) {
      var url = typeof input === 'string' ? input : input && input.url ? String(input.url) : String(input);
      var body = init.body;
      if (body != null && typeof body !== 'string') {
        reject(new TypeError('fetch in a background script sends text: JSON.stringify the body'));
        return;
      }
      var id = ++nextFetch;
      fetches[id] = { resolve: resolve, reject: reject };
      native.fetch(id, url, String(init.method || 'GET').toUpperCase(), JSON.stringify(new Headers(init.headers)._fields), body == null ? null : body);
    });
  };
  g.__fishpocketFetched = function (id, text) {
    var pending = fetches[id];
    if (!pending) return;
    delete fetches[id];
    var result = JSON.parse(text);
    if (result.error) pending.reject(new TypeError(result.error));
    else pending.resolve(new Response(result));
  };

  // The SDK's way out, as a page's message handler: it answers with the reply's JSON text.
  var calls = {};
  var nextCall = 0;
  g.webkit = { messageHandlers: { fishpocket: { postMessage: function (message) {
    return new Promise(function (resolve) {
      var id = ++nextCall;
      calls[id] = resolve;
      native.post(String(message.method), message.args == null ? 'null' : String(message.args), id);
    });
  } } } };
  g.__fishpocketReply = function (id, reply) {
    var resolve = calls[id];
    if (!resolve) return;
    delete calls[id];
    resolve(reply);
  };
  // What the SDK checks a picture against; there are none here.
  if (typeof g.Blob === 'undefined') g.Blob = function Blob() { throw new TypeError('Blob is not available in a background script'); };
})(globalThis.__fishpocketNative);
