#
# media.potti.co: Cloudflare in front of the OVH object storage
#
# OVH S3 only speaks HTTP/1.1, so browsers download at most 6 thumbnails at a time and
# order pages queue for tens of seconds. Behind Cloudflare the browser gets HTTP/2 and
# HTTP/3, and day-stable thumbnail URLs come from the edge cache.
#
# Rollout: apply with cloudflare_media_cdn_enabled = true, check a host-swapped presigned
# URL with curl (cf-cache-status), then set AWS_TEMPORARY_URL=https://media.potti.co on
# the app servers. Rollback: unset AWS_TEMPORARY_URL; the record can stay.
#

resource "cloudflare_dns_record" "media_cdn" {
  count = var.cloudflare_media_cdn_enabled ? 1 : 0

  zone_id = local.cloudflare_zone_id
  name    = "media.potti.co"
  type    = "CNAME"
  ttl     = 1
  # Takes precedence over the "*.potti.co" load balancer. The target only has to exist:
  # the snippet sends every request to var.media_cdn_origin_host.
  proxied = true
  content = var.media_cdn_origin_host
  comment = "OVH object storage through Cloudflare (snippet media_proxy)"
}

resource "cloudflare_snippet" "media_proxy" {
  count = var.cloudflare_media_cdn_enabled ? 1 : 0

  zone_id      = local.cloudflare_zone_id
  snippet_name = "media_proxy"
  metadata = {
    main_module = "media-proxy.js"
  }
  files = [{
    name    = "media-proxy.js"
    content = templatefile("${path.module}/cloudflare/media-proxy.js", { origin_host = var.media_cdn_origin_host })
  }]
}

resource "cloudflare_snippet_rules" "potti" {
  count = var.cloudflare_media_cdn_enabled ? 1 : 0

  zone_id = local.cloudflare_zone_id
  rules = [{
    description  = "media.potti.co to OVH object storage"
    enabled      = true
    expression   = "http.host eq \"media.potti.co\""
    snippet_name = cloudflare_snippet.media_proxy[0].snippet_name
  }]
}
