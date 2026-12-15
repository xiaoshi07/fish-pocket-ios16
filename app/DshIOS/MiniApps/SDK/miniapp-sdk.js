// The Mini App SDK: `window.fishpocket`, put into every page of an app before its own scripts
// (MiniAppServer.inject). Calls go to the app through the `fishpocket` message handler, which
// answers only the page's main frame at its own `fishapp://<id>` (MiniAppBridge.swift). Arguments
// and answers cross as JSON text, so a value comes back exactly as it was stored.
//
// The methods and the versions they came in are listed in engine/skills/mini-apps/sdk.json. Within
// a major version this file only ever gains methods: apps the user made rely on every one of them.
(function () {
  'use strict';
  if (window.fishpocket) return;
  var boot = window.__fishpocketBoot || {};
  try { delete window.__fishpocketBoot; } catch (e) { /* not configurable */ }
  var handler = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.fishpocket;
  var methods = boot.methods || {};

  function FishPocketError(code, message) {
    var error = new Error(message || code);
    error.name = 'FishPocketError';
    error.code = code;
    Object.setPrototypeOf(error, FishPocketError.prototype);
    return error;
  }
  FishPocketError.prototype = Object.create(Error.prototype, {
    constructor: { value: FishPocketError, writable: true, configurable: true },
    name: { value: 'FishPocketError', writable: true, configurable: true },
  });

  function call(method, args) {
    if (!handler) return Promise.reject(FishPocketError('unavailable', 'fishpocket.' + method + ' only works inside Fish Pocket'));
    var payload;
    try {
      payload = JSON.stringify(args === undefined ? null : args);
    } catch (e) {
      return Promise.reject(FishPocketError('invalid-argument', String((e && e.message) || e)));
    }
    return handler.postMessage({ method: method, args: payload }).then(function (reply) {
      var answer = typeof reply === 'string' ? JSON.parse(reply) : reply;
      if (answer && answer.error) throw FishPocketError(answer.error.code || 'failed', answer.error.message);
      return answer ? answer.value : undefined;
    }, function (e) {
      throw FishPocketError('failed', String((e && e.message) || e));
    });
  }

  // Events the app pushes in (`MiniAppBridge.emit`): storage changes, an agent's progress.
  var listeners = {};
  function listen(event, fn) {
    if (typeof fn !== 'function') throw new TypeError('a listener must be a function');
    (listeners[event] = listeners[event] || []).push(fn);
    return function () {
      var list = listeners[event];
      var index = list ? list.indexOf(fn) : -1;
      if (index >= 0) list.splice(index, 1);
    };
  }
  Object.defineProperty(window, '__fishpocketEmit', {
    value: function (event, data) {
      (listeners[event] || []).slice().forEach(function (fn) {
        try { fn(data); } catch (e) { setTimeout(function () { throw e; }); }
      });
    },
  });

  function key(name) {
    if (typeof name !== 'string' || name === '') throw FishPocketError('invalid-argument', 'a key must be a non-empty string');
    return name;
  }

  // Seconds since 1970 from a Date, a timestamp in milliseconds, or a date string.
  function seconds(value, what) {
    var time = value instanceof Date ? value.getTime() : typeof value === 'number' ? value : typeof value === 'string' ? Date.parse(value) : NaN;
    if (!isFinite(time)) throw FishPocketError('invalid-argument', what + ' must be a Date, a timestamp in milliseconds or a date string');
    return time / 1000;
  }

  function rejecting(fn) {
    return function () {
      try { return fn.apply(null, arguments); } catch (e) { return Promise.reject(e); }
    };
  }

  // What `photos.save` takes, as a Blob: a Blob or File, a canvas, or a URL (`data:`, `blob:`, a
  // file of the app, or the network).
  function blobOf(source) {
    if (source instanceof Blob) return Promise.resolve(source);
    if (typeof HTMLCanvasElement !== 'undefined' && source instanceof HTMLCanvasElement) {
      return new Promise(function (resolve, reject) {
        source.toBlob(function (blob) { blob ? resolve(blob) : reject(FishPocketError('invalid-argument', 'the canvas has nothing to save')); }, 'image/png');
      });
    }
    if (typeof source === 'string' && source) {
      return fetch(source).then(function (response) {
        if (!response.ok) throw FishPocketError('invalid-argument', 'could not read ' + source + ' (' + response.status + ')');
        return response.blob();
      }, function (e) {
        throw FishPocketError('invalid-argument', 'could not read ' + source + ': ' + String((e && e.message) || e));
      });
    }
    return Promise.reject(FishPocketError('invalid-argument', 'save takes a Blob, a File, a canvas or a URL'));
  }

  function base64Of(blob) {
    return new Promise(function (resolve, reject) {
      var reader = new FileReader();
      reader.onload = function () { resolve(String(reader.result).replace(/^data:[^,]*,/, '')); };
      reader.onerror = function () { reject(FishPocketError('failed', 'could not read the file')); };
      reader.readAsDataURL(blob);
    });
  }

  // `images` for `agent.run` and `agent.start` (SDK 1.1): what `blobOf` takes, as `[{data, type}]`.
  var MAX_IMAGES = 4;
  function imagesOf(images) {
    if (images === undefined || images === null) return Promise.resolve([]);
    if (!Array.isArray(images)) images = [images];
    if (images.length > MAX_IMAGES) return Promise.reject(FishPocketError('invalid-argument', 'at most ' + MAX_IMAGES + ' images'));
    return Promise.all(images.map(function (source) {
      return blobOf(source).then(function (blob) {
        return base64Of(blob).then(function (data) { return { data: data, type: blob.type || '' }; });
      });
    }));
  }

  // `model` and `effort` for `agent.run` and `agent.start` (SDK 1.1): as `agent.models()` lists them.
  function modelOf(options) {
    var pick = {};
    ['model', 'effort'].forEach(function (name) {
      var value = options[name];
      if (value === undefined || value === null) return;
      if (typeof value !== 'string' || !value.trim()) throw FishPocketError('invalid-argument', name + ' must be a non-empty string, as agent.models() lists it');
      pick[name] = value.trim();
    });
    return pick;
  }
  function withModel(args, pick) {
    if (pick.model) args.model = pick.model;
    if (pick.effort) args.effort = pick.effort;
    return args;
  }

  // Bytes as base64 and back, for `net.fetch`: a body crosses to the app as text.
  function base64OfBytes(buffer) {
    var bytes = new Uint8Array(buffer);
    var text = '';
    for (var i = 0; i < bytes.length; i += 0x8000) text += String.fromCharCode.apply(null, bytes.subarray(i, i + 0x8000));
    return btoa(text);
  }
  function bytesOf(base64) {
    var text = atob(base64 || '');
    var bytes = new Uint8Array(text.length);
    for (var i = 0; i < text.length; i++) bytes[i] = text.charCodeAt(i);
    return bytes;
  }
  function abortError(signal) {
    if (signal && signal.reason !== undefined) return signal.reason;
    return typeof DOMException === 'function' ? new DOMException('The request was aborted.', 'AbortError') : FishPocketError('aborted', 'The request was aborted.');
  }

  // `net.fetch` (SDK 1.2): what `fetch` takes, sent by Fish Pocket, so no cross-origin rules apply.
  // The request goes out as given; the answer is a standard Response.
  function netFetch(input, init) {
    init = init || {};
    var request = typeof Request === 'function' && input instanceof Request ? input : null;
    var address;
    try {
      address = new URL(request ? request.url : String(input)).href;
    } catch (e) {
      throw FishPocketError('invalid-argument', 'fetch takes a full http or https address, not ' + String(input));
    }
    var method = String(init.method || (request && request.method) || 'GET').toUpperCase();
    var headers = new Headers(init.headers || (request && request.headers) || undefined);
    var signal = init.signal || (request && request.signal) || null;
    if (signal && signal.aborted) return Promise.reject(abortError(signal));
    var source = init.body !== undefined ? init.body : request && method !== 'GET' && method !== 'HEAD' ? request : null;
    if (source != null && (method === 'GET' || method === 'HEAD')) throw new TypeError(method + ' requests cannot have a body');
    // A Response reads every kind of body fetch takes (text, Blob, FormData, URLSearchParams,
    // ArrayBuffer, typed arrays, a stream) and names its type, as fetch would send it.
    var body = source == null ? null : source === request ? request.clone() : new Response(source);
    if (body) {
      var type = body.headers.get('content-type');
      if (type && !headers.has('content-type')) headers.set('content-type', type);
    }
    var read = body ? body.arrayBuffer().then(base64OfBytes) : Promise.resolve(null);
    var sent = read.then(function (encoded) {
      var fields = {};
      headers.forEach(function (value, name) { fields[name] = value; });
      var args = { url: address, method: method, headers: fields };
      if (encoded !== null) args.body = encoded;
      return call('net.fetch', args);
    }).then(function (reply) {
      var empty = method === 'HEAD' || [101, 103, 204, 205, 304].indexOf(reply.status) >= 0;
      var response = new Response(empty ? null : bytesOf(reply.body), { status: reply.status, statusText: reply.statusText || '', headers: reply.headers || {} });
      Object.defineProperty(response, 'url', { value: reply.url, enumerable: true });
      Object.defineProperty(response, 'redirected', { value: !!reply.redirected, enumerable: true });
      return response;
    });
    if (!signal) return sent;
    // Aborting rejects at once; the request itself may still reach the server.
    return new Promise(function (resolve, reject) {
      function aborted() { reject(abortError(signal)); }
      signal.addEventListener('abort', aborted, { once: true });
      sent.then(function (response) {
        signal.removeEventListener('abort', aborted);
        resolve(response);
      }, function (error) {
        signal.removeEventListener('abort', aborted);
        reject(error);
      });
    });
  }

  var requests = 0;
  function requestId() { return Date.now().toString(36) + '-' + (++requests).toString(36) + '-' + Math.random().toString(36).slice(2, 8); }

  var fishpocket = {
    version: boot.version || '1.0',
    FishPocketError: FishPocketError,
    canUse: function (name) {
      var method = methods[String(name)];
      return !!(method && method.available);
    },
    storage: {
      get: rejecting(function (name) { return call('storage.get', { key: key(name) }); }),
      set: rejecting(function (name, value) {
        if (value === undefined) throw FishPocketError('invalid-argument', 'a value must not be undefined; use storage.remove');
        var json;
        try { json = JSON.stringify(value); } catch (e) { throw FishPocketError('invalid-argument', String((e && e.message) || e)); }
        if (json === undefined) throw FishPocketError('invalid-argument', 'a value must be something JSON can hold');
        return call('storage.set', { key: key(name), json: json }).then(function () {});
      }),
      remove: rejecting(function (name) { return call('storage.remove', { key: key(name) }).then(function () {}); }),
      keys: function () { return call('storage.keys', {}); },
      // A key changed outside this page (the agent, git, another window): `{key, value}`, value null
      // when it was removed. This page's own writes are not echoed back.
      onChange: function (fn) { return listen('storage.change', fn); },
    },
    agent: {
      // Send a message to the agent and wait for its answer: `{session, reply}`. With `session`,
      // the message continues one of this app's sessions. `onProgress(text)` gets the answer so far.
      // `images` (SDK 1.1): up to 4 pictures sent with the message, each what `photos.save` takes.
      // `model`, `effort` (SDK 1.1): the model and thinking level for this conversation, as
      // `agent.models()` lists them; without them it runs on the user's default.
      run: rejecting(function (prompt, options) {
        options = options || {};
        if (typeof prompt !== 'string' || !prompt.trim()) throw FishPocketError('invalid-argument', 'a prompt must be a non-empty string');
        var pick = modelOf(options);
        var id = requestId();
        return imagesOf(options.images).then(function (images) {
          var stop = typeof options.onProgress === 'function'
            ? listen('agent.progress', function (data) { if (data && data.request === id) options.onProgress(data.text, data.session); })
            : null;
          return call('agent.run', withModel({ prompt: prompt, session: options.session || null, images: images, request: id, progress: !!stop }, pick)).then(function (value) {
            if (stop) stop();
            return value;
          }, function (error) {
            if (stop) stop();
            throw error;
          });
        });
      }),
      // Send a message and return once the agent has it: `{session}`. The agent goes on working
      // after the page closes; what it should keep, it writes into this app's data.
      start: rejecting(function (prompt, options) {
        options = options || {};
        if (typeof prompt !== 'string' || !prompt.trim()) throw FishPocketError('invalid-argument', 'a prompt must be a non-empty string');
        var pick = modelOf(options);
        return imagesOf(options.images).then(function (images) {
          return call('agent.start', withModel({ prompt: prompt, session: options.session || null, images: images }, pick));
        });
      }),
      // The answer in one of this app's sessions: `{session, reply}`, waiting while its turn goes on
      // (SDK 1.1). A page that closed during `run` or after `start` gets the answer here when it opens again.
      reply: rejecting(function (session, options) {
        options = options || {};
        if (typeof session !== 'string' || !session) throw FishPocketError('invalid-argument', 'reply needs a session id');
        var id = requestId();
        var stop = typeof options.onProgress === 'function'
          ? listen('agent.progress', function (data) { if (data && data.request === id) options.onProgress(data.text, data.session); })
          : null;
        return call('agent.reply', { session: session, request: id, progress: !!stop }).then(function (value) {
          if (stop) stop();
          return value;
        }, function (error) {
          if (stop) stop();
          throw error;
        });
      }),
      // The models the user's connections offer (SDK 1.1): `{default: {model, effort}, models:
      // [{model, name, provider, efforts: [{id, name}], defaultEffort}]}`, `model` being
      // `provider/model`, what `agent.run` and `agent.start` take.
      models: function () { return call('agent.models', {}); },
      // This app's sessions, newest first: `[{session, title, updatedAt, running}]`.
      sessions: function () { return call('agent.sessions', {}); },
      // Close the app and show one of its sessions.
      open: rejecting(function (session) {
        if (typeof session !== 'string' || !session) throw FishPocketError('invalid-argument', 'open needs a session id');
        return call('agent.open', { session: session }).then(function () {});
      }),
    },
    location: {
      // `{latitude, longitude, accuracy, altitude, timestamp}`. Needs `permissions.location` in app.json.
      getCurrent: function (options) {
        var precise = options && (options.accuracy === 'precise' || options.enableHighAccuracy === true);
        return call('location.getCurrent', { accuracy: precise ? 'precise' : 'approximate' });
      },
      // The place at a point: `{name, subLocality, locality, administrativeArea, country, …}`,
      // in the phone's language, or null when nothing is known there. No permission.
      reverse: rejecting(function (place) {
        if (!place || typeof place.latitude !== 'number' || typeof place.longitude !== 'number') {
          throw FishPocketError('invalid-argument', 'reverse needs {latitude, longitude} as numbers');
        }
        return call('location.reverse', { latitude: place.latitude, longitude: place.longitude });
      }),
    },
    calendar: {
      // Events between two times: `[{id, title, start, end, allDay, calendar, location, notes}]`.
      // Needs `permissions.calendar` in app.json.
      getEvents: rejecting(function (range) {
        range = range || {};
        return call('calendar.getEvents', { from: seconds(range.from, 'from'), to: seconds(range.to, 'to') });
      }),
      // The system's event editor, filled in; the user adds it or cancels. `{id}`, or null when cancelled.
      addEvent: rejecting(function (event) {
        event = event || {};
        if (typeof event.title !== 'string' || !event.title.trim()) throw FishPocketError('invalid-argument', 'an event needs a title');
        var args = { title: event.title, start: seconds(event.start, 'start') };
        if (event.end != null) args.end = seconds(event.end, 'end');
        if (event.allDay != null) args.allDay = !!event.allDay;
        if (typeof event.location === 'string') args.location = event.location;
        if (typeof event.notes === 'string') args.notes = event.notes;
        return call('calendar.addEvent', args);
      }),
    },
    camera: {
      // The app's scanner over the page: `{text, format}`, or null when the user closes it.
      scanCode: function () { return call('camera.scanCode', {}); },
    },
    photos: {
      // Save a picture or a video into the user's photo library: a Blob or File, a canvas, or a
      // URL. `{saved: true}`. Needs `permissions.photos` in app.json.
      save: function (source) {
        return blobOf(source).then(function (blob) {
          return base64Of(blob).then(function (data) { return call('photos.save', { data: data, type: blob.type || '' }); });
        });
      },
    },
    vibrate: {
      // A tap felt in the hand: 'light', 'medium' (the default) or 'heavy'.
      short: function (style) { return call('vibrate.short', { style: typeof style === 'string' ? style : 'medium' }).then(function () {}); },
      // The phone's long buzz, under half a second.
      long: function () { return call('vibrate.long', {}).then(function () {}); },
    },
    screen: {
      // Keep the screen on while the app is open (true), or let it sleep again (false).
      keepOn: function (on) { return call('screen.keepOn', { on: on !== false }).then(function () {}); },
    },
    // The user's music (SDK 1.1). Needs `permissions.music` in app.json. Playing goes through the
    // Music app: it keeps playing after the page closes. `artwork` is a cover size in pixels
    // (default 300, 0 for none).
    music: {
      // Songs, albums, artists or playlists in the user's own library: `{items, total, truncated}`.
      search: rejecting(function (query, options) {
        options = options || {};
        if (typeof query !== 'string' || !query.trim()) throw FishPocketError('invalid-argument', 'search needs the text to look for');
        return call('music.search', { query: query, kind: options.kind || 'song', limit: options.limit, artwork: options.artwork });
      }),
      // The library's playlists.
      playlists: function (options) { return call('music.playlists', { artwork: (options || {}).artwork }); },
      // `{state, item}`: what the Music app is playing, item null when nothing.
      nowPlaying: function (options) { return call('music.nowPlaying', { artwork: (options || {}).artwork }); },
      // Play library ids from `search` or `playlists`: `{songs: [id…]}`, `{album: id}`,
      // `{artist: id}` or `{playlist: id}`, with `shuffle` true or false.
      play: rejecting(function (what) {
        what = what || {};
        var args = {};
        ['songs', 'album', 'artist', 'playlist', 'shuffle'].forEach(function (name) { if (what[name] != null) args[name] = what[name]; });
        if (args.songs != null && !Array.isArray(args.songs)) args.songs = [args.songs];
        return call('music.play', args);
      }),
      // 'pause', 'resume', 'next' or 'previous' ('previous' goes back to the song's start
      // a few seconds in, or on the first song, as the Music app's button does).
      control: rejecting(function (action) {
        if (['pause', 'resume', 'next', 'previous'].indexOf(action) < 0) throw FishPocketError('invalid-argument', "the action is 'pause', 'resume', 'next' or 'previous'");
        return call('music.control', { action: action });
      }),
      // The Music app's player changed: `{state}`. Call nowPlaying for the song.
      onChange: function (fn) { return listen('music.change', fn); },
      // `{canPlay, canSubscribe, cloudLibrary}`: what the user's Apple Music subscription allows.
      subscription: function () { return call('music.subscription', {}); },
      // Apple Music's own subscription offer: `{canPlay}` once the user closes it.
      subscribe: function () { return call('music.subscribe', {}); },
      // The Apple Music catalogue. Searching it needs no subscription; playing does
      // (`no-subscription`: offer `subscribe`, or play the 30-second `preview` in an <audio>).
      catalog: {
        // `{songs, albums, artists, playlists}`, the types asked for (default songs).
        search: rejecting(function (query, options) {
          options = options || {};
          if (typeof query !== 'string' || !query.trim()) throw FishPocketError('invalid-argument', 'catalog.search needs the text to look for');
          return call('music.catalog.search', { query: query, types: options.types, limit: options.limit, artwork: options.artwork });
        }),
        // The storefront's most-played charts: `{songs: [{title, items}], …}`.
        charts: function (options) {
          options = options || {};
          return call('music.catalog.charts', { types: options.types, limit: options.limit, artwork: options.artwork });
        },
        // Play catalogue ids: `{songs: [id…]}`, `{album: id}` or `{playlist: id}`, with `shuffle`.
        // `start`: the id in `songs` to begin with; the rest stay in the queue around it.
        play: rejecting(function (what) {
          what = what || {};
          var args = {};
          ['songs', 'album', 'playlist', 'shuffle', 'start'].forEach(function (name) { if (what[name] != null) args[name] = what[name]; });
          if (args.songs != null && !Array.isArray(args.songs)) args.songs = [args.songs];
          return call('music.catalog.play', args);
        }),
      },
    },
    // Apple Weather at a point (SDK 1.1); no permission. Show `attribution` with the data.
    weather: {
      current: rejecting(function (place) { return call('weather.current', point(place)); }),
      hourly: rejecting(function (place, options) {
        var args = point(place);
        if (options && options.hours != null) args.hours = options.hours;
        return call('weather.hourly', args);
      }),
      daily: rejecting(function (place, options) {
        var args = point(place);
        if (options && options.days != null) args.days = options.days;
        return call('weather.daily', args);
      }),
    },
    // The app's background script (SDK 1.1): `"background": "background.js"` in app.json, which
    // runs with the page closed, as long as Fish Pocket runs. Needs `permissions.background`.
    // Each returns `{running, since, error}`.
    background: {
      // Ask the user (once, on the app's card) and start it; running already is fine.
      start: function () { return call('background.start', {}); },
      // Stop it, from the page or from the script itself.
      stop: function () { return call('background.stop', {}); },
      status: function () { return call('background.status', {}); },
    },
    // Requests sent by Fish Pocket instead of the page (SDK 1.2), so an API that does not allow
    // cross-origin requests still answers. No permission.
    net: {
      // What `fetch` takes and gives: `fishpocket.net.fetch(url, {method, headers, body})` → Response.
      fetch: rejecting(netFetch),
    },
  };

  // `{latitude, longitude}`, as location.getCurrent gives it.
  function point(place) {
    if (!place || typeof place.latitude !== 'number' || typeof place.longitude !== 'number') {
      throw FishPocketError('invalid-argument', 'weather needs {latitude, longitude} as numbers');
    }
    return { latitude: place.latitude, longitude: place.longitude };
  }

  // The web's own way to ask for the position goes through the same card as location.getCurrent.
  // Marked as the web's (`web`), so an app imported from a file, restricted to what a page in
  // Safari has, still gets it.
  if (boot.geolocation && navigator.geolocation) {
    var watches = 0;
    var geolocation = {
      getCurrentPosition: function (success, failure, options) {
        call('location.getCurrent', { accuracy: options && options.enableHighAccuracy ? 'precise' : 'approximate', web: true }).then(function (p) {
          success({
            coords: { latitude: p.latitude, longitude: p.longitude, accuracy: p.accuracy, altitude: p.altitude == null ? null : p.altitude, altitudeAccuracy: null, heading: null, speed: null },
            timestamp: p.timestamp,
          });
        }, function (error) {
          if (typeof failure !== 'function') return;
          var denied = error && (error.code === 'denied' || error.code === 'not-declared' || error.code === 'unavailable' || error.code === 'restricted');
          failure({ code: denied ? 1 : 2, message: String((error && error.message) || error), PERMISSION_DENIED: 1, POSITION_UNAVAILABLE: 2, TIMEOUT: 3 });
        });
      },
      // One reading, not a stream: Mini Apps do not follow the position.
      watchPosition: function (success, failure, options) {
        geolocation.getCurrentPosition(success, failure, options);
        return ++watches;
      },
      clearWatch: function () {},
    };
    try { Object.defineProperty(navigator, 'geolocation', { value: geolocation, configurable: false }); } catch (e) { /* left as WebKit made it */ }
  }

  Object.freeze(fishpocket.storage);
  Object.freeze(fishpocket.agent);
  Object.freeze(fishpocket.location);
  Object.freeze(fishpocket.calendar);
  Object.freeze(fishpocket.camera);
  Object.freeze(fishpocket.photos);
  Object.freeze(fishpocket.vibrate);
  Object.freeze(fishpocket.screen);
  Object.freeze(fishpocket.music.catalog);
  Object.freeze(fishpocket.music);
  Object.freeze(fishpocket.weather);
  Object.freeze(fishpocket.background);
  Object.freeze(fishpocket.net);
  Object.defineProperty(window, 'fishpocket', { value: Object.freeze(fishpocket), enumerable: true });
})();
