"""Architecture diagrams for LA MACCHINA (spec BBR-ARCH-TEL-2026-001 v1.6).

Uses the official Azure icon set shipped with the `diagrams` library.
Regenerate from this folder:

    pip install diagrams          # needs Graphviz (`dot`) on PATH
    python3 make_car_icon.py icons/race-car.png
    python3 make_ngfw_icon.py icons/ngfw-appliance.png
    python3 architecture.py       # writes ../images/*.png

FortiGate nodes use icons/fortigate.png (official icon, add it yourself)
when present, otherwise icons/ngfw-appliance.png.
"""

import os

from diagrams import Cluster, Diagram, Edge
from diagrams.azure.analytics import DataExplorerClusters, EventHubs, LogAnalyticsWorkspaces
from diagrams.azure.compute import BatchAccounts, ContainerRegistries, KubernetesServices, VM
from diagrams.azure.database import SQLDatabases
from diagrams.azure.general import ManagementGroups, Subscriptions
from diagrams.azure.identity import EntraManagedIdentities, Users
from diagrams.azure.integration import ServiceBus
from diagrams.azure.managementgovernance import Policy
from diagrams.azure.network import ExpressrouteCircuits, LoadBalancers, PrivateEndpoint, RouteTables
from diagrams.azure.networking import (
    Bastions,
    DNSPrivateResolver,
    VirtualNetworkGateways,
    VirtualRouter,
)
from diagrams.azure.other import ArcKubernetes, AzureVirtualDesktop, DataCollectionRules
from diagrams.azure.security import KeyVaults, Sentinel
from diagrams.azure.storage import DataLakeStorage
from diagrams.custom import Custom
from diagrams.generic.network import Firewall, Router, Switch
from diagrams.onprem.compute import Server
from diagrams.onprem.network import Internet
from diagrams.onprem.queue import Kafka

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "..", "images")
CAR = os.path.join(HERE, "icons", "race-car.png")

# FortiGate nodes use the official FortiGate icon when it is present
# (download it from Fortinet's icon library and save it as
# icons/fortigate.png); otherwise a neutral firewall-appliance icon.
_FGT_OFFICIAL = os.path.join(HERE, "icons", "fortigate.png")
_FGT_NEUTRAL = os.path.join(HERE, "icons", "ngfw-appliance.png")
FGT_ICON = _FGT_OFFICIAL if os.path.exists(_FGT_OFFICIAL) else _FGT_NEUTRAL


def FortiGate(label):
    return Custom(label, FGT_ICON)
os.makedirs(OUT, exist_ok=True)

TEAM = "#0078D4"   # Team / Chassis domain
PU = "#D9822B"     # PU supplier domain
BIO = "#8E44AD"    # GDPR Art. 9
GREY = "#6B7280"
DENY = "#C0392B"

GRAPH = {
    "fontsize": "22",
    "fontname": "Helvetica",
    "pad": "0.4",
    "nodesep": "0.55",
    "ranksep": "0.9",
    "splines": "spline",
    "bgcolor": "white",
}
NODE = {"fontsize": "12", "fontname": "Helvetica"}


def cluster_style(color, fill):
    return {
        "bgcolor": fill,
        "pencolor": color,
        "penwidth": "2",
        "fontsize": "15",
        "fontname": "Helvetica-Bold",
        "fontcolor": color,
        "margin": "16",
    }


def inner(color):
    """Nested cluster: white fill, thin coloured border."""
    return {
        "bgcolor": "white",
        "pencolor": color,
        "penwidth": "1.2",
        "style": "rounded",
        "fontsize": "13",
        "fontname": "Helvetica",
        "fontcolor": color,
        "margin": "14",
    }


def team(label=""):
    return Edge(color=TEAM, penwidth="2", label=label, fontcolor=TEAM, fontsize="11")


def pu(label=""):
    return Edge(color=PU, penwidth="2", label=label, fontcolor=PU, fontsize="11")


def grey(label="", style="solid"):
    return Edge(color=GREY, style=style, label=label, fontcolor=GREY, fontsize="11")


# ============================================================ 1. Overview

