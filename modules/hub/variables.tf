variable "name" {
  description = "Hub VNet name, e.g. vnet-bb-hub-weu or vnet-bb-pu-hub-weu."
  type        = string
}

variable "resource_group_name" {
  type = string
}

variable "location" {
  type = string
}

variable "address_space" {
  type = list(string)
}

variable "cidrs" {
  description = "Hub subnet CIDRs. Optional ones are only created when set."
  type = object({
    gateway      = optional(string)
    route_server = optional(string)
    nva_untrust  = string
    nva_trust    = string
    nva_sync     = optional(string)
    nva_mgmt     = optional(string)
    bastion      = optional(string)
    dns_inbound  = string
    dns_outbound = string
  })
}

variable "extra_subnets" {
  description = "Additional hub subnets (e.g. PU log collector, hub Private Endpoints). NSGs/route tables are attached by the module that uses them."
  type = map(object({
    cidr              = string
    private_endpoints = optional(bool, false)
  }))
  default = {}
}

variable "dns_inbound_ip" {
  description = "Static IP of the DNS Private Resolver inbound endpoint (e.g. 10.100.1.68)."
  type        = string
}

variable "dns_forwarding_rules" {
  description = "Conditional forwarding: domain (with trailing dot) => list of target DNS IPs."
  type        = map(list(string))
  default     = {}
}

variable "enable_route_server" {
  description = "Team hub only. Pair B (PU) never peers with Route Server."
  type        = bool
  default     = false
}

variable "enable_expressroute_gateway" {
  type    = bool
  default = false
}

variable "expressroute_gateway_sku" {
  type    = string
  default = "ErGw2AZ"
}

variable "gateway_udr_prefixes" {
  description = "Spoke CIDRs forced through the NVA from GatewaySubnet (spec 6.3, never 0.0.0.0/0)."
  type        = list(string)
  default     = []
}

variable "enable_bastion" {
  type    = bool
  default = true
}

variable "bastion_sku" {
  description = "Basic for lab, Premium for prod (session recording)."
  type        = string
  default     = "Basic"
}

variable "fortigate" {
  description = "Settings passed to the fortigate-pair module."
  type = object({
    name                     = string
    instance_count           = number
    vm_size                  = string
    zones                    = list(string)
    dedicated_sync_mgmt_nics = bool
    accelerated_networking   = bool
    accept_marketplace_terms = bool
    bgp_asn                  = number
    bgp_advertised_prefixes  = list(string)
    untrust_ips              = list(string)
    trust_ips                = list(string)
    sync_ips                 = optional(list(string), [])
    mgmt_ips                 = optional(list(string), [])
    ilb_ip                   = string
    internal_cidrs           = list(string)
    lab_allow_spoke_egress   = bool
    syslog_server            = optional(string, "")
    extra_config             = optional(string, "")
  })
}

variable "tags" {
  type    = map(string)
  default = {}
}
