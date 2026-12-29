// Offline: a loopback-only DNS fixture; capture connection options before any TCP dial.
const { test } = require('node:test');
const assert = require('node:assert/strict');
const udp = require('node:dgram');
const { once } = require('node:events');
const { promisify } = require('node:util');
const http = require('node:http');
const https = require('node:https');

test('Kuma media steering', async t => {
  const dns = udp.createSocket('udp4');
  dns.bind(0, '127.0.0.1');
  await once(dns, 'listening');
  t.after(() => dns.close());
  let answers = ['100.81.32.7'];
  let count = 0;
  dns.on('message', (query, src) => {
    count++;
    const header = Buffer.from(query);
    header.writeUInt16BE(answers ? 0x8180 : 0x8183, 2);
    header.writeUInt16BE(answers?.length || 0, 6);
    const records = (answers || []).map(ip => Buffer.concat([
      Buffer.from('c00c00010001000000010004', 'hex'), Buffer.from(ip.split('.').map(Number))
    ]));
    dns.send(Buffer.concat([header, ...records]), src.port, src.address);
  });
  // Assert the actual resolver destination before redirecting only the test traffic.
  const { Resolver } = require('node:dns');
  const setServers = Resolver.prototype.setServers;
  Resolver.prototype.setServers = function (servers) {
    assert.deepEqual(servers, ['198.18.121.1:1053']);
    return setServers.call(this, [`127.0.0.1:${dns.address().port}`]);
  };
  t.after(() => { Resolver.prototype.setServers = setServers; });
  process.env.KUMA_MEDIA_DNS = '127.0.0.1:53'; // A stale override must not win.
  const capture = mode => {
    const connect = mode.Agent.prototype.createConnection;
    mode.Agent.prototype.createConnection = function (opts, ...args) {
      if (opts.capture) return opts;
      return connect.call(this, opts, ...args);
    };
  };
  capture(http);
  capture(https);
  const file = '../middleware/uptime_kuma/media-dns.cjs';
  require(file);
  const legacy = () => { throw Error('physical fallback'); };
  for (const Agent of [http.Agent, https.Agent]) {
    const agent = new Agent();
    function options(port, host = 'mediaservers.lan') {
      return agent.createConnection({capture: true, host, port, lookup: legacy, servername: host});
    }
    for (const port of [9898, 8120, 8095, 8000]) assert.equal(options(port).lookup, legacy);
    assert.equal(options(3000, 'other.lan').lookup, legacy);
    for (const port of [3000, 8096, 8181, '32400']) {
      const host = 'MediaServers.LAN.';
      const opts = options(port, host);
      assert.notEqual(opts.lookup, legacy);
      assert.equal(opts.host, host);
      assert.equal(opts.servername, host);
      const lookup = promisify(opts.lookup);
      answers = ['100.81.32.7'];
      assert.equal(await lookup(host, {}), answers[0]);
      answers = ['100.81.47.254'];
      assert.deepEqual(await lookup(host, { all: true }), [{address: answers[0], family: 4}]);
      for (answers of [null, [], ['192.168.1.9'], ['100.81.31.255'], ['100.81.48.0'], ['100.81.33.4','192.168.1.9']]) {
        await assert.rejects(lookup(host, {}));
      }
    }
  }
  answers = ['192.168.1.9'];
  for (const client of [http, https]) {
    const req = client.get({hostname: 'mediaservers.lan', port: 8096, lookup: legacy});
    const [error] = await once(req, 'error');
    assert.match(error.message, /gateway-only/);
  }
  assert.equal(count, 66);
});
