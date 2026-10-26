"use strict";
// Public enhancement template: add real nodes privately in the active subscription's proxy append file.
const BWH_CHAIN = {
  enabled: false,
  entryName: "BWH-DC9-AnyTLS",
  exitName: "US_EXIT"
};

function main(config) {
  if (!BWH_CHAIN.enabled) return config;
  // Preserve every unrelated subscription node/group; never change live networking from this script.
  const next = JSON.parse(JSON.stringify(config));
  const proxies = Array.isArray(next.proxies) ? next.proxies : [];
  const entries = proxies.filter(p => p.name === BWH_CHAIN.entryName);
  const exits = proxies.filter(p => p.name === BWH_CHAIN.exitName);
  const entry = entries[0], exit = exits[0];
  const ready = entries.length === 1 && exits.length === 1 &&
    entry.type === "anytls" && exit.type === "socks5" &&
    !entry["dialer-proxy"] && entry["skip-cert-verify"] === false &&
    /^[a-fA-F0-9]{64}$/.test((entry.fingerprint || "").replace(/:/g, ""));
  for (const candidate of exits) {
    candidate["dialer-proxy"] = ready ? BWH_CHAIN.entryName : "REJECT";
    candidate.udp = false;
  }
  const members = ready ? [BWH_CHAIN.exitName] : ["REJECT"];
  const groups = Array.isArray(next["proxy-groups"]) ? next["proxy-groups"] : [];
  next["proxy-groups"] = [{
    name: "GLOBAL", type: "select", proxies: members,
    "default-selected": members[0], "empty-fallback": "REJECT", "disable-udp": true
  }, ...groups.filter(group => group.name !== "GLOBAL")];
  next.mode = "global";
  next.ipv6 = false;
  next.profile = Object.assign({}, next.profile, {"store-selected": true});
  const dns = Object.assign({}, next.dns, {
    ipv6: false, "respect-rules": true,
    nameserver: ["https://1.1.1.1/dns-query#GLOBAL", "https://8.8.8.8/dns-query#GLOBAL"]
  });
  dns["proxy-server-nameserver"] = dns.nameserver.slice();
  delete dns["nameserver-policy"];
  delete dns.fallback;
  delete dns["fallback-filter"];
  next.dns = dns;
  return next;
}
