#!/usr/bin/env bash
# ==============================================================================
# scripts/linux/setup_macvlan_shim.sh
# Production Linux setup for 5+ separate modem LANs using IEEE 802.1Q VLANs,
# Docker macvlan networks, and host macvlan-shim interfaces so the host gateway
# can communicate directly with every HA macvlan container even when all modems
# share identical 192.168.1.0/24 subnets.
# ==============================================================================
set -euo pipefail

# Format per entry: "HOUSE_ID|PARENT_IFACE|VLAN_ID|SUBNET|SHIM_IP|CONTAINER_IP"
# Example with 1 trunk NIC (eth0) + 5 VLANs on a managed switch:
#   floor1|eth0|10|192.168.1.0/24|192.168.1.240|192.168.1.241
# Example with 5 separate USB/PCIe NICs (eth1..eth5, VLAN_ID=0):
#   floor1|eth1|0|192.168.1.0/24|192.168.1.240|192.168.1.241
HOUSES=(
  "floor1|eth0|10|192.168.1.0/24|192.168.1.240|192.168.1.241"
  "floor2|eth0|20|192.168.1.0/24|192.168.1.240|192.168.1.242"
  "floor3|eth0|30|192.168.1.0/24|192.168.1.240|192.168.1.243"
  "floor4|eth0|40|192.168.1.0/24|192.168.1.240|192.168.1.244"
  "floor5|eth0|50|192.168.1.0/24|192.168.1.240|192.168.1.245"
)

if [[ $EUID -ne 0 ]]; then
  echo "[!] Run as root (sudo $0)"
  exit 1
fi

modprobe 8021q || true

for entry in "${HOUSES[@]}"; do
  IFS='|' read -r HOUSE_ID PHYS_IFACE VLAN_ID SUBNET SHIM_IP CONTAINER_IP <<< "$entry"

  PARENT_IFACE="$PHYS_IFACE"
  if [[ "$VLAN_ID" != "0" && -n "$VLAN_ID" ]]; then
    PARENT_IFACE="${PHYS_IFACE}.${VLAN_ID}"
    if ! ip link show "$PARENT_IFACE" &>/dev/null; then
      echo "[+] Creating VLAN interface $PARENT_IFACE on $PHYS_IFACE..."
      ip link add link "$PHYS_IFACE" name "$PARENT_IFACE" type vlan id "$VLAN_ID"
    fi
    ip link set "$PHYS_IFACE" up
    ip link set "$PARENT_IFACE" up
  else
    ip link set "$PARENT_IFACE" up
  fi

  SHIM_IFACE="shim_${HOUSE_ID}"
  if ip link show "$SHIM_IFACE" &>/dev/null; then
    ip link del "$SHIM_IFACE"
  fi

  echo "[+] Creating macvlan shim $SHIM_IFACE -> parent=$PARENT_IFACE ($SHIM_IP -> $CONTAINER_IP)"
  ip link add "$SHIM_IFACE" link "$PARENT_IFACE" type macvlan mode bridge
  ip addr add "${SHIM_IP}/32" dev "$SHIM_IFACE"
  ip link set "$SHIM_IFACE" up

  # Route traffic for this house's static HA container IP directly out of its dedicated shim
  ip route replace "${CONTAINER_IP}/32" dev "$SHIM_IFACE"
done

echo "[✓] All macvlan VLANs, shims, and host->container routes configured."
