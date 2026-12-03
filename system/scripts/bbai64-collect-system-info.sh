#!/usr/bin/env bash
# BeagleBone AI-64 diagnostic collector, v1.0
# Reads current system state. Does not install packages, change settings,
# load modules/firmware, start remote processors, or run hardware tests.
set -u
set -o pipefail
umask 077
export LC_ALL=C
export PATH=/usr/sbin:/usr/bin:/sbin:/bin

usage() {
    cat <<'HELP'
Usage: sudo bash bbai64-collect-system-info.sh [--output-dir DIR]
Collect boot, kernel, device-tree, firmware, driver, runtime PM and package
information into a timestamped .tar.gz archive. Default output: current directory.
Missing tools and inaccessible interfaces are recorded, not installed or enabled.
The archive includes current boot logs; review it before sharing.
HELP
}
outdir=$PWD
while (( $# )); do
    case "$1" in
        --output-dir) if (( $# < 2 )); then usage >&2; exit 2; fi; outdir=$2; shift 2 ;;
        -h|--help) usage; exit 0 ;;
        *) printf 'Unknown argument: %s\n' "$1" >&2; usage >&2; exit 2 ;;
    esac
done
if (( EUID != 0 )); then echo 'Run with sudo to read the kernel and boot logs.' >&2; exit 1; fi
for cmd in mktemp tar gzip sed find timeout date; do
    command -v "$cmd" >/dev/null || { echo "Required command missing: $cmd" >&2; exit 1; }
done
[[ -d $outdir && -w $outdir ]] || { echo "Output directory does not exist or is not writable: $outdir" >&2; exit 1; }
outdir=$(cd -- "$outdir" && pwd -P) || exit 1
work=$(mktemp -d "${TMPDIR:-/tmp}/bbai64-diag.XXXXXXXX") || exit 1
archive_tmp=''
cleanup() { rm -rf -- "$work"; if [[ -n $archive_tmp ]]; then rm -f -- "$archive_tmp"; fi; }
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
root=$work/bbai64-diagnostics
mkdir -p "$root"/{system,boot,kernel,devicetree,firmware,drivers,remoteproc,power,security,packages,logs,_collection} || exit 1
status=$root/_collection/status.tsv
printf 'report\tstatus\tdetail\n' > "$status"

# Best-effort filtering only. Logs and device tree may still include sensitive
# data. Do not collect credential files, private keys, process environments,
# /etc/shadow, APT auth files, or firmware binaries.
redact() {
    sed -E \
        -e 's#([[:alpha:]][[:alnum:]+.-]*://)[^/@[:space:]"<>]+@#\1[REDACTED]@#g' \
        -e 's#((password|passwd|passphrase|token|secret|api[_-]?key|access[_-]?key|client[_-]?secret)=)[^&[:space:]";]+#\1[REDACTED]#Ig' \
        -e 's#(Authorization:[[:space:]]*(Bearer|Basic)[[:space:]]+)[^[:space:]";]+#\1[REDACTED]#Ig'
}
record() { printf '%s\t%s\t%s\n' "$1" "$2" "$3" >> "$status"; }
# Capture stdout and stderr separately, with bounded execution time. A partial
# report is retained even on failure. Commands in this script are inspection only.
run() {
    local rel=$1 limit=$2 rc=0 errpath
    shift 2
    errpath="$root/_collection/${rel//\//_}.stderr"
    if ! command -v "$1" >/dev/null 2>&1; then
        printf 'Unavailable command: %s\n' "$1" > "$root/$rel"
        record "$rel" SKIP "missing command: $1"; return 0
    fi
    timeout -k 5s "${limit}s" "$@" > "$work/stdout" 2> "$work/stderr" || rc=$?
    redact < "$work/stdout" > "$root/$rel" || { record "$rel" FAIL 'output write failed'; exit 1; }
    if [[ -s $work/stderr ]]; then redact < "$work/stderr" > "$errpath"; fi
    case "$rc" in
        0) record "$rel" OK 'command completed' ;;
        124|137) record "$rel" PARTIAL "timeout or killed (exit $rc)" ;;
        *) record "$rel" PARTIAL "exit $rc; see report/stderr" ;;
    esac
}
read_file() {
    local rel=$1 src=$2
    if [[ -r $src ]]; then run "$rel" 20 cat -- "$src"; else
        printf 'Unavailable or unreadable: %s\n' "$src" > "$root/$rel"
        record "$rel" SKIP "unavailable: $src"
    fi
}
# Shell helpers are invoked in subprocesses to keep timeout protection.
inspect_devices() {
    local d attr val driver node
    for d in /sys/bus/platform/devices/*; do
        [[ -d $d ]] || continue
        driver='(unbound)'; node='(none)'
        [[ ! -L $d/driver ]] || driver=$(basename "$(readlink -f "$d/driver")")
        [[ ! -L $d/of_node ]] || node=$(readlink -f "$d/of_node")
        printf '\n[%s]\ndriver=%s\nof_node=%s\n' "${d##*/}" "$driver" "$node"
        for attr in modalias driver_override power/control power/runtime_status power/autosuspend_delay_ms; do
            if [[ -r $d/$attr ]]; then
                val=$(cat "$d/$attr" 2>/dev/null) || val='(read failed)'
                printf '%s=%s\n' "$attr" "$val"
            fi
        done
    done
}
inspect_remoteproc() {
    local d attr val found=0
    for d in /sys/class/remoteproc/remoteproc*; do
        [[ -d $d ]] || continue; found=1
        printf '\n[%s]\npath=%s\n' "${d##*/}" "$(readlink -f "$d")"
        for attr in name firmware state recovery coredump; do
            if [[ -r $d/$attr ]]; then
                val=$(cat "$d/$attr" 2>/dev/null) || val='(read failed)'
                printf '%s=%s\n' "$attr" "$val"
            fi
        done
    done
    (( found )) || { echo 'No remoteproc class devices found.'; return 3; }
}
inspect_rpmsg() {
    local d found=0
    for d in /sys/bus/rpmsg/devices/*; do
        [[ -e $d ]] || continue; found=1
        printf '%s -> %s\n' "${d##*/}" "$(readlink -f "$d")"
        [[ ! -L $d/driver ]] || printf '  driver=%s\n' "$(basename "$(readlink -f "$d/driver")")"
    done
    (( found )) || { echo 'No RPMsg bus devices found.'; return 3; }
}
inspect_power() {
    local d attr v
    for d in /sys/bus/platform/devices/*; do
        [[ -d $d/power ]] || continue
        case "${d##*/}" in
            *dss*|*dp-bridge*|*gpu*|*crypto*|*dsp*|*r5f*|*pru*|*rtu*|*system-controller*|*mailbox*|*accelerator*|*mma*|*pcie*|*dma*) ;;
            *) continue ;;
        esac
        printf '\n[%s]\n' "${d##*/}"
        for attr in control runtime_status autosuspend_delay_ms runtime_usage runtime_active_time runtime_suspended_time runtime_enabled; do
            [[ -r $d/power/$attr ]] || continue
            v=$(cat "$d/power/$attr" 2>/dev/null) || v='(read failed)'
            printf '%s=%s\n' "$attr" "$v"
        done
    done
}
inspect_apt_sources() {
    local f found=0
    for f in /etc/apt/sources.list /etc/apt/sources.list.d/*.list /etc/apt/sources.list.d/*.sources; do
        [[ -f $f && -r $f ]] || continue; found=1
        printf '\n### %s\n' "$f"; cat -- "$f"
    done
    (( found )) || { echo 'No readable APT source list found.'; return 3; }
}
inspect_dt_props() {
    local base=$1 p prop
    [[ -d $base ]] || { echo 'No live device tree directory found.'; return 3; }
    # Selected text properties only: do not read serial-number or MAC properties.
    while IFS= read -r -d '' p; do
        prop=${p##*/}
        printf '%s: ' "${p#"$base"/}"
        tr '\000' ' ' < "$p" 2>/dev/null || printf '(read failed)'
        printf '\n'
    done < <(find -H "$base" -type f \( -name compatible -o -name status -o -name model -o -name firmware-name -o -name device_type -o -name clock-names -o -name power-domain-names \) -print0 | sort -z)
}
inspect_nodes() {
    local p found=0
    for p in /dev/dri/* /dev/video* /dev/media* /dev/rpmsg* /dev/remoteproc* /dev/crypto /dev/pvr* /dev/uio*; do
        [[ -e $p ]] || continue; found=1; ls -ld -- "$p"
    done
    (( found )) || { echo 'No matching device nodes found.'; return 3; }
}
inspect_security() {
    local f
    for f in /sys/kernel/security/lsm /sys/kernel/security/lockdown /proc/sys/kernel/unprivileged_bpf_disabled /proc/sys/net/core/bpf_jit_enable /proc/sys/net/core/bpf_jit_harden /proc/sys/kernel/kptr_restrict; do
        printf '%s: ' "$f"
        if [[ -r $f ]]; then cat "$f" 2>/dev/null || printf '(read failed)\n'; else printf '(unavailable)\n'; fi
    done
    printf '\nBTF vmlinux: '; if [[ -e /sys/kernel/btf/vmlinux ]]; then ls -l /sys/kernel/btf/vmlinux; else echo absent; fi
}
inspect_boot_files() {
    local d
    for d in /boot/firmware /boot; do
        [[ -d $d ]] || continue
        printf '\n### %s\n' "$d"
        find "$d" -maxdepth 2 -type f \( -name 'Image*' -o -name '*.dtb' -o -name '*.dtbo' -o -name 'extlinux.conf' -o -name 'config-*' -o -name 'initrd*' -o -name 'tiboot3*' -o -name 'tispl*' -o -name 'u-boot*' \) -printf '%p\t%s bytes\n' | sort
    done
}
inspect_fw() {
    local d
    if [[ -d /lib/firmware ]]; then d=/lib/firmware; elif [[ -d /usr/lib/firmware ]]; then d=/usr/lib/firmware; else echo 'Firmware directory not found.'; return 3; fi
    printf 'Firmware root: %s -> %s\n' "$d" "$(readlink -f "$d")"
    # Traverse the root link only, not nested symlink targets. Names and links only.
    find -H "$d" \( -type f -o -type l \) -printf '%y\t%p\t%l\n' | sort
}
inspect_pm_debug() {
    local f
    for f in /sys/kernel/debug/pm_genpd/pm_genpd_summary /sys/kernel/debug/devices_deferred; do
        printf '\n### %s\n' "$f"
        if [[ -r $f ]]; then cat "$f" || echo '(read failed)'; else echo '(not available; debugfs is not mounted by this script)'; fi
    done
}
inspect_trace_files() {
    local f found=0
    for f in /tmp/trace-dpms.txt /tmp/trace-randr.txt /tmp/trace-dpms-rpm-disabled.txt /tmp/drm-failed.txt /tmp/drm-disabled.txt /tmp/drm-working.txt /tmp/drm-dpms-state.txt; do
        # These earlier display traces are not needed for this separate project.
        [[ ! -f $f ]] || { printf 'Existing display experiment file (not copied): %s\n' "$f"; found=1; }
    done
    (( found )) || echo 'No prior display experiment files found.'
}
export -f inspect_devices inspect_remoteproc inspect_rpmsg inspect_power inspect_apt_sources inspect_dt_props inspect_nodes inspect_security inspect_boot_files inspect_fw inspect_pm_debug inspect_trace_files

printf 'Collecting system and boot information...\n'
run system/uname.txt 10 uname -a
read_file system/os-release.txt /etc/os-release
read_file system/cpuinfo.txt /proc/cpuinfo
run system/lsblk.txt 15 lsblk -o NAME,TYPE,SIZE,FSTYPE,MOUNTPOINTS
run system/mounts.txt 15 findmnt -rn -o TARGET,SOURCE,FSTYPE,OPTIONS
run system/memory.txt 10 free -h
run system/uptime.txt 10 uptime
run system/systemd-version.txt 10 systemd --version
run system/systemd-target.txt 10 systemctl get-default
run system/failed-units.txt 15 systemctl --failed --no-pager
run system/architecture.txt 10 dpkg --print-architecture
read_file boot/cmdline.txt /proc/cmdline
read_file boot/extlinux.conf /boot/firmware/extlinux/extlinux.conf
if [[ ! -r /boot/firmware/extlinux/extlinux.conf && -r /boot/extlinux/extlinux.conf ]]; then read_file boot/extlinux-alternate.conf /boot/extlinux/extlinux.conf; fi
run boot/boot-files.txt 30 bash -c inspect_boot_files
run boot/boot-mount.txt 10 findmnt --mountpoint /boot/firmware
read_file boot/display-pm-rule.txt /etc/udev/rules.d/99-bbai64-display-pm.rules
read_file kernel/fbdev-emulation.txt /sys/module/drm_kms_helper/parameters/fbdev_emulation
run boot/previous-display-traces.txt 10 bash -c inspect_trace_files
read_file kernel/proc-version.txt /proc/version
release=$(uname -r)
if [[ -r /proc/config.gz ]]; then run kernel/kernel.config 15 gzip -dc /proc/config.gz
elif [[ -r /boot/config-$release ]]; then read_file kernel/kernel.config "/boot/config-$release"
else read_file kernel/kernel.config "/boot/firmware/config-$release"; fi
run kernel/modules.txt 15 lsmod
read_file kernel/proc-modules.txt /proc/modules
read_file kernel/modules-builtin.txt "/lib/modules/$release/modules.builtin"
run kernel/module-tree.txt 15 ls -l "/lib/modules/$release/"
run kernel/tidss-modinfo.txt 10 modinfo tidss
run kernel/pvrsrvkm-modinfo.txt 10 modinfo pvrsrvkm
run kernel/sa2ul-modinfo.txt 10 modinfo sa2ul
run kernel/hardware-driver-config.txt 10 grep -E '^(# )?CONFIG_(.*REMOTEPROC.*|.*RPMSG.*|.*PRUSS.*|.*PRU_REMOTEPROC.*|.*TI_SCI.*|.*K3.*|DRM_TIDSS|DRM_CDNS.*|DRM_POWERVR.*|CRYPTO_DEV.*|.*OPTEE.*|PM.*|.*IOMMU.*)(=| is not set)' "$root/kernel/kernel.config"
run kernel/kernel-package.txt 20 dpkg-query -s "linux-image-$release"
run kernel/kernel-package-policy.txt 20 apt-cache policy "linux-image-$release"

printf 'Collecting live device tree and driver information...\n'
base=/sys/firmware/devicetree/base
[[ -d $base ]] || base=/proc/device-tree
if [[ -d $base ]]; then
    run devicetree/selected-properties.txt 60 bash -c 'inspect_dt_props "$1"' _ "$base"
    run devicetree/devicetree.dts 60 dtc -I fs -O dts "$base"
else
    printf 'No live device tree exposed by this kernel.\n' > "$root/devicetree/devicetree.dts"
    record devicetree/devicetree.dts SKIP 'no live device tree'
fi
run drivers/platform-devices.txt 90 bash -c inspect_devices
run drivers/platform-drivers.txt 20 ls -l /sys/bus/platform/drivers
run drivers/device-nodes.txt 20 bash -c inspect_nodes
run drivers/pci.txt 30 lspci -nnk
run drivers/usb-tree.txt 30 lsusb -t
run drivers/drm-class.txt 15 ls -l /sys/class/drm
run drivers/crypto-algorithms.txt 20 cat /proc/crypto
run remoteproc/remoteproc.txt 30 bash -c inspect_remoteproc
run remoteproc/rpmsg.txt 20 bash -c inspect_rpmsg
run firmware/firmware.txt 90 bash -c inspect_fw
run power/runtime-pm.txt 45 bash -c inspect_power
run power/pm-domains-and-deferred.txt 20 bash -c inspect_pm_debug
run security/security-state.txt 15 bash -c inspect_security
if [[ -r $root/kernel/kernel.config ]]; then
    run security/kernel-security-config.txt 10 grep -E '^(# )?CONFIG_(BPF|BPF_.*|CGROUP_BPF|DEBUG_INFO_BTF.*|SECURITY.*|LSM|SECCOMP.*|IMA.*|EVM.*|MODULE_SIG.*)(=| is not set)' "$root/kernel/kernel.config"
fi

printf 'Collecting installed packages and current boot logs...\n'
run packages/packages.txt 60 dpkg-query -W '-f=${binary:Package}\t${Version}\t${Architecture}\t${db:Status-Abbrev}\n'
run packages/apt-sources.txt 20 bash -c inspect_apt_sources
run logs/dmesg.txt 30 dmesg --color=never
run logs/journal-boot.txt 90 journalctl -b --no-pager -o short-monotonic
run logs/journal-warnings.txt 45 journalctl -b -p warning --no-pager -o short-monotonic
run logs/targeted-kernel-messages.txt 15 grep -iE 'remoteproc|rproc|r5f|dsp|rpmsg|pru|pvr|gpu|crypto|sync_state|ti_sci|bpf|firmware|sapb|hdcp|fat-fs|deferred|tidss|mhdp|mma|error|failed' "$root/logs/dmesg.txt"

cat > "$root/README.txt" <<'README'
BeagleBone AI-64 diagnostics v1.0
Purpose: baseline for DSP, R5F, PRU/RPMsg, GPU, MMA, crypto, TI SCI, eBPF,
HDCP and eMMC bring-up. Not a functional hardware test.

_collection/status.tsv lists successful, partial and skipped reports.
_collection/*.stderr contains diagnostic errors, where present.
Device-tree DTS is generated from the live tree when dtc is available.
Selected live DT properties provide a limited fallback without dtc.
Firmware inventory contains filenames and symlink targets, not binaries.
An available driver or device node does not prove hardware functionality.
No packages are installed; no settings, firmware or driver states are changed
intentionally. The script does not mount debugfs, read raw MMIO or run BPF probes.
The only intended filesystem writes are temporary collection files and archive.

Privacy: common inline credential patterns are filtered on a best-effort basis.
Logs, boot arguments, device tree and package sources may still contain secrets,
hostnames, IP/MAC addresses, serial numbers, private URLs or other identifiers.
Review before sharing. Do not treat this archive as anonymized.
README
printf 'Collected at UTC: %s\nKernel: %s\n' "$(date -u +%FT%TZ)" "$release" >> "$root/README.txt"
printf 'Report\tCount\n' > "$root/_collection/summary.tsv"
awk -F '\t' 'NR>1 { count[$2]++ } END { for (s in count) print s "\t" count[s] }' "$status" | sort >> "$root/_collection/summary.tsv"

stamp=$(date -u +%Y%m%dT%H%M%SZ)
# Unique suffix prevents accidental overwrite of an existing capture.
archive_tmp=$(mktemp "$outdir/.bbai64-diagnostics-$stamp.XXXXXXXX") || exit 1
suffix=${archive_tmp##*.}
archive="$outdir/bbai64-diagnostics-$stamp-$suffix.tar.gz"
if ! tar -C "$work" -czf "$archive_tmp" bbai64-diagnostics || ! gzip -t "$archive_tmp"; then
    echo 'Archive creation or integrity check failed.' >&2; exit 1
fi
# Retain restricted permissions and give the invoking sudo user ownership.
if [[ ${SUDO_UID:-} =~ ^[0-9]+$ && ${SUDO_GID:-} =~ ^[0-9]+$ ]]; then
    chown "$SUDO_UID:$SUDO_GID" "$archive_tmp" || { echo 'Cannot set archive owner.' >&2; exit 1; }
fi
chmod 600 "$archive_tmp" || exit 1
mv -- "$archive_tmp" "$archive" || exit 1
archive_tmp=''
printf '\nCollection summary:\n'; cat "$root/_collection/summary.tsv"
printf '\nArchive: %s\n' "$archive"
printf 'Review logs, device tree and package sources before sharing.\n'
