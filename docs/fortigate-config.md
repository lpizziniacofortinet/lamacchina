# FortiGate-VM configuration (cloud-init)

Each FortiGate-VM boots with its full FortiOS configuration passed in Azure
`custom_data`. Terraform builds it from two layers:

| Layer | File | Content |
|---|---|---|
| Day-0 bootstrap (same for both pairs) | `modules/fortigate-pair/bootstrap.tftpl` | Hostname, port1–port4, HTTP probe responder (port 8008) for the load balancers, static routes through port2, FGSP session sync, base BGP (ASN, timers, Route Server neighbors), syslog over TLS |
| Day-1 config (per pair) | `modules/stack/fortios/pair-a.conf.tftpl`<br>`modules/stack/fortios/pair-b.conf.tftpl` | Addresses, services, IPsec, BGP prefix lists and route maps, firewall policies FW-01…FW-98 |

Comment lines (`#`) are stripped before the config is sent, so FortiOS only
receives CLI commands. In the lab, two catch-all policies (900/901) are
appended **after** the real policy set; FW-98 still matches first.

To read the exact config a FortiGate received:

```bash
terraform output -json fortigate_configs | jq -r .pair_a
```

> **cloud-init runs once, at first boot.** Changing a template later does
> not reconfigure a running FortiGate (Terraform would replace the VM).
> For ongoing changes, move the day-1 layer to the `fortios` provider or
> FortiManager.

---

## Pair A — Team hub (ASN 65100)

### IPsec

| Tunnel | Type | Peer | Link-net | Notes |
|---|---|---|---|---|
| `trk-ch` | dial-up | trackside FortiGate (VRF-CHASSIS), one tunnel per WAN link | 169.254.21.0/24 (mode-cfg pool .2–.250, hub .1) | BGP neighbor-range accepts any spoke in the pool |
| `hq-bkp` | static | Blue Boar HQ (`hq_ipsec_peer_ip`) | 169.254.23.0/30 | Only rendered when the HQ IP is set; kept outside the dial-up pool on purpose |

Crypto follows spec 5.2: IKEv2, AES-256-GCM / PRF SHA-384, DH 21/20 with
PFS, phase 1 8 h, phase 2 1 h or 50 GB, DPD on idle every 3 s with 3 retries,
anti-replay, tunnel MTU 1400 and TCP MSS 1360 on tunnel policies.

### BGP

| Neighbor | In | Out |
|---|---|---|
| Route Server (65515) | everything | `rm-to-rs`: **10.10.10.0/24 only**, next hop rewritten to the ILB (10.100.0.196) |
| Trackside Chassis (65010, neighbor-range) | `pl-trk-ch-in`: 10.10.10.0/24 only | `pl-team-out`: 10.100.16.0/20, 10.100.32.0/20, 10.100.1.64/28 |
| HQ backup (65020) | `rm-hq-bkp-in`: 10.20.0.0/16 (≤ /24), local-pref 100 | `rm-hq-bkp-out`: same three prefixes, AS-path prepended ×3 |

Pair A never originates 10.10.10.0/24 itself. It only passes on what
trackside announces, so the route disappears when the car side is down
instead of blackholing traffic.

### Policies

| ID | Name | From → to | Source → destination | Service | SNAT |
|---|---|---|---|---|---|
| 1, 2 | **FW-98** | any → any | PU zones ↔ anything | all | deny + log |
| 3 | SLA probe | trk-ch → lo-sla | trackside → 10.255.0.1 | ping | — |
| 10 | FW-01 | trk-ch → port2 | 10.10.10.20 → Spoke 1 PEs | TCP 9093 | ✔ |
| 11 | FW-02 | trk-ch → port2 | 10.10.10.20 → Spoke 1 PEs | TCP 5671 | ✔ |
| 12 | FW-03a | trk-ch, hq-bkp, port2 → port2 | trackside, HQ → Spoke 1 PEs | 443, 1433 | ✔ |
| 13 | FW-03b | trk-ch, hq-bkp, port2 → port2 | trackside, HQ → AKS ILB | 443 | — |
| 14 | FW-04 | port2 → port2 | Spoke 2 → Spoke 1 PEs | 443, 1433, 5671, 9093 | ✔ |
| 15 | FW-10 | tunnels, port2 → port2 | Team sources → 10.100.1.68 | DNS | ✔ |
| 16 | FW-12 | port2 → port1 | Spoke 2 → AKS/MCR/ARM/Entra/Batch/NTP FQDNs | 443, NTP | ✔ (port1) |
| — | FW-99 | | implicit deny | | logged |

