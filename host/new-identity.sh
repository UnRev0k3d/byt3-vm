#!/bin/bash
# Give a VirtualBox VM a new, consistent hardware identity. Different on each run.
# Runs on the host, with the VM powered off.
#
#   ./new-identity.sh VM [--profile dell|hp|lenovo|asus|acer|msi] [--kind desktop|laptop] [--disk-gb N] [--keep-paravirt] [--dry-run]
#   ./new-identity.sh VM --show      current overrides
#   ./new-identity.sh VM --revert    back to VirtualBox defaults
#
# --disk-gb N       grow the virtual disk (many samples distrust disks under 80 GB)
# --keep-paravirt   keep VirtualBox's Hyper-V interface: faster, but shows a hypervisor
set -euo pipefail
die() { echo "error: $*" >&2; exit 1; }
VM="${1:-}"; [ -n "$VM" ] || { sed -n '2,13p' "$0"; exit 1; }; shift
PROFILE=""; MODE=apply; DRY=""; DISKGB=""; PARAVIRT=none; KIND=""
while [ $# -gt 0 ]; do case "$1" in
  --profile) PROFILE="${2:-}"; shift 2 || die "--profile needs a value";;
  --kind) KIND="${2:-}"; shift 2 || die "--kind needs desktop or laptop";;
  --dry-run) DRY=1; shift;;
  --keep-paravirt) PARAVIRT=default; shift;;
  --disk-gb) DISKGB="${2:-}"; [[ "$DISKGB" =~ ^[0-9]+$ ]] || die "--disk-gb needs a number"; shift 2;;
  --show) MODE=show; shift;;
  --revert) MODE=revert; shift;;
  *) die "unknown option $1";;
esac; done
INFO="$(VBoxManage showvminfo "$VM" --machinereadable)" || die "no such VM: $VM"
get() { sed -n "s/^\"\?$1\"\?=\"\?\([^\"]*\)\"\?$/\1/p" <<<"$INFO" | head -1; }

overrides() { VBoxManage getextradata "$VM" enumerate |
  sed -n 's/^Key: \(VBoxInternal\/Devices\/\(pcbios\|efi\|ahci\|acpi\)\/0\/Config\/[^,]*\), Value: \(.*\)$/\1\t\3/p'; }
if [ $MODE = show ]; then overrides; echo "MAC: $(get macaddress1)"; exit; fi

case "$(get VMState)" in poweroff|aborted) ;; *) die "power off '$VM' first (state: $(get VMState))";; esac
run() { if [ -n "$DRY" ]; then printf '%q ' "$@"; echo; else "$@"; fi; }
if [ $MODE = revert ]; then
  overrides | cut -f1 | while read -r k; do run VBoxManage setextradata "$VM" "$k"; done
  run VBoxManage modifyvm "$VM" --macaddress1 auto --paravirtprovider default
  echo "reverted"; exit
fi

pick() { local a=("$@"); echo "${a[RANDOM % ${#a[@]}]}"; }
rnd() { local out; out="$(LC_ALL=C tr -dc "$1" < <(head -c 4096 /dev/urandom))"; echo "${out:0:$2}"; }
PROFILES=(dell hp lenovo asus acer msi)
[ -n "$PROFILE" ] || PROFILE="$(pick "${PROFILES[@]}")"
# VirtualBox passes the host battery to the VM, so a laptop host needs a laptop model
if [ -z "$KIND" ]; then KIND=desktop; compgen -G '/sys/class/power_supply/BAT*' >/dev/null && KIND=laptop; fi
CHASSISTYPE=3; [ $KIND = laptop ] && CHASSISTYPE=10
BOARDVER="$(pick 1.0 A00 A01 "Not Specified")"; dellid() { echo "0$(rnd B-DF-HJ-NP-TV-Z0-9 5)"; }

