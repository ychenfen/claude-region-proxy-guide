'use strict';
// Synthetic input and source checks only: never reads private configs or changes the network.
const assert = require('node:assert/strict');
const test = require('node:test');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const folder = path.join(__dirname, '../examples/bwh-anytls');
const read = name => fs.readFileSync(path.join(folder, name), 'utf8');
const client = JSON.parse(read('clash.full.example.json'));
const server = JSON.parse(read('sing-box.server.example.json'));
const clone = value => JSON.parse(JSON.stringify(value));
const source = read('fixed-chain.js');
function compile(enabled = false) {
  const context = vm.createContext({});
  vm.runInContext((enabled ? source.replace('enabled: false', 'enabled: true') : source) + '\nthis.transform = main;', context);
  return context.transform;
}
const run = input => clone(compile(true)(input));

test('server permits only the exact client SOCKS TCP destination before reject', () => {
  const exit = client.proxies.find(p => p.type === 'socks5');
  const entry = client.proxies.find(p => p.type === 'anytls');
  const inbound = server.inbounds[0];
  assert.equal(server.inbounds.length, 1);
  assert.equal(inbound.type, 'anytls');
  assert.equal(inbound.listen_port, entry.port);
  assert.equal(inbound.tls.min_version, '1.3');
  assert.equal(inbound.users[0].password, entry.password);
  assert.deepEqual(server.route.rules, [
    {inbound: [inbound.tag], network: 'tcp', ip_cidr: [exit.server + '/32'], port: [exit.port], action: 'route', outbound: 'to-fixed-socks'},
    {action: 'reject'}
  ]);
  assert.deepEqual(server.outbounds, [{type: 'direct', tag: 'to-fixed-socks'}]);
});

test('complete client binds fixed exit to TLS-pinned front without alternate GLOBAL members', () => {
  const [entry, exit] = client.proxies;
  assert.equal(exit['dialer-proxy'], entry.name);
  assert.equal(entry['skip-cert-verify'], false);
  assert.match(entry.fingerprint, /^[0-9a-f]{64}$/);
  assert.equal(client.mode, 'global');
  assert.deepEqual(client['proxy-groups'][0].proxies, [exit.name]);
  assert.equal(client['proxy-groups'][0]['empty-fallback'], 'REJECT');
  assert.equal(entry.udp, false);
  assert.equal(exit.udp, false);
  assert.equal(client.tun.enable, true);
  assert.equal(client.tun['strict-route'], true);
  assert.deepEqual(client.tun['dns-hijack'], ['any:53', 'tcp://any:53']);
  assert.equal(client.ipv6, false);
  assert.equal(client.dns.ipv6, false);
  assert.equal(client.dns['respect-rules'], true);
  assert.ok(client.dns.nameserver.every(url => url.startsWith('https://') && url.endsWith('#GLOBAL')));
  assert.deepEqual(client.dns['proxy-server-nameserver'], client.dns.nameserver);
});

test('enhancement default is inert; enabled transform is pure and idempotent', () => {
  const input = clone(client), before = clone(input);
  assert.equal(compile()(input), input);
  const output = run(input);
  assert.deepEqual(input, before);
  assert.deepEqual(run(output), output);
  assert.deepEqual(output['proxy-groups'][0].proxies, ['US_EXIT']);
});

test('regeneration preserves unrelated nodes/groups and clears inherited DNS overrides', () => {
  const input = clone(client);
  input.proxies.push({name: 'OTHER', type: 'socks5', server: '192.0.2.30', port: 1080});
  input['proxy-groups'].push({name: 'OLD', type: 'select', proxies: ['OTHER', 'DIRECT']});
  input.dns.fallback = ['system'];
  input.dns['fallback-filter'] = {geoip: true};
  input.dns['nameserver-policy'] = {'*': 'system'};
  input.tun.enable = false;
  const output = run(input);
  assert.deepEqual(output.proxies[2], input.proxies[2]);
  assert.deepEqual(output['proxy-groups'][1], input['proxy-groups'][1]);
  assert.equal(output.tun.enable, false); // TUN is enabled deliberately in GUI/full config, not silently by enhancement.
  for (const key of ['fallback', 'fallback-filter', 'nameserver-policy']) assert.equal(output.dns[key], undefined);
});

test('missing, duplicate, wrong-type, chained-front or unsafe-TLS input selects only REJECT', () => {
  const cases = [];
  for (const index of [0, 1]) {
    const missing = clone(client); missing.proxies.splice(index, 1); cases.push(missing);
    const duplicate = clone(client); duplicate.proxies.push(clone(duplicate.proxies[index])); cases.push(duplicate);
    const wrong = clone(client); wrong.proxies[index].type = 'http'; cases.push(wrong);
  }
  const chained = clone(client); chained.proxies[0]['dialer-proxy'] = 'US_EXIT'; cases.push(chained);
  const unsafe = clone(client); unsafe.proxies[0]['skip-cert-verify'] = true; cases.push(unsafe);
  const unpinned = clone(client); delete unpinned.proxies[0].fingerprint; cases.push(unpinned);
  for (const input of cases) {
    const output = run(input);
    assert.deepEqual(output['proxy-groups'][0].proxies, ['REJECT']);
    assert.equal(output['proxy-groups'][0]['empty-fallback'], 'REJECT');
    for (const exit of output.proxies.filter(p => p.name === 'US_EXIT')) assert.equal(exit['dialer-proxy'], 'REJECT');
  }
});

test('deployment carries final service unit verbatim, checks release hash and requires explicit opt-in', () => {
  const deploy = read('deploy.sh');
  const embeddedUnit = deploy.match(/<<'UNIT'\n([\s\S]*?)\nUNIT/)[1];
  assert.equal(embeddedUnit.trim(), read('bwh-anytls.service').trim());
  assert.match(embeddedUnit, /AF_NETLINK/);
  assert.match(embeddedUnit, /User=bwh-anytls/);
  assert.match(deploy, /BWH_DEPLOY_APPLY:-.*!= YES/);
  assert.match(deploy, /not address\.is_global/);
  assert.match(deploy, /sha256sum --check/);
  assert.match(deploy, /secrets\.token_urlsafe\(48\)/);
  assert.match(deploy, /os\.environ\['BWH_ALLOWED_SOCKS_IPV4'\]/);
});

test('Windows public entry points stay disabled and contain rollback/startup logic', () => {
  for (const name of ['Manage-BwhGuard.ps1', 'Install-BwhGuard.ps1', 'Recover-Network.ps1']) {
    const script = read('windows/' + name);
    assert.match(script, /\$allowNetworkChanges=\$false/);
    assert.match(script, /if\(-not \$allowNetworkChanges\)\{throw /);
  }
  const guard = read('windows/Manage-BwhGuard.ps1');
  assert.match(guard, /\$front='192\.0\.2\.20'/);
  assert.match(guard, /\$expected='203\.0\.113\.10'/);
  assert.match(guard, /DefaultOutboundAction Block/);
  assert.match(guard, /InterfaceAlias \$tun/);
  assert.match(guard, /AddMinutes\(8\)/);
  assert.match(guard, /finally\{\s*Set-Tun \$true/);
  assert.match(guard, /Register-GuardTask 'Startup' 'Ensure'/);
  assert.match(guard, /GRGX/);
  assert.ok(!/advfirewall\s+(?:reset|import)/i.test(guard));
  for (const name of ['Prepare-Guard.ps1', 'Install-BwhGuard.ps1', 'Recover-Network.ps1']) {
    assert.match(read('windows/' + name), /install-request\.local\.json/);
  }
});
