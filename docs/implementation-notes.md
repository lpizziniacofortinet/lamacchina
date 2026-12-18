# Implementation notes

Where the Terraform differs from BBR-ARCH-TEL-2026-001 v1.5, and why.

## Spec issues found while writing the code

1. **Pair B VM size.** The spec gives Pair B `Standard_F4s_v2`, but that size
   allows only 2 NICs and Pair B uses 4 (untrust, trust, FGSP sync, mgmt).
   Prod uses `Standard_F8s_v2`, the smallest Fsv2 size with 4 NICs.

2. **Policy #2 vs the PU hub.** Policy #2 denies Public IPs in the Spoke 3
   subscription, but since v1.5 the PU hub lives in that same subscription,
   and Pair B's External LB (and the PU Bastion) need public IPs. The code
   assigns the policy to the spoke resource groups instead of subscriptions.

3. **FGSP syntax in Appendix D.** `config system cluster-sync` is the older
   FortiOS syntax. Recent releases (7.2+) configure FGSP with
   `config system standalone-cluster` / `config cluster-peer`, which the
   bootstrap template uses. Check against the FortiOS version you deploy.

4. **Batch Private DNS zone.** The spec lists
   `privatelink.westeurope.batch.azure.com`; the code uses
   `privatelink.batch.azure.com`. Verify against current Microsoft docs.

5. **Pair B logging and management (review finding).** With zero peering to
   the Team hub, Pair B cannot reach FortiAnalyzer or the Team Bastion. Prod
   deploys a Bastion in the PU hub (using the spec's reserved
   10.100.52.192/26); the log path is still open.

6. **Spoke 3 internal inspection (review finding).** The AVD subnet carries an
   extra route `10.100.48.0/24 -> Pair B` so FW-08 traffic really crosses the
   firewall. Spokes 1 and 2 rely on NSGs for traffic inside the same VNet.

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
