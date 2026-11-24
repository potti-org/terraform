#
# Common Local Values
#

locals {
  # Primary region - used everywhere instead of keys(var.regions)[0]
  primary_region = keys(var.regions)[0]

  # Plain HTTP port on app servers serving Laravel /up for the LB health monitor
  health_check_port = 20186

  # TLS port on app servers that expects PROXY protocol v2 from the LB. Port 443 stays
  # plain TLS so Cloudflare can reach a server directly when the LB is down.
  lb_proxy_port = 8443

  # Database common configuration
  db_network_config = {
    network_id = openstack_networking_network_v2.private_network_potti_par.id
    subnet_id  = openstack_networking_subnet_v2.private_network_potti_par_subnet.id
  }
}