def overview():
    with Diagram(
        "LA MACCHINA — hybrid telemetry architecture (v1.6)",
        filename=os.path.join(OUT, "01-overview"),
        show=False,
        direction="LR",
        graph_attr=GRAPH,
        node_attr=NODE,
    ):
        with Cluster("Race cars (x2)", graph_attr=cluster_style(GREY, "#F7F7F7")):
            car = Custom("FIA SECU\n~1.1M pts/s per car\ncar -> pit only", CAR)

        with Cluster("Trackside garage  10.10.0.0/16", graph_attr=cluster_style(GREY, "#FAFAFA")):
            rf = Router("RF receiver\n(FOM/FIA)")
            splitter = Server("Telemetry splitter\nVRF-SHARED\n(Rust, dual-signed)")
            with Cluster("VRF-CHASSIS", graph_attr=cluster_style(TEAM, "#EEF5FC")):
                ch_edge = ArcKubernetes("Chassis edge\nK3s + Redpanda\npit wall < 15 ms")
            with Cluster("VRF-PU", graph_attr=cluster_style(PU, "#FDF3E9")):
                pu_edge = ArcKubernetes("PU edge (1U)\nRedpanda + forwarder")
            with Cluster("VRF-BIO", graph_attr=cluster_style(BIO, "#F5EEF8")):
                bio = Server("FIA medical\nArt. 9 enclave")
            fgt_track = FortiGate("FortiGate 200G\nFGCP HA, SD-WAN")

        with Cluster("WAN (3 links, IPsec IKEv2)", graph_attr=cluster_style(GREY, "#FAFAFA")):
            wan = Internet("FOM fiber / DIA\nStarlink-5G")

        with Cluster("Microsoft Azure — westeurope", graph_attr=cluster_style(GREY, "#FFFFFF")):
            with Cluster("Team domain", graph_attr=cluster_style(TEAM, "#EEF5FC")):
                with Cluster('Team hub  10.100.0.0/22', graph_attr=inner(TEAM)):
                    pair_a = FortiGate("FortiGate-VM\nPair A (FGSP)")
                    rs = VirtualRouter("Route Server")
                    ergw = VirtualNetworkGateways("ExpressRoute GW")
                with Cluster('Spoke 1 — Data  10.100.16.0/20', graph_attr=inner(TEAM)):
                    data = EventHubs("Event Hubs\nService Bus\nADX, ADLS, SQL")
                with Cluster('Spoke 2 — Compute  10.100.32.0/20', graph_attr=inner(TEAM)):
                    aks = KubernetesServices("AKS (private)\nBatch, ML")
            with Cluster("PU domain (sub-bb-prod-pu-isolated)", graph_attr=cluster_style(PU, "#FDF3E9")):
                with Cluster('PU hub  10.100.52.0/23', graph_attr=inner(PU)):
                    pair_b = FortiGate("FortiGate-VM\nPair B (FGSP)")
                with Cluster('Spoke 3 — PU  10.100.48.0/22', graph_attr=inner(PU)):
                    pu_data = EventHubs("PU Event Hubs\nADX, ADLS, AVD")
            with Cluster("Management", graph_attr=cluster_style(GREY, "#F7F7F7")):
                sentinel = Sentinel("Sentinel")

        with Cluster("Remote sites", graph_attr=cluster_style(GREY, "#FAFAFA")):
            hq = Server("Blue Boar HQ\n10.20.0.0/16\nCFD on-prem (ATR)")
            pu_hq = Server("PU supplier HQ\n10.30.0.0/20")

        car >> grey("RF multicast") >> rf >> grey() >> splitter
        splitter >> team("CHASSIS_ONLY\n+ SHARED") >> ch_edge
        splitter >> pu("PU_ONLY\n+ SHARED") >> pu_edge
        splitter >> Edge(color=BIO, penwidth="2", label="BIOMETRIC", fontcolor=BIO, fontsize="11") >> bio

        ch_edge >> team() >> fgt_track
        pu_edge >> pu() >> fgt_track
        fgt_track >> grey() >> wan

        wan >> team("IPsec Chassis") >> pair_a
        wan >> pu("IPsec PU") >> pair_b

        pair_a >> team() >> data
        pair_a >> team() >> aks
        pair_a - grey("BGP") - rs
        rs - grey() - ergw
        ergw - team("ExpressRoute") - hq

        pair_b >> pu() >> pu_data
        pu_hq >> pu("IPsec + ZTNA\nEntra B2B") >> pair_b

        pair_a - Edge(color=DENY, style="dashed", penwidth="2", label="no peering\nno routing", fontcolor=DENY, fontsize="11") - pair_b
        pair_a >> grey("logs", "dashed") >> sentinel
        pair_b >> grey("logs via PU workspace\n(cross-workspace query)", "dashed") >> sentinel


