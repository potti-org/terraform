#
# Cloudflare in front of potti.co
#
# Proxied traffic goes to the OVH load balancer first. When Cloudflare's health checks
# see the LB fail, it sends visitors straight to the app servers (plain TLS on 443,
# reachable only from Cloudflare). The LB keeps the IoT TCP listener either way.
#
# Hostnames move behind Cloudflare through cloudflare_lb_hostnames. "*.potti.co" covers every
# subdomain without its own record (staff, app, client, storefront subdomains); explicit
# records such as edge, ingress (IoT) and lb (storefront custom domains) take precedence and
# stay DNS-only. Break-glass when Cloudflare's proxy itself is down: empty the
# list. Each hostname falls back to its DNS-only record on the OVH LB (dns.tf), and the
# TLS certificates stay on the Forge servers, so that works.
#

locals {
  cloudflare_zone_id = "8a91acbad3689fb5e9a23793c5f0470d"

  # Settings that break Livewire/Alpine or that Full (strict) needs. Bot Fight Mode is not
  # a zone setting: keep it off in the dashboard, it blocks webhooks and MCP clients.
  cloudflare_zone_settings = {
    ssl               = "strict"
    email_obfuscation = "off"
    rocket_loader     = "off"
    pseudo_ipv4       = "off"
  }

  cloudflare_lb_enabled = length(var.cloudflare_lb_hostnames) > 0

  app_server_origins = {
    for vm in local.server_name_list : vm.name => openstack_networking_floatingip_v2.app_server_floating_ip[vm.name].address
  }
}

resource "cloudflare_zone_setting" "potti" {
  for_each = var.cloudflare_zone_hardening ? local.cloudflare_zone_settings : {}

  zone_id    = local.cloudflare_zone_id
  setting_id = each.key
  value      = each.value
}

data "cloudflare_ip_ranges" "cloudflare" {}

# Direct origin path: only Cloudflare edges may reach the servers' 443.
# Delete the manual incident-2026-11-24-* rules before the first apply with the proxy
# enabled, otherwise OpenStack rejects these as duplicates.
resource "openstack_networking_secgroup_rule_v2" "https_from_cloudflare" {
  for_each = local.cloudflare_lb_enabled ? toset(data.cloudflare_ip_ranges.cloudflare.ipv4_cidrs) : toset([])

  region            = local.primary_region
  direction         = "ingress"
  ethertype         = "IPv4"
  protocol          = "tcp"
  port_range_min    = 443
  port_range_max    = 443
  remote_ip_prefix  = each.value
  description       = "cloudflare-direct-origin"
  security_group_id = openstack_networking_secgroup_v2.web_access_secgroup.id
}

resource "cloudflare_load_balancer_monitor" "potti_up" {
  count = local.cloudflare_lb_enabled ? 1 : 0

  account_id       = var.cloudflare_account_id
  description      = "potti /up end to end"
  type             = "https"
  method           = "GET"
  path             = "/up"
  port             = 443
  expected_codes   = "200"
  follow_redirects = false
  allow_insecure   = false
  interval         = 60
  timeout          = 5
  retries          = 1
  consecutive_down = 2
  consecutive_up   = 2
  header = {
    Host = ["potti.co"]
  }
}

resource "cloudflare_load_balancer_pool" "ovh_lb" {
  count = local.cloudflare_lb_enabled ? 1 : 0

  account_id      = var.cloudflare_account_id
  name            = "potti-ovh-lb"
  description     = "OVH Octavia load balancer"
  monitor         = cloudflare_load_balancer_monitor.potti_up[0].id
  check_regions   = ["WEU"]
  minimum_origins = 1
  origins = [{
    name    = "ovh-lb"
    address = openstack_networking_floatingip_v2.potti_loadbalancer_floating_ip.address
    enabled = true
  }]
}

resource "cloudflare_load_balancer_pool" "direct_servers" {
  count = local.cloudflare_lb_enabled ? 1 : 0

  account_id      = var.cloudflare_account_id
  name            = "potti-direct-servers"
  description     = "App servers reached directly, used when the OVH LB is down"
  monitor         = cloudflare_load_balancer_monitor.potti_up[0].id
  check_regions   = ["WEU"]
  minimum_origins = 1
  origins = [
    for name, address in local.app_server_origins : {
      name    = replace(name, "_", "-")
      address = address
      enabled = true
    }
  ]
}

# No Host override on the origins: each hostname must reach the app under its own name.
resource "cloudflare_load_balancer" "potti" {
  for_each = toset(var.cloudflare_lb_hostnames)

  zone_id          = local.cloudflare_zone_id
  name             = each.value
  description      = "OVH LB first, app servers directly as fallback"
  proxied          = true
  steering_policy  = "off"
  session_affinity = "none"
  default_pools = [
    cloudflare_load_balancer_pool.ovh_lb[0].id,
    cloudflare_load_balancer_pool.direct_servers[0].id,
  ]
  fallback_pool = cloudflare_load_balancer_pool.direct_servers[0].id
}

# Machine traffic must never meet a challenge it cannot solve: payment and mail webhooks,
# OAuth and MCP clients (Claude, ChatGPT), well-known discovery files. Only the challenge
# products are skipped; the managed rules still block known exploits on these paths. Bot
# Fight Mode cannot be skipped on this plan and stays off in the dashboard.
resource "cloudflare_ruleset" "machine_traffic" {
  count = local.cloudflare_lb_enabled ? 1 : 0

  zone_id     = local.cloudflare_zone_id
  name        = "potti machine traffic"
  description = "Skip browser challenges for webhooks, OAuth and MCP"
  kind        = "zone"
  phase       = "http_request_firewall_custom"
  rules = [{
    description = "Webhooks, OAuth, MCP, well-known, support agent wake"
    enabled     = true
    action      = "skip"
    expression  = <<-EXPR
      (http.host eq "potti.co" and (
        starts_with(http.request.uri.path, "/webhooks/")
        or starts_with(http.request.uri.path, "/stripe/")
        or http.request.uri.path eq "/mcp"
        or starts_with(http.request.uri.path, "/mcp/")
        or starts_with(http.request.uri.path, "/oauth/")
        or starts_with(http.request.uri.path, "/.well-known/")
      ))
      or (http.host eq "support-agent.potti.co" and http.request.uri.path eq "/wake")
    EXPR
    action_parameters = {
      products = ["bic", "securityLevel"]
    }
    logging = { enabled = true }
  }]
}
