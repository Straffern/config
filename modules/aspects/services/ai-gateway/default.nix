{den, ...}: let
  p = den.lib.policy.pipe;
in {
  # AI gateways. A gateway is an aspect under services.ai-gateway (cliproxy) that publishes its port and
  # upstreams on the `gateway` attribute; each upstream's id is a provider name every client gets. A client
  # publishes the `gateway-client` attribute with its secrets directory, and the gateway host accepts that
  # client's key.
  den.attributes.gateway.description = "AI gateway endpoints served by a host: loopback port and upstreams";
  den.attributes.gateway-client.description = "AI gateway clients: the secrets directory whose gateway.yaml key a backend accepts";

  # Attribute values stay in their own scope, so clients pull every host's gateways into their user or home scope.
  den.policies.ai-gateway-user = {user, ...}: [(p.from "gateway" [(p.collectAll ({host, ...}: true))])];
  den.policies.ai-gateway-home = {home, ...}: [(p.from "gateway" [(p.collectAll ({host, ...}: true))])];
  # The gateway host pulls the keys of every client user and home.
  den.policies.ai-gateway-clients = {host, ...}: [
    (p.from "gateway-client" [(p.collectAll ({user, ...}: true))])
    (p.from "gateway-client" [(p.collectAll ({home, ...}: true))])
  ];

  den.schema.user.includes = [den.policies.ai-gateway-user];
  den.schema.home.includes = [den.policies.ai-gateway-home];
  den.schema.host.includes = [den.policies.ai-gateway-clients];
}
