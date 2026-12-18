# Implementation notes

Where the Terraform differs from BBR-ARCH-TEL-2026-001 v1.6, and why.

## Spec issues found while writing the code

1. **Pair B VM size (still in v1.6).** The spec gives Pair B `Standard_F4s_v2`, but that size
   allows only 2 NICs and Pair B uses 4 (untrust, trust, FGSP sync, mgmt).
   Prod uses `Standard_F8s_v2`, the smallest Fsv2 size with 4 NICs.

2. **Policy #2 vs the PU hub (still in v1.6).** Policy #2 denies Public IPs in
   the Spoke 3 subscription, but the PU hub lives in that same subscription,
   and Pair B's External LB and the PU Bastion need public IPs. The code
   assigns the policy to the spoke resource groups instead of subscriptions.

3. **FGSP syntax in Appendix D (still in v1.6).** `config system cluster-sync` is the older
   FortiOS syntax. Recent releases (7.2+) configure FGSP with
   `config system standalone-cluster` / `config cluster-peer`, which the
   bootstrap template uses. Check against the FortiOS version you deploy.

4. **Batch Private DNS zone.** The spec lists
   `privatelink.westeurope.batch.azure.com`; the code uses
   `privatelink.batch.azure.com`. Verify against current Microsoft docs.

5. **AMPLS needs a Data Collection Endpoint and Rule.** v1.6 describes the
   collector and the AMPLS Private Endpoint; the code also creates the DCE
   (added to the AMPLS scope) and a syslog DCR, which the Azure Monitor Agent
   needs to send data privately. The PU DNS zones include the four Azure
   Monitor `privatelink` zones for the same reason.

6. **Log collector egress.** The collector subnet routes `0.0.0.0/0` to
   Pair B so the VM can install `rsyslog-gnutls` and reach Entra ID. In prod
   that needs a matching FortiOS policy (FQDN-restricted).

7. **Policy B2 in a single-subscription lab.** B2 denies peerings whose
   remote VNet is in the PU subscription. In the lab every role shares one
   subscription, so B2 matches the PU VNet IDs instead, assigned to the Team
   resource groups.

8. **Azure Lighthouse is not needed** for Sentinel cross-workspace queries:
   both workspaces are in the same tenant, so the code grants
   Log Analytics Reader on `law-bb-pu-weu` to the SOC principals you pass in.

9. **Link-nets for the static tunnels.** The spec puts all Chassis tunnels in
   169.254.21.0/24 and PU tunnels in 169.254.22.0/24. The dial-up tunnels use
   those pools; the HQ backup (169.254.23.0/30) and PU HQ (169.254.24.0/30)
   tunnels get their own /30s so the BGP neighbor-ranges never match them.

## Choices made in the code

- **Probe route.** Each FortiGate gets a static route to `168.63.129.16/32`
  through port2, otherwise ILB health probes are answered out of port1 and
  the ILB marks the node down.
- **External LB.** UDP 500/4500 with floating IP off; IKE detects the NAT and
  moves to NAT-T. Health probe on HTTP 8008 (`system probe-response`).
- **Route tables per subnet** in the spokes, so one subnet can carry extra
  routes without affecting the others.
- **WORM container** gets an immutability policy that is *not* locked:
  locking is irreversible and should be done by hand after review.
- **ADX** uses queued ingestion with a 10 s / 50 MB batching policy
  (streaming ingestion disabled), as in spec v1.5.
- **Spoke peerings** set `use_remote_gateways` only when the ER gateway exists
  (Team spokes); Spoke 3 never does.
- **Policy assignment keys** are static names, not resource IDs, so
  `for_each` works on the first plan.

## Check on first deployment

- Both load balancer probes (External on port1, Internal on port2) come from
  168.63.129.16. The bootstrap routes that address through port2; confirm the
  External LB probe on port1 still reports healthy, and add a policy route
  for port1 if it does not.
- Policy aliases used by `bb-deny-public-paas`: confirm them with
  `az provider show --namespace <RP> --expand "resourceTypes/aliases"`.