# ============================================================ 2. Team domain

def team_domain():
    with Diagram(
        "Team domain — hub, spokes and traffic paths",
        filename=os.path.join(OUT, "02-team-domain"),
        show=False,
        direction="LR",
        graph_attr=GRAPH,
        node_attr=NODE,
    ):
        with Cluster("Inbound", graph_attr=cluster_style(GREY, "#FAFAFA")):
            track = FortiGate("Trackside FortiGate\nVRF-CHASSIS")
            hq = Server("Blue Boar HQ\nASN 65020")
            er = ExpressrouteCircuits("ExpressRoute\ncircuit")

        with Cluster("Team hub  vnet-bb-hub-weu  10.100.0.0/22  (sub-bb-connectivity)", graph_attr=cluster_style(TEAM, "#EEF5FC")):
            elb = LoadBalancers("External LB\nUDP 500/4500")
            ergw = VirtualNetworkGateways("ER Gateway\nErGw2AZ")
            gw_rt = RouteTables("GatewaySubnet UDR\nspokes -> .0.196")
            with Cluster('FortiGate-VM Pair A  ASN 65100', graph_attr=inner(TEAM)):
                fgt1 = FortiGate("FG-1 (AZ1)")
                fgt2 = FortiGate("FG-2 (AZ2)")
            ilb = LoadBalancers("Internal LB\nHA Ports .0.196")
            rs = VirtualRouter("Route Server\nASN 65515")
            dns = DNSPrivateResolver("DNS Private Resolver\n10.100.1.68")
            bastion = Bastions("Bastion Premium")

        with Cluster("Spoke 1 — Data  10.100.16.0/20  (sub-bb-prod-data)", graph_attr=cluster_style(TEAM, "#F5F9FE")):
            rt1 = RouteTables("0/0 + 10.100/16\n-> Pair A ILB")
            pe1 = PrivateEndpoint("snet-data-pe")
            eh = EventHubs("Event Hubs\neh-telemetry-chassis")
            sb = ServiceBus("Service Bus\nsbt-race-events")
            adx = DataExplorerClusters("ADX\nqueued ingestion")
            lake = DataLakeStorage("ADLS Gen2\nbronze/silver/gold\nWORM audit")
            sql = SQLDatabases("Azure SQL\nmetadata")
            kv = KeyVaults("Key Vault")

        with Cluster("Spoke 2 — Compute  10.100.32.0/20  (sub-bb-prod-compute)", graph_attr=cluster_style(TEAM, "#F5F9FE")):
            rt2 = RouteTables("0/0 + 10.100/16\n-> Pair A ILB")
            aks = KubernetesServices("AKS private\nCilium, Workload ID")
            acr = ContainerRegistries("ACR Premium")
            batch = BatchAccounts("Batch\nMonte Carlo")

        track >> team("IPsec") >> elb >> team() >> [fgt1, fgt2]
        hq >> team() >> er >> team() >> ergw >> grey() >> gw_rt >> grey() >> ilb
        [fgt1, fgt2] - grey("eBGP") - rs
        rs - grey("branch-to-branch") - ergw
        [fgt1, fgt2] >> team() >> ilb
        ilb >> team("inspected +\nSNAT to PEs") >> pe1
        pe1 >> team() >> [eh, sb, adx, lake, sql, kv]
        rt1 >> grey(style="dotted") >> ilb
        rt2 >> grey(style="dotted") >> ilb
        aks >> team("FW-04 via Pair A") >> ilb
        aks - grey() - acr
        aks - grey() - batch
        dns - grey("privatelink.* zones", "dotted") - pe1
        bastion >> grey("break-glass", "dashed") >> fgt1


# ============================================================ 3. PU domain

