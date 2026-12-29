// Uptime Kuma 2.5.13 creates standard HTTP(S) agents for unproxied HTTP checks.
// Select at connection time: DNS itself cannot distinguish ports. This is steering,
// not enforcement. The inline gateway must independently deny physical bypass.
'use strict';
const { Resolver } = require('node:dns');
const { BlockList, isIPv4 } = require('node:net');
const ports = new Set([3000, 8096, 8181, 32400]);
const pool = new BlockList();
pool.addSubnet('100.81.32.0', 20);
const server = '198.18.121.1:1053';

function mediaLookup(host, options, done) {
  // Some c-ares builds cache across requests on a shared resolver.
  const resolver = new Resolver({timeout: 1500, tries: 2});
  resolver.setServers([server]);
  resolver.resolve4('mediaservers.lan.', (error, addresses) => {
    if (error) return done(error);
    if (!addresses.length || !addresses.every(a => isIPv4(a) && pool.check(a))) {
      return done(Error('Media DNS returned no usable gateway-only answer'));
    }
    if (options.all) return done(null, addresses.map(address => ({address, family: 4})));
    done(null, addresses[0], 4);
  });
}

for (const { Agent } of [require('node:http'), require('node:https')]) {
  const connect = Agent.prototype.createConnection;
  Agent.prototype.createConnection = function (opts, ...args) {
    if (/^mediaservers[.]lan[.]?$/i.test(opts?.host) && ports.has(Number(opts.port))) {
      opts = { ...opts, lookup: mediaLookup, family: 4 };
    }
    return connect.call(this, opts, ...args);
  };
}
