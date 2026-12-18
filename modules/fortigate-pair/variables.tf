variable "name" {
  description = "Prefix for every resource of this pair, e.g. fgt-a or fgt-pu."
  type        = string
}

variable "resource_group_name" {
  type = string
}

variable "location" {
  type = string
}

variable "instance_count" {
  description = "1 for a lab single instance, 2 for an FGSP active-active pair."
  type        = number
  default     = 2

  validation {
    condition     = contains([1, 2], var.instance_count)
    error_message = "instance_count must be 1 or 2."
  }
}

variable "zones" {
  description = "Availability zones, one per instance (spec: AZ 1 and AZ 2)."
  type        = list(string)
  default     = ["1", "2"]
}

variable "vm_size" {
  description = "Standard_F8s_v2 or larger when dedicated_sync_mgmt_nics = true (F2s_v2/F4s_v2 allow only 2 NICs)."
  type        = string
}

variable "dedicated_sync_mgmt_nics" {
  description = "Create port3 (FGSP sync) and port4 (management) NICs. Needs a VM size with at least 4 NICs."
  type        = bool
  default     = true
}

variable "admin_username" {
  type    = string
  default = "fgtadmin"
}

variable "image" {
  description = "Marketplace image. PAYG by default; switch sku to fortinet_fg-vm for BYOL."
  type = object({
    publisher = string
    offer     = string
    sku       = string
    version   = string
  })
  default = {
    publisher = "fortinet"
    offer     = "fortinet_fortigate-vm_v5"
    sku       = "fortinet_fg-vm_payg_2023"
    version   = "latest"
  }
}

variable "accept_marketplace_terms" {
  description = "Accept the FortiGate Marketplace terms in this subscription (needed once per subscription and plan)."
  type        = bool
  default     = false
}

variable "subnets" {
  description = "Subnet IDs and CIDRs. sync and mgmt are ignored when dedicated_sync_mgmt_nics = false."
  type = object({
    untrust_id   = string
    untrust_cidr = string
    trust_id     = string
    trust_cidr   = string
    sync_id      = optional(string)
    sync_cidr    = optional(string)
    mgmt_id      = optional(string)
    mgmt_cidr    = optional(string)
  })
}

variable "private_ips" {
  description = "Static IPs per port, one list element per instance."
  type = object({
    untrust = list(string)
    trust   = list(string)
    sync    = optional(list(string), [])
    mgmt    = optional(list(string), [])
  })
}

variable "ilb_frontend_ip" {
  description = "Internal Load Balancer (HA Ports) frontend IP, the next hop of every spoke UDR."
  type        = string
}

variable "internal_cidrs" {
  description = "Azure ranges reached through port2 (trust), e.g. the spoke CIDRs."
  type        = list(string)
}

variable "bgp_asn" {
  type = number
}

variable "route_server_peer_ips" {
  description = "Azure Route Server instance IPs to peer with. Empty for Pair B (PU), which never peers with Route Server."
  type        = list(string)
  default     = []
}

variable "bgp_advertised_prefixes" {
  description = "Prefixes announced to Route Server, e.g. 10.10.10.0/24 for trackside Chassis (never the /16 aggregate)."
  type        = list(string)
  default     = []
}

variable "lab_allow_spoke_egress" {
  description = "LAB ONLY: bootstrap a permissive trust->untrust policy with NAT so AKS and VMs can reach Azure control planes before real policies exist."
  type        = bool
  default     = false
}

variable "tags" {
  type    = map(string)
  default = {}
}

variable "accelerated_networking" {
  description = "Needs a VM size that supports it (not Standard_F2s_v2)."
  type        = bool
  default     = true
}

variable "extra_config" {
  description = "Day-1 FortiOS CLI appended to the bootstrap (addresses, IPsec, BGP policy, firewall policies). Lines starting with # are stripped."
  type        = string
  default     = ""
  sensitive   = true
}

variable "syslog_server" {
  description = "Syslog collector reached over TCP 6514 with TLS (spec v1.6 FW-11b: PU log collector 10.100.53.4). Empty = none."
  type        = string
  default     = ""
}
