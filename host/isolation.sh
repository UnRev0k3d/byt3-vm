#!/bin/bash
# Isolate the Windows analysis VM and prove it, from the Linux host.
#
#   isolation.sh check WINDOWS_VM [SERVER_VM]   read only: is it really cut off? exit 0 = yes
#   isolation.sh on    WINDOWS_VM [SERVER_VM]   put both on the internal network, then check
#   isolation.sh off   WINDOWS_VM               back to NAT (internet). Never with an infected VM
#   isolation.sh manage-on|manage-off SERVER_VM connect or cut the server's second card (SSH, pcap copies)
#
# This looks at the VirtualBox side. Inside Windows run test-isolation.ps1 as well.
# LAB_NET changes the network name (default malnet).
set -uo pipefail
NET="${LAB_NET:-malnet}"; ACTION="${1:-}"; WIN="${2:-}"; SRV="${3:-}"
usage() { sed -n '2,11p' "$0" | sed 's/^# \{0,1\}//'; exit 2; }
[ -n "$WIN" ] || usage
command -v VBoxManage >/dev/null || { echo "VBoxManage not found"; exit 2; }
info() { VBoxManage showvminfo "$1" --machinereadable 2>/dev/null; }
val() { sed -n "s/^\"\{0,1\}$2\"\{0,1\}=\"\{0,1\}\([^\"]*\)\"\{0,1\}\$/\1/p" <<<"$1" | head -1; }
state() { val "$(info "$1")" VMState; }
for vm in "$WIN" ${SRV:+"$SRV"}; do [ -n "$(info "$vm")" ] || { echo "no such VM: $vm"; exit 2; }; done

BAD=0
ok() { echo "  ok: $1"; }
bad() { echo "  FAILED: $1"; BAD=$((BAD + 1)); }
# VM, how a card may be connected, extra: the first card must be internal, others absent or unplugged
check_cards() {
  local i kind net cable n=0
  for i in 1 2 3 4 5 6 7 8; do
    kind="$(val "$2" "nic$i")"; [ -z "$kind" ] || [ "$kind" = none ] && continue
    net="$(val "$2" "intnet$i")"; cable="$(val "$2" "cableconnected$i")"
    if [ "$kind" = intnet ] && [ "$net" = "$NET" ]; then n=$((n + 1))
    elif [ "$cable" = off ]; then ok "$1: card $i ($kind) is unplugged"
    else bad "$1: card $i is connected to '$kind${net:+ $net}'"; fi
  done
  [ $n -ge 1 ] && ok "$1: connected to the internal network $NET" || bad "$1: no card on $NET"
}
check() {
  local I vm k
  echo "[$WIN]"; I="$(info "$WIN")"
  check_cards "$WIN" "$I"
  for k in clipboard draganddrop; do [ "$(val "$I" $k)" = disabled ] && ok "$k is off" || bad "$k is '$(val "$I" $k)'"; done
  grep -q '^SharedFolder' <<<"$I" && bad "shared folders: $(sed -n 's/^SharedFolderPath[^=]*=//p' <<<"$I" | xargs)" || ok "no shared folders"
  grep -q '^USBFilterActive[0-9]*="on"' <<<"$I" && bad "a USB filter can hand host devices to the VM" || ok "no USB device filters"
  [ "$(val "$I" vrde)" = on ] && bad "remote display (VRDE) is on" || ok "remote display is off"
  if [ -n "$SRV" ]; then echo "[$SRV]"; check_cards "$SRV" "$(info "$SRV")"; fi
  echo "[network $NET]"
  VBoxManage list dhcpservers | grep -qE "^NetworkName: +$NET\$" && bad "VirtualBox runs a DHCP server on $NET" || ok "VirtualBox adds nothing to it"
  while read -r vm; do
    [ "$vm" = "$WIN" ] || [ "$vm" = "$SRV" ] && continue
    grep -q "^intnet[0-9]*=\"$NET\"" <<<"$(info "$vm")" && bad "another VM is on it: $vm"
  done < <(VBoxManage list vms | sed 's/^"\(.*\)" {.*/\1/')
  echo
  if [ $BAD = 0 ]; then echo "ISOLATED on the VirtualBox side. Now run test-isolation.ps1 inside Windows."
  else echo "NOT ISOLATED: $BAD problem(s). Do not run a sample."; fi
  [ $BAD = 0 ]
}
# works for a running or a powered off VM
card() {
  case "$(state "$1")" in
    running) VBoxManage controlvm "$1" "nic$2" "${@:3}";;
    poweroff | aborted) if [ "$3" = intnet ]; then VBoxManage modifyvm "$1" "--nic$2" intnet "--intnet$2" "$4"; else VBoxManage modifyvm "$1" "--nic$2" "$3"; fi;;
    *) echo "$1 is $(state "$1"): start it or shut it down first"; exit 1;;
  esac
}
cable() {
  if [ "$(state "$1")" = running ]; then VBoxManage controlvm "$1" "setlinkstate$2" "$3"; else VBoxManage modifyvm "$1" "--cableconnected$2" "$3"; fi
}
case "$ACTION" in
  check) check;;
  on) card "$WIN" 1 intnet "$NET"; [ -z "$SRV" ] || card "$SRV" 1 intnet "$NET"; check;;
  off) card "$WIN" 1 nat; echo "$WIN is on NAT: it can reach the internet. Inside Windows run: network.ps1 -Online";;
  manage-on) cable "$WIN" 2 on; echo "$WIN: second card connected. Shut the infected Windows down first, and run manage-off afterwards.";;
  manage-off) cable "$WIN" 2 off; echo "$WIN: second card unplugged";;
  *) usage;;
esac