def pu_domain():
    with Diagram(
        "PU domain — isolated hub, Spoke 3 and logging with no L3 bridge",
        filename=os.path.join(OUT, "03-pu-domain"),
        show=False,
        direction="LR",
        graph_attr=GRAPH,
        node_attr=NODE,
    ):
        with Cluster("PU sources", graph_attr=cluster_style(GREY, "#FAFAFA")):
            track = FortiGate("Trackside FortiGate\nVRF-PU")
            pu_hq = Server("PU supplier HQ\nASN 65030")
            engineers = Users("PU engineers\nEntra B2B guests")

        with Cluster("PU hub  vnet-bb-pu-hub-weu  10.100.52.0/23  (sub-bb-prod-pu-isolated)", graph_attr=cluster_style(PU, "#FDF3E9")):
            elb = LoadBalancers("External LB\nUDP 500/4500")
            with Cluster('FortiGate-VM Pair B  ASN 65101  (no Route Server)', graph_attr=inner(PU)):
                fgt1 = FortiGate("PU-FG1")
                fgt2 = FortiGate("PU-FG2")
            ilb = LoadBalancers("Internal LB\nHA Ports .52.68")
            dns = DNSPrivateResolver("PU DNS Resolver\n10.100.52.164")
            bastion = Bastions("PU Bastion\nStandard")
            with Cluster('Logging (FW-11b)', graph_attr=inner(PU)):
                collector = VM("Log collector\nrsyslog TLS 6514 + AMA\n10.100.53.4")
                ampls = PrivateEndpoint("AMPLS PE\nsnet-pu-hub-pe")
                dcr = DataCollectionRules("DCE + DCR\nsyslog")
                law = LogAnalyticsWorkspaces("law-bb-pu-weu\nprivate ingestion only")

        with Cluster("Spoke 3 — PU  vnet-bb-pu-weu  10.100.48.0/22", graph_attr=cluster_style(PU, "#FEF8F2")):
            rt = RouteTables("0/0 + Team/HQ CIDRs\n-> Pair B (FW-98)\nAVD: 10.100.48.0/24 -> Pair B")
            avd = AzureVirtualDesktop("AVD (pooled)\nno clipboard/USB/print")
            pe = PrivateEndpoint("snet-pu-pe")
            eh = EventHubs("eh-telemetry-pu")
            adx = DataExplorerClusters("adx-bb-pu-weu")
            lake = DataLakeStorage("stbbpuweu")
            kv = KeyVaults("Key Vault / Managed HSM\ncross-tenant CMK")

        with Cluster("Team side (sub-bb-management)", graph_attr=cluster_style(TEAM, "#EEF5FC")):
            sentinel = Sentinel("Microsoft Sentinel\ncross-workspace rules")

        track >> pu("IPsec") >> elb
        pu_hq >> pu("IPsec") >> elb
        elb >> pu() >> [fgt1, fgt2] >> pu() >> ilb
        engineers >> pu("Conditional Access\nphishing-resistant MFA") >> avd
        avd >> pu("FW-08") >> rt >> grey(style="dotted") >> ilb
        ilb >> pu("SNAT to PEs") >> pe >> pu() >> [eh, adx, lake, kv]
        [fgt1, fgt2] >> pu("syslog TLS") >> collector >> pu() >> ampls >> pu() >> dcr >> pu() >> law
        law >> Edge(color=TEAM, style="dashed", penwidth="2", label="Log Analytics Reader\n(query only, no network path)", fontcolor=TEAM, fontsize="11") >> sentinel
        bastion >> grey("break-glass", "dashed") >> [fgt1, collector]
        dns - grey("PU privatelink.* zones\n(incl. Azure Monitor)", "dotted") - pe


# ============================================================ 4. Telemetry data flow