case "$PROFILE-$KIND" in
dell-desktop)   PRODUCT="$(pick "OptiPlex 7060" "OptiPlex 7070" "OptiPlex 5070" "OptiPlex 3070" "Precision 3630 Tower" "Vostro 3670" "Inspiron 3670")";;
dell-laptop)    PRODUCT="$(pick "Latitude 5400" "Latitude 5490" "Latitude 7490" "Latitude 3500" "Inspiron 3593" "Inspiron 5570" "Vostro 3580" "XPS 13 9370")";;
hp-desktop)     IFS='|' read -r PRODUCT BOARD < <(pick "HP EliteDesk 800 G4 SFF|83E1" "HP ProDesk 600 G4 SFF|83EF" "HP ProDesk 400 G5 SFF|83F2");;
hp-laptop)      IFS='|' read -r PRODUCT BOARD < <(pick "HP EliteBook 840 G5|83B2" "HP ProBook 450 G6|8538" "HP ProBook 440 G5|837D" "HP EliteBook 830 G5|83B3");;
lenovo-desktop) IFS='|' read -r PRODUCT BOARD FAMILY < <(pick "10ST001QUS|3132|ThinkCentre M720s" "10T7004LUS|3136|ThinkCentre M720q" "10SUS02A00|3132|ThinkCentre M720s");;
lenovo-laptop)  IFS='|' read -r PRODUCT BOARD FAMILY < <(pick "20L5000UUS|20L5000UUS|ThinkPad T480" "20N2000RUS|20N2000RUS|ThinkPad T490" "20KS003NUS|20KS003NUS|ThinkPad E580" "20LS0015US|20LS0015US|ThinkPad L480");;
asus-desktop)   PRODUCT="System Product Name"; BOARD="$(pick "PRIME B365M-A" "PRIME H310M-E R2.0" "TUF Z390-PLUS GAMING" "PRIME B460M-A")";;
asus-laptop)    BOARD="$(pick X512FA X509JA X515EA X412FA)"; PRODUCT="VivoBook_ASUSLaptop ${BOARD}_$BOARD";;
acer-desktop)   IFS='|' read -r PRODUCT BOARD < <(pick "Aspire TC-865|Aspire TC-865(IS B360)" "Veriton X4660G|Veriton X4660G" "Aspire TC-885|Aspire TC-885");;
acer-laptop)    IFS='|' read -r PRODUCT BOARD < <(pick "Aspire A515-54|Doc_WC" "Aspire A315-55G|Sleepy_CM" "Swift SF314-57|Floris_IL" "Aspire A514-52|Doc_WC");;
msi-desktop)    IFS='|' read -r PRODUCT BOARD < <(pick "MS-7B23|B360M PRO-VD (MS-7B23)" "MS-7B98|Z390-A PRO (MS-7B98)" "MS-7C09|H310M PRO-VDH PLUS (MS-7C09)");;
msi-laptop)     IFS='|' read -r PRODUCT BOARD < <(pick "GF63 Thin 9SC|MS-16R3" "GF75 Thin 9SC|MS-17F2" "Modern 14 A10M|MS-14D1" "GL63 8RC|MS-16P6");;
*) die "profile must be one of: ${PROFILES[*]}, kind desktop or laptop";;
esac
case "$PROFILE" in
dell)
  VENDOR="Dell Inc."; BIOSVENDOR="$VENDOR"; ACPI="DELL  "; BOARD="$(dellid)"; FAMILY="${PRODUCT%% *}"
  SERIAL="$(rnd 'B-DF-HJ-NP-TV-Z0-9' 7)"; BIOSVER="1.$((RANDOM % 20 + 5)).$((RANDOM % 4))"
  BOARDSERIAL="/$SERIAL/CNFCW00$(rnd '0-9A-F' 7)/"; SKU="$(rnd '0-9A-F' 4)";;
hp)
  VENDOR="HP"; BIOSVENDOR="HP"; ACPI="HPQOEM"; FAMILY="103C_5336AN HP ${PRODUCT:3:9}"
  SERIAL="$(pick CZC MXL 5CD 5CG)$(pick 8 9 0)$(rnd '0-9' 3)$(rnd 'A-Z0-9' 3)"; BIOSVER="Q$(rnd '0-9' 2) Ver. 01.$((RANDOM % 25 + 10)).00"
  BOARDSERIAL="P$(rnd 'A-Z' 4)00$(rnd 'A-Z0-9' 7)"; SKU="$(rnd '0-9' 1)$(rnd 'A-Z' 2)$(rnd '0-9' 2)EA#AB$(pick A B V D)";;
lenovo)
  VENDOR="LENOVO"; BIOSVENDOR="LENOVO"; ACPI="LENOVO"; SERIAL="$(pick MJ PC PF)$(rnd '0-9A-Z' 6)"
  BIOSVER="$(if [ $KIND = laptop ]; then echo "N2$(rnd 'A-Z' 1)ET$((RANDOM % 50 + 20))W (1.$((RANDOM % 40 + 10)) )"; else echo "M1UKT$((RANDOM % 40 + 30))A"; fi)"
  BOARDSERIAL="L1HF$(rnd '0-9A-Z' 7)"; SKU="LENOVO_MT_${PRODUCT:0:4}_BU_Think_FM_$FAMILY";;
