# LA MACCHINA — Azure infrastructure (Terraform)

Infrastructure-as-code for **BBR-ARCH-TEL-2026-001 v1.5**, the Blue Boar Racing
hybrid telemetry architecture (project LA MACCHINA, Soppalco Racing Team).

It deploys the Azure side of the design: a Team hub with FortiGate Pair A,
a separate PU hub with Pair B (never peered to each other), three spokes,
split Private DNS, private-only data services, private AKS, AVD control plane
and the Azure Policy guardrails.

> Acceptance tests (AT-01 … AT-13) are not part of this repo yet.

## Layout

```
environments/
  lab/     one subscription, downsized, cheap to run and destroy
  prod/    spec as written, one subscription per role
modules/
  stack/            composes everything below (used by both environments)
  hub/              hub VNet: subnets, NSGs, Route Server, ER GW, Bastion,
                    DNS Private Resolver, GatewaySubnet UDR, FortiGate pair
  fortigate-pair/   FortiGate-VM x1/x2, External LB (IKE), Internal LB (HA Ports),
                    day-0 bootstrap (interfaces, routes, FGSP, BGP)
  spoke-network/    spoke VNet, per-subnet route tables (BGP propagation off), NSG
  private-dns/      privatelink zones + VNet links for one isolation domain
  private-endpoint/ helper
  data-platform/    Event Hubs, Service Bus, ADX, ADLS Gen2, Azure SQL, Key Vault
  aks-platform/     private AKS (CNI Overlay + Cilium), ACR, Batch account
  avd/              AVD host pool, app group, workspace, Private Link
  management/       Log Analytics + Sentinel
  governance/       management groups + policy definitions/assignments
docs/
  implementation-notes.md   where the code differs from the spec, and why
```

## Lab vs prod

| | lab | prod |
|---|---|---|
| Subscriptions | 1 (all roles) | 5 (connectivity, management, data, compute, pu) |
| Management groups | no, policies on resource groups | CAF hierarchy, policies on MGs |
| FortiGate Pair A / B | 1 × F2s_v2 each, 2 NICs, PAYG | 2 × F8s_v2 each (FGSP), 4 NICs |
| Route Server / ExpressRoute GW | off (flags) | on |
| Bastion | off | Premium (Team), Standard (PU) |
| Event Hubs | Standard | Premium |
| Service Bus | off (Private Link needs Premium) | Premium |
| ADX | Dev SKU, 1 node | L8as_v3 × 2, zonal |
| ADLS Gen2 | LRS | GZRS |
| Azure SQL | Basic | GP_Gen5_2, zone redundant |
| AKS | Free tier, small pools | Standard tier, spec sizes |
| Batch | off | account + Private Link |
| Sentinel | off | on |
| Tag / location policies | audit only | deny |

The IP plan (spec section 3.1) is identical in both.

## Deploying the lab

```bash
cd environments/lab
cp terraform.tfvars.example terraform.tfvars   # set subscription_id
az login
terraform init
terraform plan -out lab.plan
terraform apply lab.plan
# ...
terraform destroy
```

Notes:
- The lab FortiGates get a permissive bootstrap policy (`lab_allow_spoke_egress`)
  so AKS can reach its control plane through Pair A. Prod has no such policy:
  firewall policies, IPsec tunnels and SNAT toward Private Endpoints are
  day-1 FortiOS config, planned as a separate `fortios` stage.
- Marketplace terms for the FortiGate image are accepted once per subscription
  (Pair A does it in the lab; both pairs do it in prod).
- The FortiGate admin password is generated and exposed as a sensitive output.

## Deploying prod

```bash
cd environments/prod
cp terraform.tfvars.example terraform.tfvars
cp backend.hcl.example backend.hcl
terraform init -backend-config=backend.hcl
terraform plan
```

Prod needs tenant-level rights for the management groups, and AKS creation
will wait on egress through Pair A, so plan for two stages (Azure, then FortiOS
policies).

## Not implemented yet

- FortiOS day-1 config (`fortios` provider): IPsec to trackside/HQ/PU HQ,
  firewall policy matrix FW-01…FW-99, SNAT toward Private Endpoints
- Pair B log path to FortiAnalyzer/Sentinel (review finding, see notes)
- Customer-managed keys, including cross-tenant CMK for the PU domain
- Policies #5 (CMK + TLS) and #7 (signed images via Ratify)
- AVD session hosts and scaling plan, the AVD "global" feed Private Endpoint
- Batch pools, Azure ML workspace, KEDA scalers, Managed Grafana
- Race-weekend scale-up/scale-down pipelines (spec 10.3)
- Acceptance tests
