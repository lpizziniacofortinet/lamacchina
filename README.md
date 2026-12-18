# LA MACCHINA — Azure infrastructure (Terraform)

> [!IMPORTANT]
> **Disclaimer — personal study project, not a real project.**
>
> - This is a personal exercise I wrote while preparing for the Microsoft
>   **AZ-305: Designing Microsoft Azure Infrastructure Solutions** exam, after
>   an Azure Cloud Architect course. Its only purpose is to practise
>   architecture design (landing zones, hybrid networking, isolation,
>   governance, data platforms, cost control) on a realistic, demanding
>   scenario, and to turn that design into Terraform.
> - **It is not intended to be implemented for any racing team or any other
>   organization**, and it was not commissioned by, built for, or shared with
>   any of them.
> - **Every company, team, project and person in it is fictional**:
>   *Blue Boar Racing*, *Soppalco Racing Team*, *LA MACCHINA*, *Valkyrie
>   Powertrains* and every name, address, contract, budget and figure in the
>   documents. Any resemblance to real organizations, people or products,
>   including any name that turns out to be in use, is purely coincidental.
> - Real organizations, regulations and products (Microsoft Azure, Fortinet
>   FortiGate, the FIA, Formula One Management, GDPR, ISO/IEC 27001, UNECE
>   R155/R156 and others) are mentioned only to make the scenario realistic.
>   This project is **not affiliated with, endorsed by or representative of**
>   any of them, including my current or past employers. All opinions and
>   design choices are my own.
> - Regulatory and legal content is a learning exercise, not legal or
>   compliance advice. The code has not been reviewed for production use:
>   deploying it creates billable Azure resources, at your own risk and cost.
>
> — Luca Pizziniaco, PhD

<p align="center">
  <img src="docs/images/la-macchina-render.jpg" alt="Concept render of the fictional LA MACCHINA race car in a dark blue livery" width="900">
  <br>
  <sub><i>LA MACCHINA — AI-generated concept render of the fictional car. Team, partner and
  sponsor markings are part of the fiction and do not imply any real sponsorship or endorsement.</i></sub>
</p>

Infrastructure-as-code for **BBR-ARCH-TEL-2026-001 v1.6**, the Blue Boar Racing
hybrid telemetry architecture (project LA MACCHINA, Soppalco Racing Team).

> 📄 **Start here:** the full architecture specification is in
> [docs/spec/BBR-ARCH-TEL-2026-001_v1.6.pdf](docs/spec/BBR-ARCH-TEL-2026-001_v1.6.pdf).
> It is the source of truth; this repository implements its Azure part.

It deploys the Azure side of the design: a Team hub with FortiGate Pair A,
a separate PU hub with Pair B (never peered to each other), three spokes,
split Private DNS, private-only data services, private AKS, the AVD control
plane, PU logging over Private Link, and the Azure Policy guardrails.

![Architecture overview](docs/images/01-overview.png)

**→ Read [docs/architecture.md](docs/architecture.md)** for the full
explanation: isolation model, traffic paths, data flow, governance and how
each part maps to a Terraform module.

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
  pu-logging/       law-bb-pu-weu, AMPLS, DCE/DCR, syslog collector VM (Pair B logs)
  management/       Log Analytics + Sentinel
  governance/       management groups + policy definitions/assignments
docs/
  spec/                     the architecture specification (PDF, v1.6)
  architecture.md           architecture explained, with diagrams
  fortigate-config.md       FortiOS config pushed via cloud-init (IPsec, BGP, policies)
  implementation-notes.md   where the code differs from the spec, and why
  diagrams/                 diagram sources (Python `diagrams`, Azure icons)
  images/                   rendered diagrams
```

## Lab vs prod

| | lab | prod |
|---|---|---|
| Subscriptions | 1 (all roles) | 5 (connectivity, management, data, compute, pu) |
| Management groups | no, policies on resource groups | CAF hierarchy, policies on MGs |
| FortiGate Pair A / B | 1 × F2s_v2 each, 2 NICs, PAYG | 2 × F8s_v2 each (FGSP), 4 NICs |
| Route Server / ExpressRoute GW | off (flags) | on |
| Bastion | off | Premium (Team), Standard (PU) |
| PU logging (collector + AMPLS + workspace) | on (B2s collector) | on |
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
- Both FortiGate pairs boot with their full FortiOS config (IPsec, BGP,
  policy matrix FW-01…FW-98, SNAT toward Private Endpoints) through
  cloud-init. See [docs/fortigate-config.md](docs/fortigate-config.md).
- The lab uses a generated IPsec PSK (`terraform output -raw ipsec_psk`) and
  adds two catch-all policies after the real ones, so AKS can reach its
  control plane while you test. Prod uses certificate authentication.
- Marketplace terms for the FortiGate image are accepted once per subscription
  (Pair A does it in the lab; both pairs do it in prod).
- The FortiGate admin password and the log collector SSH key are generated and
  exposed as sensitive outputs.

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

- Ongoing FortiOS changes after first boot (`fortios` provider or FortiManager);
  the trackside FortiGate 200G config
- Sentinel analytics rules (e.g. the FW-98 P1 cross-workspace rule)
- Internal-PKI certificate for the log collector (a self-signed one is generated)
- Customer-managed keys, including cross-tenant CMK for the PU domain
- Policies #6 (CMK + TLS) and #8 (signed images via Ratify)
- AVD session hosts and scaling plan, the AVD "global" feed Private Endpoint
- Batch pools, Azure ML workspace, KEDA scalers, Managed Grafana
- Race-weekend scale-up/scale-down pipelines (spec 10.3)
- Acceptance tests
