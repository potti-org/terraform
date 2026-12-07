#
# Support agent wake tunnel
#
# Potti wakes the local support agent (potti-org/support-agent) when it queues a job, instead
# of the agent long-polling /api/support-agent/v1/jobs/claim. The agent's cloudflared holds an
# outbound tunnel; Cloudflare Access lets only Potti's service token reach it. The wake carries
# no job content: the agent answers it with its usual signed claim.
#
# After apply: put the outputs in the agent's .env (TUNNEL_TOKEN) and in Potti's production
# env (SUPPORT_AGENT_WAKE_URL, SUPPORT_AGENT_WAKE_ACCESS_CLIENT_ID/SECRET). Disable with
# support_agent_wake_enabled = false; the agent falls back to long-polling once its
# SUPPORT_AGENT_WAKE_SECRET is removed.
#

locals {
  support_agent_wake_hostname = "support-agent.potti.co"
}

resource "cloudflare_zero_trust_tunnel_cloudflared" "support_agent" {
  count = var.support_agent_wake_enabled ? 1 : 0

  account_id = var.cloudflare_account_id
  name       = "potti-support-agent"
  # Remotely managed: Cloudflare generates the secret; cloudflared only needs the token below.
  config_src = "cloudflare"
}

resource "cloudflare_zero_trust_tunnel_cloudflared_config" "support_agent" {
  count = var.support_agent_wake_enabled ? 1 : 0

  account_id = var.cloudflare_account_id
  tunnel_id  = cloudflare_zero_trust_tunnel_cloudflared.support_agent[0].id
  config = {
    ingress = [
      {
        hostname = local.support_agent_wake_hostname
        path     = "^/wake$"
        service  = "http://agent:8788"
        origin_request = {
          connect_timeout = 5
        }
      },
      { service = "http_status:404" },
    ]
  }
}

data "cloudflare_zero_trust_tunnel_cloudflared_token" "support_agent" {
  count = var.support_agent_wake_enabled ? 1 : 0

  account_id = var.cloudflare_account_id
  tunnel_id  = cloudflare_zero_trust_tunnel_cloudflared.support_agent[0].id
}

# Explicit record: wins over the *.potti.co wildcard (team subdomains). "support-agent" is a
# reserved team slug in Potti (Team::RESERVED_SLUGS).
resource "cloudflare_dns_record" "support_agent_wake" {
  count = var.support_agent_wake_enabled ? 1 : 0

  zone_id = local.cloudflare_zone_id
  name    = local.support_agent_wake_hostname
  type    = "CNAME"
  content = "${cloudflare_zero_trust_tunnel_cloudflared.support_agent[0].id}.cfargotunnel.com"
  proxied = true
  ttl     = 1
  comment = "Support agent wake tunnel (cloudflare-support-agent.tf)"
}

# Ten years: the provider has no auto-renewal, and an expired token silently turns every wake
# into a 401 (the agent falls back to its 5-minute idle claim). Rotate with
# client_secret_version, then update SUPPORT_AGENT_WAKE_ACCESS_CLIENT_SECRET in Potti.
resource "cloudflare_zero_trust_access_service_token" "potti_support_agent_wake" {
  count = var.support_agent_wake_enabled ? 1 : 0

  account_id = var.cloudflare_account_id
  name       = "potti-support-agent-wake"
  duration   = "87600h"
}

resource "cloudflare_zero_trust_access_policy" "support_agent_wake" {
  count = var.support_agent_wake_enabled ? 1 : 0

  account_id = var.cloudflare_account_id
  name       = "Potti wakes the support agent"
  decision   = "non_identity"
  include = [{
    service_token = { token_id = cloudflare_zero_trust_access_service_token.potti_support_agent_wake[0].id }
  }]
}

resource "cloudflare_zero_trust_access_application" "support_agent_wake" {
  count = var.support_agent_wake_enabled ? 1 : 0

  account_id                = var.cloudflare_account_id
  name                      = "Support agent wake"
  type                      = "self_hosted"
  domain                    = local.support_agent_wake_hostname
  session_duration          = "24h"
  app_launcher_visible      = false
  service_auth_401_redirect = true
  policies = [{
    id         = cloudflare_zero_trust_access_policy.support_agent_wake[0].id
    precedence = 1
  }]
}

output "support_agent_wake_url" {
  description = "SUPPORT_AGENT_WAKE_URL for Potti's production env"
  value       = var.support_agent_wake_enabled ? "https://${local.support_agent_wake_hostname}/wake" : null
}

output "support_agent_tunnel_token" {
  description = "TUNNEL_TOKEN for the agent's .env (cloudflared)"
  value       = var.support_agent_wake_enabled ? data.cloudflare_zero_trust_tunnel_cloudflared_token.support_agent[0].token : null
  sensitive   = true
}

output "support_agent_wake_access_client_id" {
  description = "SUPPORT_AGENT_WAKE_ACCESS_CLIENT_ID for Potti's production env"
  value       = var.support_agent_wake_enabled ? cloudflare_zero_trust_access_service_token.potti_support_agent_wake[0].client_id : null
}

output "support_agent_wake_access_client_secret" {
  description = "SUPPORT_AGENT_WAKE_ACCESS_CLIENT_SECRET for Potti's production env"
  value       = var.support_agent_wake_enabled ? cloudflare_zero_trust_access_service_token.potti_support_agent_wake[0].client_secret : null
  sensitive   = true
}