def data_flow():
    with Diagram(
        "Telemetry data flow — from the car to strategy and the lake",
        filename=os.path.join(OUT, "04-telemetry-dataflow"),
        show=False,
        direction="LR",
        graph_attr=GRAPH,
        node_attr=NODE,
    ):
        car = Custom("SECU\n2.2M pts/s (2 cars)", CAR)
        with Cluster("Trackside (offline-first)", graph_attr=cluster_style(GREY, "#FAFAFA")):
            splitter = Server("Splitter")
            redpanda = Kafka("Redpanda\nNVMe ring buffer 72h")
            pitwall = Server("Pit wall / ATLAS\n< 15 ms")
            fwd = ArcKubernetes("Edge forwarder\n50 ms batches\nProtobuf + delta + LZ4\nArc Workload Identity")

        with Cluster("Spoke 1 — Data", graph_attr=cluster_style(TEAM, "#EEF5FC")):
            eh = EventHubs("Event Hubs Premium\nKafka 9093, 32 partitions")
            sb = ServiceBus("Service Bus Premium\nSAFETY_CAR, LAP_COMPLETE...")
            adx = DataExplorerClusters("ADX\n30 d hot / 90 d")
            lake = DataLakeStorage("ADLS Gen2\nParquet, 5 y")

        with Cluster("Spoke 2 — Compute", graph_attr=cluster_style(TEAM, "#EEF5FC")):
            decoder = KubernetesServices("AKS npstream\ndecoder + virtual sensors")
            orch = KubernetesServices("AKS npapps\nstrategy orchestrator")
            jobs = KubernetesServices("Urgent AKS Jobs\n< 2 s")
            batch = BatchAccounts("Azure Batch\nmillions of runs")

        car >> grey("RF") >> splitter >> grey() >> redpanda
        redpanda >> grey() >> pitwall
        redpanda >> grey() >> fwd
        fwd >> team("live AF31\n+ throttled backfill AF11\n120-180 ms EU") >> eh
        eh >> team() >> decoder
        decoder >> team("queued ingestion\n15-30 s p95") >> adx
        adx >> team("continuous export\nevery 15 min") >> lake
        decoder >> team("live frames") >> orch
        sb >> team("control events") >> orch
        orch >> team() >> jobs
        orch >> team() >> batch


# ============================================================ 5. Governance

def governance():
    with Diagram(
        "Management groups, subscriptions and policy guardrails",
        filename=os.path.join(OUT, "05-governance"),
        show=False,
        direction="TB",
        graph_attr={**GRAPH, "ranksep": "0.8", "nodesep": "0.45"},
        node_attr=NODE,
    ):
        root_pol = Policy("Deny public PaaS\nAllowed locations\nRequired FinOps tags")
        root = ManagementGroups("mg-blueboar-root")

        mg_platform = ManagementGroups("mg-platform")
        mg_team = ManagementGroups("mg-landingzones-team")
        mg_partner = ManagementGroups("mg-landingzones-partner")

        b2 = Policy("B2: no peering\ninto the PU subscription")
        b1 = Policy("B1: peer only with\nPU hub / Spoke 3")

        with Cluster("TEAM / SHARED_SPLIT", graph_attr=cluster_style(GREY, "#F7F7F7")):
            conn = Subscriptions("sub-bb-connectivity\n(TEAM)")
            mgmt = Subscriptions("sub-bb-management\n(SHARED_SPLIT)")
            ident = Subscriptions("sub-bb-identity\n(SHARED_SPLIT)")
        with Cluster("TEAM cost cap", graph_attr=cluster_style(TEAM, "#EEF5FC")):
            sdata = Subscriptions("sub-bb-prod-data")
            scomp = Subscriptions("sub-bb-prod-compute")
            snon = Subscriptions("sub-bb-nonprod")
        with Cluster("PU cost cap", graph_attr=cluster_style(PU, "#FDF3E9")):
            spu = Subscriptions("sub-bb-prod-pu-isolated")

        pip = Policy("No public IPs in\nspoke resource groups")

        root_pol >> grey("assigned", "dashed") >> root
        root >> grey() >> [mg_platform, mg_team, mg_partner]
        mg_platform >> grey() >> [conn, mgmt, ident]
        mg_team >> grey() >> [sdata, scomp, snon]
        mg_partner >> grey() >> spu
        b2 >> Edge(color=TEAM, style="dashed", label="assigned", fontcolor=TEAM, fontsize="11") >> [mg_platform, mg_team]
        b1 >> Edge(color=PU, style="dashed", label="assigned", fontcolor=PU, fontsize="11") >> mg_partner
        [sdata, scomp, spu] << grey("spoke RGs only", "dashed") << pip


if __name__ == "__main__":
    overview()
    team_domain()
    pu_domain()
    data_flow()
    governance()
    print("diagrams written to", os.path.normpath(OUT))