asus)
  VENDOR="ASUSTeK COMPUTER INC."; BIOSVENDOR="American Megatrends Inc."; ACPI="_ASUS_"; FAMILY="$(pick VivoBook "To be filled by O.E.M.")"
  SERIAL="$(rnd 'J-N' 1)$(rnd '0-9' 1)N0CV$(rnd '0-9A-Z' 9)"; SKU="$(pick SKU "")"
  BIOSVER="$([ $KIND = laptop ] && echo "$BOARD.3$(rnd '0-9' 2)" || echo "$((RANDOM % 2500 + 600))")"
  BOARDSERIAL="$(rnd '0-9' 15)"; [ $KIND = desktop ] && { VENDOR="System manufacturer"; SERIAL="System Serial Number"; };;
acer)
  VENDOR="Acer"; BIOSVENDOR="$([ $KIND = laptop ] && echo "Insyde Corp." || echo "American Megatrends Inc.")"; ACPI="ACRSYS"
  FAMILY="${PRODUCT%% *}"; SERIAL="NX$(rnd 'A-Z0-9' 5)$(rnd '0-9' 15)"; BIOSVER="V1.$(rnd '0-2' 1)$(rnd '0-9' 1)"; BOARDSERIAL="NB$(rnd 'A-Z0-9' 20)"; SKU="0000000000000000";;
msi)
  VENDOR="Micro-Star International Co., Ltd."; BIOSVENDOR="American Megatrends Inc."; ACPI="ALASKA"; FAMILY="$(pick GF "To be filled by O.E.M.")"
  SERIAL="9S7$(rnd '0-9A-Z' 18)"; BIOSVER="E$(rnd '0-9' 4)IMS.$(rnd '1-9' 1)$(rnd '0-9A-F' 2)"; BOARDSERIAL="07$(rnd '0-9A-Z' 14)"; SKU="$(rnd '0-9A-F' 4).1"
  [ $KIND = desktop ] && SERIAL="To be filled by O.E.M.";;
esac
BOARDVENDOR="$VENDOR"; [ "$PROFILE-$KIND" = asus-desktop ] && BOARDVENDOR="ASUSTeK COMPUTER INC."
CHASSIS="$VENDOR"; [ "$PROFILE-$KIND" = asus-desktop ] && CHASSIS="Default string"
BIOSDATE="$(printf '%02d/%02d/%d' $((RANDOM % 12 + 1)) $((RANDOM % 28 + 1)) $((RANDOM % 4 + 2019)))"
UUID="$(cat /proc/sys/kernel/random/uuid)"
# The disk model has to match the size a sample can see
CTL=""; for i in 0 1 2 3; do
  [ "$(get storagecontrollertype$i)" = IntelAhci ] && { CTL="$(get storagecontrollername$i)"; break; }
done
IMG=""; [ -n "$CTL" ] && IMG="$(grep -E "^\"$CTL-[0-9]+-0\"=" <<<"$INFO" | grep -vE 'emptydrive|"none"|\.iso"|\.viso"' | head -1 | cut -d'"' -f4)"
size_gb() { VBoxManage showmediuminfo disk "$IMG" | awk '/^Capacity:/{print int($2/1024)}'; }
if [ -n "$DISKGB" ]; then
  [ -n "$IMG" ] || die "no SATA disk to resize"
  VBoxManage snapshot "$VM" list >/dev/null 2>&1 && die "--disk-gb works only before the first snapshot"
  [ "$DISKGB" -gt "$(size_gb)" ] || die "the disk is already $(size_gb) GB, it can only grow"
  run VBoxManage modifymedium disk "$IMG" --resize $((DISKGB * 1024))
