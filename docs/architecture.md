# LA MACCHINA — architecture

This document explains the architecture defined in
**[BBR-ARCH-TEL-2026-001 v1.6](spec/BBR-ARCH-TEL-2026-001_v1.6.pdf)** and how
this repository implements it. The spec is the source of truth; this is the
guided tour. Section numbers below (e.g. "spec 6.4") refer to that PDF.

Diagrams use the official Azure icon set and are generated from
[`docs/diagrams/architecture.py`](diagrams/architecture.py) (see
[Regenerating the diagrams](#regenerating-the-diagrams)).

---

## 1. The problem in two sentences

Blue Boar Racing runs two cars that each stream about 1.1 million data
points per second. The team and its independent Power Unit (PU) supplier
both need live telemetry, but **neither side may see the other's
intellectual property**, and **everything must fit under the FIA cost cap**.

That gives the three ideas the whole design rests on:

| Idea | What it means in practice |
|---|---|
| **Offline-first trackside** | The pit wall runs entirely on hardware in the garage (< 15 ms). The cloud is for strategy and storage, never on the critical path. |
| **Two isolation domains** | Team (Chassis) and PU are separated at every layer: VRFs at the track, separate hubs, subscriptions, DNS, keys and logs in Azure. |
| **Pay for race weekends only** | Streaming and compute scale to zero or near zero Monday to Thursday; costs are split by subscription for FIA audits. |

---

## 2. Overview

![Overview](images/01-overview.png)

Reading left to right:

1. **Car → garage.** The FIA SECU transmits one way only (car to pit) over
   FOM-coordinated RF. Nothing in the stack can transmit back to the car.
2. **Telemetry splitter.** A small Rust appliance with no shell reads every
   channel and forwards it according to a channel allowlist signed by
   *both* Blue Boar and the PU supplier. Chassis channels go to
   VRF-CHASSIS, PU channels to VRF-PU, biometrics to VRF-BIO; anything
   unknown is dropped.
3. **Edge brokers.** Each domain has its own Redpanda broker on its own
   hardware (the PU side on a separate 1U server). The NVMe ring buffer
   keeps 72 hours of data if every WAN link fails.
4. **WAN.** One trackside FortiGate pair drives three links (FOM fibre,
   local internet, Starlink/5G) and builds **separate IPsec tunnels** per
   domain.
5. **Azure.** Chassis tunnels land on **Pair A** in the Team hub; PU tunnels
   land on **Pair B** in a completely separate PU hub. The two hubs are
   never peered and have no route to each other.
6. **Remote sites.** Blue Boar HQ connects over ExpressRoute (IPsec to
   Pair A as backup). The PU supplier HQ connects only to Pair B.

---

## 3. Team domain

![Team domain](images/02-team-domain.png)

### Hub (`vnet-bb-hub-weu`, 10.100.0.0/22, `sub-bb-connectivity`)

| Component | Role |
|---|---|
| **FortiGate-VM Pair A** (2 × F8s_v2, AZ1/AZ2, FGSP active-active) | Inspects everything entering or leaving the Team domain. |
| **External Load Balancer** | Public IPsec endpoint (UDP 500/4500) for trackside and the HQ backup tunnel. |
| **Internal Load Balancer, HA Ports** (10.100.0.196) | The single next hop for every Team route table. If a FortiGate fails, the probe moves traffic to the other one in 10–15 s; FGSP keeps sessions alive. |
| **Azure Route Server** (ASN 65515) | Exchanges routes with Pair A over BGP, so trackside prefixes reach the ExpressRoute gateway without static routes each race weekend. |
| **ExpressRoute gateway** (ErGw2AZ) | Blue Boar HQ's primary path. |
| **GatewaySubnet route table** | Forces HQ traffic to the spokes through Pair A. Without it, Azure's built-in peering routes would let ExpressRoute traffic skip the firewall. |
| **DNS Private Resolver** (10.100.1.68) | Answers `privatelink.*` names for the Team side, including trackside and HQ. |
| **Bastion Premium** | Break-glass admin access with session recording. |

### Spokes

| Spoke | Contents |
|---|---|
| **Spoke 1 — Data** (10.100.16.0/20) | Event Hubs Premium (Kafka endpoint), Service Bus Premium (race control events), ADX (hot time series), ADLS Gen2 (bronze/silver/gold + WORM audit container), Azure SQL (metadata only), Key Vault. |
| **Spoke 2 — Compute** (10.100.32.0/20) | Private AKS (CNI Overlay + Cilium, Workload Identity), ACR Premium, Azure Batch (Monte Carlo), Azure ML. |

### How traffic is forced through the firewall

- **Every PaaS service has public access disabled** and is reached only
  through a Private Endpoint (enforced by Azure Policy).
- **Every spoke subnet has a route table** sending `0.0.0.0/0` and
  `10.100.0.0/16` to the Pair A ILB, with BGP route propagation off.
- **Private Endpoint subnets use `RouteTableEnabled`**, otherwise Azure's
  /32 endpoint routes would bypass the firewall.
- **Pair A applies SNAT on traffic to Private Endpoints.** Endpoints ignore
  route tables for return traffic, so SNAT is what brings the reply back
  through the same FortiGate. The original source IP stays in the logs.
- **Traffic inside one spoke** (e.g. AKS nodes to the compute Private
  Endpoints) stays local and is filtered by NSGs and Cilium policies.

---

## 4. PU domain

![PU domain](images/03-pu-domain.png)

Everything the PU supplier touches lives in **one subscription,
`sub-bb-prod-pu-isolated`**, billed 100 % to the PU cost cap.

### PU hub (`vnet-bb-pu-hub-weu`, 10.100.52.0/23)

| Component | Role |
|---|---|
| **FortiGate-VM Pair B** (FGSP, ILB 10.100.52.68) | Inspects trackside PU, PU supplier HQ and Spoke 3. **Never peers with Route Server**, so no Team route can leak in. |
| **PU DNS Private Resolver** (10.100.52.164) | Resolves the PU's own `privatelink.*` zones. The Team zones are never linked here, so Team resource names cannot even be enumerated. |
| **PU Bastion Standard** | Break-glass access to Pair B and the log collector. |
| **Log collector** (10.100.53.4) | Linux VM: rsyslog receives Pair B logs over TLS (TCP 6514); the Azure Monitor Agent ships them on. |
| **AMPLS + Data Collection Endpoint/Rule** | Send the logs privately into **`law-bb-pu-weu`**, which accepts ingestion only over Private Link. |

### Spoke 3 (`vnet-bb-pu-weu`, 10.100.48.0/22)

PU Event Hubs, PU ADX, PU ADLS, Key Vault / Managed HSM with keys
controlled by the supplier (cross-tenant CMK), and **Azure Virtual
Desktop** for PU engineers: no clipboard, drive, USB or printer
redirection, watermarking and screen-capture protection on.

### Isolation controls, layer by layer

| Layer | Control |
|---|---|
| Trackside | Separate VRF, separate edge hardware, dual-signed splitter allowlist. |
| Routing | No peering between hubs; Pair B never talks to Route Server; Spoke 3 never uses the ExpressRoute gateway. |
| Firewall | Spoke 3 routes every Team/HQ range to Pair B (no blackholes), where **FW-98 denies and raises a P1 alert**. The AVD subnet also routes 10.100.48.0/24 through Pair B so FW-08 is really inspected. |
| DNS | Separate zones and resolver per domain. |
| Policy | **B1**: PU VNets may only peer with the PU hub/spoke. **B2**: Team VNets may not peer into the PU subscription. |
| Keys | The supplier can revoke the CMK and make all PU data unreadable, even to a Blue Boar Global Admin. |
| Identity | PU engineers are Entra B2B guests with phishing-resistant MFA, restricted to the PU subscription. |
| Logging | The Team SOC reads `law-bb-pu-weu` through Sentinel cross-workspace queries: read access, but **no network path**. |

---

## 5. Telemetry data flow

![Telemetry data flow](images/04-telemetry-dataflow.png)

| Stage | Detail | Latency target (p95) |
|---|---|---|
| Car → pit wall | Splitter → Redpanda → ATLAS, all on the garage LAN | < 10 ms |
| Edge → Event Hubs | 50 ms micro-batches, Protobuf + delta-of-delta + LZ4 (~4–5:1), Kafka over TLS through IPsec | 120–180 ms (Europe), 350–420 ms (flyaway) |
| Event Hubs → AKS decoder | Decodes, feeds live frames to strategy APIs and virtual sensors (ONNX) | sub-second |
| AKS → ADX | Queued ingestion, 10 s / 50 MB batching | 15–30 s |
| ADX → ADLS | Continuous export to Parquet every 15 min | — |
| Control events → strategy | Service Bus → orchestrator → urgent AKS Jobs | < 1 s |
| Large sweeps | Orchestrator → Azure Batch (dedicated + Spot) | 2–6 s to start |

When WAN links come back after an outage, the forwarder sends the live
stream first and backfills the gap separately, rate-limited at a lower QoS
class, so catching up never disturbs live telemetry.

Raw volume is about 1.6 TB per race weekend for both cars, about 200 GB
after ADX compression, and about 5 TB of Parquet per season.

---

## 6. Governance and cost

![Governance](images/05-governance.png)

| Guardrail | Scope | Effect |
|---|---|---|
| Deny public PaaS access | root | Storage, Key Vault, Event Hubs, Service Bus, ADX, SQL, ACR, ML, Batch |
| Allowed locations | root | westeurope (+ northeurope for GZRS DR) |
| Required FinOps tags | root | CostCenter, CostCapBucket, Environment, Owner, DataClassification, FIA_AuditScope, ManagedBy, Project, DevelopmentTeam |
| No public IPs | spoke resource groups | Not the hubs: load balancers, Route Server, ER gateway and Bastion need public IPs |
| B1 | mg-landingzones-partner | PU VNets peer only inside the PU domain |
| B2 | mg-platform, mg-landingzones-team | Team VNets cannot peer into the PU subscription |

**Cost split:** each subscription maps to one cost-cap bucket. Only the
management subscription (Sentinel, FortiAnalyzer) is shared, split by GB
ingested per data classification. Event Hubs, ADX, AKS stream nodes, Batch
and AVD scale down Monday to Thursday (the spec estimates 55–65 % savings
on variable spend).

---

## 7. IP plan (Azure)

| Range | Use |
|---|---|
| 10.100.0.0/22 | Team hub (`vnet-bb-hub-weu`) |
| 10.100.16.0/20 | Spoke 1 — Data |
| 10.100.32.0/20 | Spoke 2 — Compute (AKS pods 100.64.0.0/16, services 172.16.0.0/16, overlay) |
| 10.100.48.0/22 | Spoke 3 — PU |
| 10.100.52.0/23 | PU hub (`vnet-bb-pu-hub-weu`) |
| 10.10.0.0/16 | Trackside (10.10.10.0/24 Chassis, 10.10.20.0/24 PU, 10.10.50.0/28 BIO) |
| 10.20.0.0/16 | Blue Boar HQ |
| 10.30.0.0/20 | PU supplier HQ |

BGP advertisements are narrow on purpose. Pair A announces
10.10.10.0/24, never the 10.10.0.0/16 aggregate that contains the PU booth.
Pair B announces 10.100.48.0/22 and the PU DNS subnet 10.100.52.160/28,
never the whole PU hub.

---

## 8. What this repository deploys

| Spec area | Terraform module | Notes |
|---|---|---|
| Team hub, PU hub | `modules/hub` (used twice) | Subnets, NSGs, Route Server, ER gateway, Bastion, DNS resolver, GatewaySubnet UDR |
| FortiGate-VM pairs | `modules/fortigate-pair` | VMs, External LB, ILB HA Ports, FortiOS config via cloud-init |
| FortiOS policy, IPsec, BGP | `modules/stack/fortios/*.tftpl` | Pair A and Pair B day-1 config, see [fortigate-config.md](fortigate-config.md) |
| Spokes | `modules/spoke-network` | VNet, per-subnet route tables, NSG |
| Private DNS | `modules/private-dns` | One instance per domain |
| Data services | `modules/data-platform` | Used for both Chassis and PU |
| Compute | `modules/aks-platform` | AKS, ACR, Batch account |
| AVD | `modules/avd` | Host pool, app group, workspace, Private Link |
| PU logging | `modules/pu-logging` | Workspace, AMPLS, DCE/DCR, collector VM |
| Sentinel | `modules/management` | Team workspace + Sentinel |
| Guardrails | `modules/governance` | Management groups, policies incl. B1/B2 |
| Everything together | `modules/stack` | Called by `environments/lab` and `environments/prod` |

**Not deployed by Terraform:** everything trackside (cars, splitter,
FortiGate 200G, edge servers) and the ExpressRoute circuit itself. The
FortiGate-VMs get their full configuration at first boot; later changes
belong in the `fortios` provider or FortiManager.
See the README for the full "not yet implemented" list and
[implementation-notes.md](implementation-notes.md) for deviations from the spec.

---

## Regenerating the diagrams

```bash
cd docs/diagrams
pip install diagrams cairocffi    # Graphviz `dot` must be installed
python3 make_car_icon.py icons/race-car.png
python3 make_ngfw_icon.py icons/ngfw-appliance.png
python3 architecture.py          # writes docs/images/*.png
```

**FortiGate icon:** save the official FortiGate icon from Fortinet's icon
library as `docs/diagrams/icons/fortigate.png` and rerun `architecture.py`;
every FortiGate node switches to it automatically. Until then a neutral
firewall-appliance icon is used.

Azure service icons come from Microsoft's official icon set bundled with
the `diagrams` library. Trackside equipment has no Azure equivalent and
uses generic icons; the race car and the neutral firewall icon are simple
drawings made by the two `make_*_icon.py` scripts.