HQ traffic over ExpressRoute arrives on **port2** (through the GatewaySubnet
route table and the ILB), which is why port2 is a source interface in FW-03
and FW-10.

---

## Pair B — PU hub (ASN 65101, no Route Server)

### IPsec

| Tunnel | Type | Peer | Link-net |
|---|---|---|---|
| `trk-pu` | dial-up | trackside FortiGate (VRF-PU) | 169.254.22.0/24 |
| `pu-hq` | static | PU supplier HQ (`pu_hq_ipsec_peer_ip`) | 169.254.24.0/30 |

### BGP

| Neighbor | In | Out |
|---|---|---|
| Trackside PU (65010, neighbor-range) | 10.10.20.0/24 only | `pl-pu-out` |
| PU supplier HQ (65030) | 10.30.0.0/20 (and more specifics), **max-prefix 10, warning at 80 %** | `pl-pu-out` |

`pl-pu-out` = 10.100.48.0/22 + 10.100.52.160/28 (PU DNS resolver), never the
whole PU hub /23.

### Policies

| ID | Name | From → to | Source → destination | Service | SNAT |
|---|---|---|---|---|---|
| 1, 2 | **FW-98** | any → any | anything ↔ Team zones | all | deny + log |
| 3 | SLA probe | trk-pu → lo-sla | trackside PU → 10.255.0.1 | ping | — |
| 10 | FW-05 | trk-pu → port2 | 10.10.20.20 → PU PEs | TCP 9093 | ✔ |
| 11 | FW-06 | trk-pu → port2 | PU booth → PU PEs | 443 | ✔ |
| 12 | FW-07 | pu-hq → port2 | PU HQ → PU PEs, AVD | 443, UDP 3390 | ✔ |
| 13 | FW-08 | port2 → port2 | AVD → PU PEs | 443 | ✔ |
| 14 | FW-09 | port2 → port1 | AVD → AVD required FQDNs | 443 | ✔ (port1) |
| 15 | FW-10 | tunnels, port2 → port2 | PU sources → 10.100.52.164 | DNS | ✔ |
| 16 | FW-11b | trk-pu, port2 → port2 | trackside PU, AVD → log collector | TCP 6514 | ✔ |
| 17 | collector egress | port2 → port1 | collector → Ubuntu mirrors, Entra, ARM | 80, 443 | ✔ (port1) |

Pair B's own logs go to the collector as local traffic (`config log syslogd
setting`, TLS on 6514), so they need no policy.

---

## Authentication: lab vs prod

| | lab (`ipsec_auth = "psk"`) | prod (`ipsec_auth = "cert"`) |
|---|---|---|
| IKE auth | Random 40-character PSK (`terraform output -raw ipsec_psk`) | Certificates from the internal PKI (ECDSA P-384), spec 5.2 |
| Before tunnels come up | Nothing | Import the local certificate (`bb-pair-a` / `bb-pair-b`) and the CA (`BB-INTERNAL-CA`) on each FortiGate; names are variables |

**Security note:** `custom_data` can be read by anyone with read access to
the VM. That is acceptable for a throw-away lab PSK, and it is one more
reason why prod uses certificates. No private keys are ever put in
`custom_data`.

---

## Checks before relying on it

These are the points I could not verify without a live FortiGate:

1. **Run the rendered config through a FortiGate-VM** of your target build
   (7.4/7.6) and check the console for rejected lines.
2. **PQC (RFC 9370).** The templates do not yet set the extra ML-KEM key
   exchange, because the exact CLI keyword depends on the FortiOS 7.6 build.
   Add it to every phase1 once confirmed.
3. **FGSP and IPsec.** The bootstrap uses `config system standalone-cluster`
   (FortiOS 7.2+ syntax). Confirm that IPsec SA sync is enabled for your
   build, otherwise tunnels renegotiate on failover (spec target 15–30 s).
4. **FQDN lists** for FW-09, FW-12 and the collector are a minimal starting
   point. Check them against Microsoft's current required-URL lists for AKS
   and AVD.
5. **Trackside side.** The matching trackside FortiGate 200G config (SD-WAN
   members, health check to 10.255.0.1, dial-up client tunnels, VRF-aware
   BGP) is not in this repository.