fi
GB="${DISKGB:-$([ -n "$IMG" ] && size_gb || echo 250)}"
n6="$(rnd '0-9' 6)"; h8="$(rnd '0-9A-F' 8)"
if [ "$GB" -lt 90 ]; then DISKS=("KINGSTON SV300S37A60G|603ABBF0|50026B77$h8" "OCZ-AGILITY3|2.25|OCZ-$(rnd 'A-Z0-9' 14)" "INTEL SSDSC2CT060A3|300i|CVMP$n6$(rnd '0-9A-Z' 4)60AGN")
elif [ "$GB" -lt 180 ]; then DISKS=("KINGSTON SA400S37120G|SBFKB1D1|50026B77$h8" "Samsung SSD 850 EVO 120GB|EMT02B6Q|S21UNSAG$n6$(rnd 'A-Z' 1)" "CT120BX500SSD1|M6CR013|$(rnd '0-9' 4)E$(rnd '0-9A-F' 7)")
elif [ "$GB" -lt 400 ]; then DISKS=("Samsung SSD 860 EVO 250GB|RVT04B6Q|S3YJNB0K$n6$(rnd 'A-Z' 1)" "CT250MX500SSD1|M3CR023|$(rnd '0-9' 4)E$(rnd '0-9A-F' 7)" "KINGSTON SA400S37240G|SBFKB1D1|50026B77$h8")
else DISKS=("Samsung SSD 860 EVO 500GB|RVT04B6Q|S3Z2NB0K$n6$(rnd 'A-Z' 1)" "CT500MX500SSD1|M3CR023|$(rnd '0-9' 4)E$(rnd '0-9A-F' 7)" "WDC WDS500G2B0A-00SM50|401000WD|$n6$n6"); fi
IFS='|' read -r DISK FW DSER < <(pick "${DISKS[@]}")
IFS='|' read -r DVENDOR DPRODUCT DREV < <(pick "HL-DT-ST|DVDRAM GUD1N|LG00" "PLDS|DVD-RW DU8AESH|6L61" "TSSTcorp|CDDVDW SU-208GB|D100")
# The emulated card is an Intel PRO/1000, so use prefixes registered to Intel
MAC="$(pick 001B21 A0369F 001517 90E2BA)$(rnd '0-9A-F' 6)"

FWDEV=pcbios; [[ "$(get firmware)" == EFI* ]] && FWDEV=efi
B="VBoxInternal/Devices/$FWDEV/0/Config"; A="VBoxInternal/Devices/acpi/0/Config"
set_str() { run VBoxManage setextradata "$VM" "$1" "string:$2"; }   # string: keeps numeric values as text
set_num() { run VBoxManage setextradata "$VM" "$1" "$2"; }

set_str $B/DmiBIOSVendor "$BIOSVENDOR";     set_str $B/DmiBIOSVersion "$BIOSVER"
set_str $B/DmiBIOSReleaseDate "$BIOSDATE"
set_num $B/DmiBIOSReleaseMajor $((RANDOM % 5 + 1)); set_num $B/DmiBIOSReleaseMinor $((RANDOM % 20))
set_str $B/DmiSystemVendor "$VENDOR";       set_str $B/DmiSystemProduct "$PRODUCT"
set_str $B/DmiSystemVersion "$FAMILY";      set_str $B/DmiSystemSerial "$SERIAL"
set_str $B/DmiSystemSKU "$SKU";             set_str $B/DmiSystemFamily "$FAMILY"
set_str $B/DmiSystemUuid "$UUID"
set_str $B/DmiBoardVendor "$BOARDVENDOR";   set_str $B/DmiBoardProduct "$BOARD"
set_str $B/DmiBoardVersion "$BOARDVER";           set_str $B/DmiBoardSerial "$BOARDSERIAL"
set_str $B/DmiChassisVendor "$CHASSIS";     set_num $B/DmiChassisType $CHASSISTYPE
set_str $B/DmiChassisSerial "$SERIAL"
set_str $B/DmiOEMVBoxVer "$BIOSVER";        set_str $B/DmiOEMVBoxRev "$SKU"
set_str $A/AcpiOemId "$ACPI";               set_str $A/AcpiCreatorId "INTL"
set_num $A/AcpiCreatorRev $((0x20160422))

# Name the disks on the first SATA (AHCI) controller
if [ -n "$CTL" ]; then
  while IFS='=' read -r key val; do
    port="$(sed -E 's/^"?.*-([0-9]+)-0"?$/\1/' <<<"$key")"; D="VBoxInternal/Devices/ahci/0/Config/Port$port"
    case "$val" in
      '"none"') ;;
      *emptydrive*|*.iso\"|*.viso\")
        set_str $D/ATAPIVendorId "$DVENDOR"; set_str $D/ATAPIProductId "$DPRODUCT"; set_str $D/ATAPIRevision "$DREV"
        set_str $D/ATAPISerialNumber "$(rnd 'A-Z0-9' 12)";;
      *) set_str $D/ModelNumber "$DISK"; set_str $D/FirmwareRevision "$FW"; set_str $D/SerialNumber "$DSER";;
    esac
  done < <(grep -E "^\"$CTL-[0-9]+-0\"=" <<<"$INFO")
else
  echo "warning: no SATA (AHCI) controller, disk names not changed" >&2
fi
run VBoxManage modifyvm "$VM" --macaddress1 "$MAC" --paravirtprovider "$PARAVIRT"
echo "identity: $KIND, $VENDOR $PRODUCT, serial $SERIAL, disk $DISK, MAC $MAC"
