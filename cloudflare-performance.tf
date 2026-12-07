#
# Speed settings bought with the Pro plan
#
# Kept apart from cloudflare_zone_settings (cloudflare.tf), which holds what Livewire and
# Full (strict) need: these can be switched off without breaking the app.
#

locals {
  cloudflare_performance_settings = {
    polish      = "lossless"
    webp        = "on"
    http3       = "on"
    "0rtt"      = "on"
    early_hints = "on"
  }
}

resource "cloudflare_zone_setting" "performance" {
  for_each = var.cloudflare_performance ? local.cloudflare_performance_settings : {}

  zone_id    = local.cloudflare_zone_id
  setting_id = each.key
  value      = each.value
}

resource "cloudflare_tiered_cache" "potti" {
  count = var.cloudflare_performance ? 1 : 0

  zone_id = local.cloudflare_zone_id
  value   = "on"
}

# Vite puts a content hash in every file name under /build/assets, so a file never
# changes once published: keep it a year at the edge and in the browser.
resource "cloudflare_ruleset" "cache_settings" {
  count = var.cloudflare_performance ? 1 : 0

  zone_id     = local.cloudflare_zone_id
  name        = "potti cache settings"
  description = "Edge cache for hashed build assets"
  kind        = "zone"
  phase       = "http_request_cache_settings"
  rules = [{
    description = "Vite build assets"
    enabled     = true
    action      = "set_cache_settings"
    expression  = "starts_with(http.request.uri.path, \"/build/assets/\")"
    action_parameters = {
      cache = true
      edge_ttl = {
        mode    = "override_origin"
        default = 31536000
      }
      browser_ttl = {
        mode    = "override_origin"
        default = 31536000
      }
    }
  }]
}
