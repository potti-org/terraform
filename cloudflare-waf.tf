#
# Cloudflare Managed Ruleset (WAF, Pro plan)
#
# Blocks known exploits (CVE payloads, scanners) in front of the app. The OWASP Core Ruleset
# is deliberately not deployed yet: Livewire posts HTML and JSON (rich text, the visual quote
# canvas, SVG) that its XSS/SQLi scoring flags. Add it only after a quiet period in Security
# Events. A false positive on a path: add a skip rule here, never turn the whole ruleset off.
#

resource "cloudflare_ruleset" "waf_managed" {
  count = var.cloudflare_waf_managed ? 1 : 0

  zone_id     = local.cloudflare_zone_id
  name        = "potti managed WAF"
  description = "Cloudflare Managed Ruleset"
  kind        = "zone"
  phase       = "http_request_firewall_managed"
  rules = [{
    description = "Cloudflare Managed Ruleset"
    enabled     = true
    action      = "execute"
    expression  = "true"
    action_parameters = {
      id = "efb7b8c949ac4650a09736fc376e9aee"
    }
  }]
}
