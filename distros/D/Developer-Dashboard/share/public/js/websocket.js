// websocket.js - D2WS, the Developer Dashboard WebSocket bridge.
//
// One shared socket per page, however many subscriptions the page
// holds. A page loads this library, calls D2WS.connect once, and
// then subscribes to stream identities (a collector log, the
// all-collectors status stream, a dotted command) with a handler
// per identity. The library owns the connection: it derives the
// socket scheme from the page's own protocol, reconnects on its
// own when the socket drops, and re-subscribes every live
// subscription on the new socket.
//
//   D2WS.connect({ port: 7531 });
//   D2WS.subscribe('ws:collectors', function (frame) { ... });
//   D2WS.subscribe('ws:collector:build', function (frame) { ... });
//   D2WS.unsubscribe('ws:collector:build');
//   D2WS.resubscribe('ws:collector:build');
//   D2WS.onstate(function (state) { ... });
//   D2WS.send('ws:cmd@d2.ws.echo', 'ping');
//
// A state handler registered with onstate after the connection
// already has a state is told the current state immediately, so
// a late subscriber is never left guessing; a handler registered
// before the first state fires hears the states as they come.
// D2WS.send reports its outcome in its return value: true when
// the frame went on the wire, false when the socket was not open
// and nothing was sent. A failed send is never dropped silently
// and never queued for later - the caller decides what to do
// with the false.
//
// Handlers receive one frame object per frame: { raw, json },
// where raw is the frame text and json is the parsed JSON value
// when the frame parses as JSON, otherwise null.
//
// Routing: every frame the server sends on a subscription
// travels in a JSON envelope carrying the subscription's
// identity and its payload, the payload keeping its nature (a
// text line stays a string, a JSON snapshot stays a value). The
// library routes on the envelope identity alone and delivers
// the payload unwrapped, so each handler hears only its own
// subscription. One identity has two spellings: a command
// subscription whose name is the command itself can be written
// in the long form (ws:cmd:<command>:<command>) or the short
// form (ws:cmd@<command>), and the server treats the two as one
// subscription whose frames travel under the short form. The
// library canonicalises that pair the same way wherever an
// identity enters or leaves it, so a page may subscribe with
// either spelling and hear the stream. A refusal travels in an envelope naming the
// identity it answers: it is delivered to that subscription's
// handlers (with the envelope itself as the frame's json, so the
// caller can see which identity was refused) and marks the
// subscription not-live, so a reconnect does not re-send it.
// The one frame that is not an envelope is the connection-level
// protocol error, which answers to no identity and is delivered
// nowhere. The server also sends a liveness envelope under the
// reserved ws:liveness identity when a connection has been
// quiet for 15 seconds; any frame at all resets this library's
// clock, and 45 seconds of silence marks the connection stale
// through onstate until the next frame clears it.
(function (global) {
  'use strict';

  var LIVENESS_IDENTITY = 'ws:liveness';
  var STALE_AFTER_MS = 45000;

  var subscriptions = {};    // identity -> { handlers: [], live: bool }
  var stateHandlers = [];
  var currentState = null;   // the last state fired, for late onstate replay

  // The canonical form of a subscription identity: the long
  // form of a command subscription whose name is the command
  // itself (ws:cmd:<command>:<command>, with any arguments
  // suffix kept) canonicalises to the short form
  // (ws:cmd@<command>), the spelling the server sends that
  // producer's frames under. Every other identity is its own
  // canonical form.
  function canonicalIdentity(identity) {
    if (typeof identity !== 'string') return identity;
    var m = /^ws:cmd:([^:]+):([^?]+)(?:\?([\s\S]*))?$/.exec(identity);
    if (!m || m[1] !== m[2]) return identity;
    return 'ws:cmd@' + m[2] + (m[3] ? '?' + m[3] : '');
  }
  var socket = null;
  var connecting = false;
  var closedByUser = false;
  var reconnectTimer = null;
  var connectOptions = {};
  var hasConnected = false;
  var lastFrameAt = 0;
  var stale = false;
  var staleTimer = null;

  // The stale clock needs an interval timer. A browser window
  // always has one; a harness window may not, so fall back to
  // the ambient global timer when the window lacks its own -
  // and if neither exists the clock simply never starts.
  var setIntervalFn = typeof global.setInterval === 'function'
    ? global.setInterval
    : (typeof setInterval === 'function' ? setInterval : null);
  var clearIntervalFn = typeof global.clearInterval === 'function'
    ? global.clearInterval
    : (typeof clearInterval === 'function' ? clearInterval : null);

  function scheme() {
    return global.location && global.location.protocol === 'https:' ? 'wss:' : 'ws:';
  }

  function endpoint() {
    if (connectOptions.url) return connectOptions.url;
    var host = global.location && global.location.hostname ? global.location.hostname : '127.0.0.1';
    var port = connectOptions.port || 7531;
    return scheme() + '//' + host + ':' + port;
  }

  function deliverState(fn, state) {
    try { fn(state); } catch (err) {
      if (global.console && typeof global.console.error === 'function') {
        global.console.error('D2WS: a connection state handler threw for state ' + state + ':', err);
      }
    }
  }

  function fireState(state) {
    currentState = state;
    stateHandlers.slice().forEach(function (fn) { deliverState(fn, state); });
  }

  function deliver(identity, frame) {
    var sub = subscriptions[identity];
    if (!sub || !sub.live) return;
    sub.handlers.slice().forEach(function (fn) {
      try { fn(frame); } catch (err) {
        if (global.console && typeof global.console.error === 'function') {
          global.console.error('D2WS: a subscription handler threw for ' + identity + ':', err);
        }
      }
    });
  }

  function noteFrame() {
    lastFrameAt = Date.now();
    if (stale) {
      stale = false;
      fireState('open');
    }
  }

  function checkStale() {
    if (!socket || socket.readyState !== 1 || stale || !lastFrameAt) return;
    if (Date.now() - lastFrameAt >= STALE_AFTER_MS) {
      stale = true;
      fireState('stale');
    }
  }

  function deliverRefusal(identity, frame) {
    deliver(identity, frame);
    var sub = subscriptions[identity];
    if (sub) sub.live = false;
  }

  function route(data) {
    var raw = typeof data === 'string' ? data : String(data);
    noteFrame();
    var env = null;
    try { env = JSON.parse(raw); } catch (err) { env = null; }
    if (!env || typeof env !== 'object' || typeof env.identity !== 'string'
        || !Object.prototype.hasOwnProperty.call(env, 'payload')) {
      // Not an envelope: the connection-level protocol error. It
      // answers to no identity, so it is delivered nowhere; it
      // still proved the connection alive (noteFrame above).
      return;
    }
    // The liveness identity carries two payload shapes: the
    // heartbeat (an object payload) is consumed here as a beat
    // and nothing more, while a string payload is an answer to a
    // subscribe attempt on the reserved identity and takes the
    // ordinary path below, refusal handling included.
    if (env.identity === LIVENESS_IDENTITY && typeof env.payload !== 'string') return;
    var identity = canonicalIdentity(env.identity);
    var payload = env.payload;
    if (typeof payload === 'string') {
      if (/^(Subscription|Send) refused:/.test(payload)) {
        deliverRefusal(identity, { raw: payload, json: env });
        return;
      }
      var json = null;
      try { json = JSON.parse(payload); } catch (err) { json = null; }
      deliver(identity, {
        raw: payload,
        json: json && typeof json === 'object' ? json : null
      });
      return;
    }
    deliver(identity, { raw: JSON.stringify(payload), json: payload });
  }

  function sendRaw(text) {
    if (socket && socket.readyState === 1) socket.send(text);
  }

  function openSocket() {
    if (socket || connecting || closedByUser) return;
    connecting = true;
    var ws = new global.WebSocket(endpoint());
    socket = ws;
    ws.onopen = function () {
      connecting = false;
      lastFrameAt = Date.now();
      stale = false;
      if (!staleTimer && setIntervalFn) staleTimer = setIntervalFn(checkStale, 1000);
      fireState(hasConnected ? 'reconnected' : 'open');
      hasConnected = true;
      Object.keys(subscriptions).forEach(function (identity) {
        if (subscriptions[identity].live) ws.send(identity);
      });
    };
    ws.onmessage = function (event) { route(event.data); };
    ws.onclose = function () {
      if (socket === ws) socket = null;
      connecting = false;
      stale = false;
      if (staleTimer) { if (clearIntervalFn) clearIntervalFn(staleTimer); staleTimer = null; }
      if (closedByUser) return;
      fireState('close');
      fireState('reconnecting');
      reconnectTimer = global.setTimeout(openSocket, 1000);
    };
    ws.onerror = function () {
      try { ws.close(); } catch (err) {}
    };
  }

  var D2WS = {
    connect: function (options) {
      connectOptions = options || {};
      closedByUser = false;
      openSocket();
    },
    subscribe: function (identity, handler) {
      identity = canonicalIdentity(identity);
      var sub = subscriptions[identity] || (subscriptions[identity] = { handlers: [], live: false });
      if (handler && sub.handlers.indexOf(handler) < 0) sub.handlers.push(handler);
      if (!sub.live) {
        sub.live = true;
        if (socket && socket.readyState === 1) socket.send(identity);
        else openSocket();
      }
    },
    unsubscribe: function (identity) {
      identity = canonicalIdentity(identity);
      var sub = subscriptions[identity];
      if (!sub || !sub.live) return;
      sub.live = false;
      sendRaw('unsubscribe ' + identity);
    },
    resubscribe: function (identity) {
      identity = canonicalIdentity(identity);
      var sub = subscriptions[identity];
      if (!sub) return;
      if (sub.live) sendRaw('unsubscribe ' + identity);
      sub.live = true;
      if (socket && socket.readyState === 1) socket.send(identity);
      else openSocket();
    },
    send: function (identity, text) {
      if (socket && socket.readyState === 1) {
        socket.send('send ' + canonicalIdentity(identity) + ' ' + text);
        return true;
      }
      return false;
    },
    onstate: function (fn) {
      if (!fn) return;
      if (stateHandlers.indexOf(fn) < 0) stateHandlers.push(fn);
      if (currentState !== null) deliverState(fn, currentState);
    },
    unsubscribeAll: function () {
      Object.keys(subscriptions).forEach(function (identity) { D2WS.unsubscribe(identity); });
    },
    close: function () {
      closedByUser = true;
      currentState = null;
      stale = false;
      if (staleTimer) { if (clearIntervalFn) clearIntervalFn(staleTimer); staleTimer = null; }
      if (reconnectTimer) { global.clearTimeout(reconnectTimer); reconnectTimer = null; }
      if (socket) {
        var ws = socket;
        socket = null;
        try { ws.close(); } catch (err) {}
      }
    }
  };

  global.D2WS = D2WS;
})(typeof window !== 'undefined' ? window : globalThis);
