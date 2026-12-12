#!/usr/bin/env bash
set -euo pipefail

# Check if script is run as root
if [ "$EUID" -ne 0 ]; then
  echo "Error: Ei script-ti chalate sudo ba root privilege lagbe."
  echo "Doya kore eivabe run korun: sudo bash $0 [swap_size, e.g. 10G]"
  exit 1
fi

SWAP_SIZE="${1:-10G}"
if ! SWAP_BYTES="$(numfmt --from=iec "$SWAP_SIZE" 2>/dev/null)" || [ "$SWAP_BYTES" -le 0 ]; then
  echo "Error: Invalid swap size '$SWAP_SIZE'. Use IEC format like 10G, 16G, 8192M."
  exit 1
fi
SWAP_MIB="$(( SWAP_BYTES / 1048576 ))"
if [ "$SWAP_MIB" -lt 64 ]; then
  echo "Error: Swap size '$SWAP_SIZE' is too small (minimum 64M)."
  exit 1
fi

echo "============================================================"
echo "  zram-memory-booster: Tiered zRAM + Emergency SSD Swap     "
echo "============================================================"

unmask_swap_units() {
  local unit unit_path
  for unit in swap.target dev-zram0.swap systemd-zram-setup@zram0.service swapfile.swap swap.img.swap; do
    if [ "$(systemctl show -p LoadState --value "$unit" 2>/dev/null || true)" = "masked" ]; then
      echo "Notice: Masked systemd unit '$unit' unmask kora hocche..."
      systemctl unmask "$unit" || true
    fi
    unit_path="/etc/systemd/system/${unit}"
    if [ -L "$unit_path" ] && [ "$(readlink -f "$unit_path" 2>/dev/null || true)" = "/dev/null" ]; then
      echo "Notice: Stale mask symlink '$unit_path' remove kora hocche..."
      rm -f "$unit_path"
    fi
  done

  for unit_path in /etc/systemd/system/*.swap; do
    [ -e "$unit_path" ] || [ -L "$unit_path" ] || continue
    if [ -L "$unit_path" ] && [ "$(readlink -f "$unit_path" 2>/dev/null || true)" = "/dev/null" ]; then
      unit="$(basename "$unit_path")"
      echo "Notice: Masked swap unit '$unit' unmask kora hocche jate boot-e swap.target fail na kore..."
      systemctl unmask "$unit" 2>/dev/null || rm -f "$unit_path"
    fi
  done
}

echo "[1/7] zswap disable ebong zram kernel module load kora hocche..."
if [ -w /sys/module/zswap/parameters/enabled ]; then
  echo N > /sys/module/zswap/parameters/enabled || true
fi
modprobe zram

echo "[2/7] Dependencies (systemd-zram-generator, python3) install kora hocche..."
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq systemd-zram-generator python3

echo "[3/7] /etc/systemd/zram-generator.conf configure kora hocche..."
unmask_swap_units
cat <<'EOF' > /etc/systemd/zram-generator.conf
[zram0]
zram-size = ram * 0.85
compression-algorithm = zstd
swap-priority = 100
EOF

systemctl daemon-reload
if awk 'NR>1 && $1=="/dev/zram0" {found=1} END {exit !found}' /proc/swaps; then
  zram_used_kb="$(awk 'NR>1 && $1=="/dev/zram0" {print $4; exit}' /proc/swaps)"
  mem_avail_kb="$(awk '/^MemAvailable:/ {print $2; exit}' /proc/meminfo)"
  if [ "${mem_avail_kb:-0}" -gt "$(( ${zram_used_kb:-0} + 524288 ))" ]; then
    systemctl restart dev-zram0.swap systemd-zram-setup@zram0.service || true
  fi
else
  systemctl start systemd-zram-setup@zram0.service || true
  systemctl start dev-zram0.swap || swapon -p 100 /dev/zram0
fi

echo "[4/7] Kernel VM / Swappiness tune kora hocche (/etc/sysctl.d/99-zram.conf)..."
cat <<'EOF' > /etc/sysctl.d/99-zram.conf
# Aggressive swap to fast compressed zram so filesystem page cache stays warm
vm.swappiness = 180
# Single-page swap I/O for zero-seek RAM compression
vm.page-cluster = 0
# Prevent kswapd watermark reclaim spikes
vm.watermark_boost_factor = 0
vm.watermark_scale_factor = 125
EOF
sysctl -p /etc/sysctl.d/99-zram.conf > /dev/null

echo "[5/7] ${SWAP_SIZE} emergency SSD swap (/swapfile) create ebong fstab persist kora hocche..."
if awk 'NR>1 && $1=="/swap.img" {found=1} END {exit !found}' /proc/swaps; then
  swapoff /swap.img || true
fi
rm -f /swap.img

if awk 'NR>1 && $1=="/swapfile" {found=1} END {exit !found}' /proc/swaps; then
  swapoff /swapfile
fi
rm -f /swapfile

ROOT_FS="$(findmnt -no FSTYPE / || echo ext4)"
if [ "$ROOT_FS" = "btrfs" ] && command -v btrfs >/dev/null 2>&1; then
  btrfs filesystem mkswapfile --size "$SWAP_SIZE" /swapfile
  chown root:root /swapfile
  chmod 0600 /swapfile
  swapon /swapfile
else
  if fallocate -l "$SWAP_SIZE" /swapfile 2>/dev/null; then
    chown root:root /swapfile
    chmod 0600 /swapfile
    mkswap -L critical_swap /swapfile
    if ! swapon /swapfile; then
      rm -f /swapfile
      dd if=/dev/zero of=/swapfile bs=1M count="$SWAP_MIB" status=progress
      chown root:root /swapfile
      chmod 0600 /swapfile
      mkswap -L critical_swap /swapfile
      swapon /swapfile
    fi
  else
    dd if=/dev/zero of=/swapfile bs=1M count="$SWAP_MIB" status=progress
    chown root:root /swapfile
    chmod 0600 /swapfile
    mkswap -L critical_swap /swapfile
    swapon /swapfile
  fi
fi

if [ ! -e /etc/fstab.bak-zram-booster ]; then
  cp -a /etc/fstab /etc/fstab.bak-zram-booster
fi

tmp_fstab="$(mktemp /etc/fstab.tmp.XXXXXX)"
trap 'rm -f "$tmp_fstab"' EXIT
awk '$1 != "/swap.img" && $1 != "/swapfile" && $0 !~ /^# .*emergency disk swap/' /etc/fstab > "$tmp_fstab"
cat <<EOF >> "$tmp_fstab"
# ${SWAP_SIZE} emergency disk swap (spills over to SSD when RAM reaches 99%)
/swapfile none swap sw 0 0
EOF
chown root:root "$tmp_fstab"
chmod 0644 "$tmp_fstab"
mv "$tmp_fstab" /etc/fstab
trap - EXIT

unmask_swap_units
systemctl daemon-reload
systemctl start swapfile.swap || swapon -a
systemctl start swap.target || true

echo "[6/7] 99% RAM critical-swap-guard daemon install ebong enable kora hocche..."
cat <<'GUARD_EOF' > /usr/local/sbin/critical-swap-guard
#!/usr/bin/env python3
"""Dynamic swap guard that drains RAM cache after 85% zram and spills to SSD swap at 99% RAM."""

import shutil
import signal
import subprocess
import sys
import time

ZRAM_HIGH_PCT = 85.0
ZRAM_LOW_PCT = 75.0
RAM_SPILLOVER_ENTER_PCT = 99.0
RAM_SPILLOVER_EXIT_PCT = 97.5
RAM_DEMOTE_MAX_PCT = 95.0
DEMOTE_HEADROOM_KB = 1048576  # 1 GiB extra safety margin

NORMAL_SWAPPINESS = 180
NORMAL_VFS_PRESSURE = 100
DRAIN_SWAPPINESS = 1
DRAIN_VFS_PRESSURE = 200
SPILLOVER_SWAPPINESS = 100
SPILLOVER_VFS_PRESSURE = 50

DISK_PROMOTED_PRIO = 200
POLL_INTERVAL_SEC = 0.25

SWAPPINESS_PATH = "/proc/sys/vm/swappiness"
VFS_PRESSURE_PATH = "/proc/sys/vm/vfs_cache_pressure"
PROC_SWAPS_PATH = "/proc/swaps"
PROC_MEMINFO_PATH = "/proc/meminfo"
SWAPFILE_PATH = "/swapfile"

SWAPOFF_BIN = shutil.which("swapoff") or "/usr/sbin/swapoff"
SWAPON_BIN = shutil.which("swapon") or "/usr/sbin/swapon"

_running = True


def read_mem_stats(path=PROC_MEMINFO_PATH):
    """Read /proc/meminfo and return (mem_total_kb, mem_avail_kb)."""
    mem_total_kb = 0
    mem_avail_kb = 0
    with open(path, "r", encoding="utf-8") as fh:
        for line in fh:
            if line.startswith("MemTotal:"):
                mem_total_kb = int(line.split()[1])
            elif line.startswith("MemAvailable:"):
                mem_avail_kb = int(line.split()[1])
            if mem_total_kb and mem_avail_kb:
                break
    return mem_total_kb, mem_avail_kb


def read_swap_stats(path=PROC_SWAPS_PATH):
    """Read /proc/swaps and return (zram_total_kb, zram_used_kb, disk_present, disk_used_kb, disk_prio)."""
    zram_total_kb = 0
    zram_used_kb = 0
    disk_present = False
    disk_used_kb = 0
    disk_prio = -1
    with open(path, "r", encoding="utf-8") as fh:
        lines = fh.readlines()
    for line in lines[1:]:
        parts = line.split()
        if len(parts) < 5:
            continue
        dev = parts[0]
        try:
            size_kb = int(parts[2])
            used_kb = int(parts[3])
            prio = int(parts[4])
        except ValueError:
            continue
        if dev.startswith("/dev/zram"):
            zram_total_kb += size_kb
            zram_used_kb += used_kb
        elif dev == SWAPFILE_PATH:
            disk_present = True
            disk_used_kb = used_kb
            disk_prio = prio
    return zram_total_kb, zram_used_kb, disk_present, disk_used_kb, disk_prio


def classify_mode(zram_total_kb, zram_used_kb, mem_total_kb, mem_avail_kb, current_mode=None):
    """Classify guard mode using RAM Used % (primary 99% trigger) and zram %."""
    ram_used_pct = (
        (max(0, mem_total_kb - mem_avail_kb) * 100.0 / mem_total_kb)
        if mem_total_kb > 0
        else 0.0
    )
    if ram_used_pct >= RAM_SPILLOVER_ENTER_PCT:
        return "ssd_spillover"
    if current_mode == "ssd_spillover" and ram_used_pct > RAM_SPILLOVER_EXIT_PCT:
        return "ssd_spillover"
    if zram_total_kb <= 0:
        return "cache_drain"
    zram_pct = (zram_used_kb * 100.0) / zram_total_kb
    if zram_pct >= ZRAM_HIGH_PCT:
        return "cache_drain"
    if zram_pct <= ZRAM_LOW_PCT:
        return "normal"
    if current_mode in ("cache_drain", "ssd_spillover"):
        return "cache_drain"
    return "normal"


def write_sysctl(path, value):
    """Write an integer value to a /proc/sys file."""
    with open(path, "w", encoding="utf-8") as fh:
        fh.write(f"{int(value)}\n")


def apply_mode(mode):
    """Apply VM sysctl parameters for the given mode and return (swappiness, vfs_pressure)."""
    if mode == "ssd_spillover":
        swappiness = SPILLOVER_SWAPPINESS
        vfs_pressure = SPILLOVER_VFS_PRESSURE
    elif mode == "cache_drain":
        swappiness = DRAIN_SWAPPINESS
        vfs_pressure = DRAIN_VFS_PRESSURE
    else:
        swappiness = NORMAL_SWAPPINESS
        vfs_pressure = NORMAL_VFS_PRESSURE
    write_sysctl(SWAPPINESS_PATH, swappiness)
    write_sysctl(VFS_PRESSURE_PATH, vfs_pressure)
    return swappiness, vfs_pressure


def set_disk_swap_priority(promote):
    """Promote /swapfile above zram0 or demote back to default lowest priority."""
    subprocess.run([SWAPOFF_BIN, SWAPFILE_PATH], check=True)
    if promote:
        try:
            subprocess.run(
                [SWAPON_BIN, "-p", str(DISK_PROMOTED_PRIO), SWAPFILE_PATH],
                check=True,
            )
        except subprocess.CalledProcessError:
            subprocess.run([SWAPON_BIN, SWAPFILE_PATH], check=False)
            raise
    else:
        subprocess.run([SWAPON_BIN, SWAPFILE_PATH], check=True)


def handle_signal(signum, frame):
    """Stop loop cleanly on SIGTERM/SIGINT."""
    global _running
    _running = False


def run_self_test():
    """Verify state transitions and hysteresis without touching kernel settings."""
    assert classify_mode(1000, 0, 1000, 400, None) == "normal"
    assert classify_mode(1000, 850, 1000, 150, "normal") == "cache_drain"
    assert classify_mode(1000, 950, 1000, 11, "cache_drain") == "cache_drain"
    assert classify_mode(1000, 700, 1000, 10, "normal") == "ssd_spillover"
    assert classify_mode(1000, 1000, 1000, 10, "cache_drain") == "ssd_spillover"
    assert classify_mode(1000, 900, 1000, 20, "ssd_spillover") == "ssd_spillover"
    assert classify_mode(1000, 800, 1000, 25, "ssd_spillover") == "cache_drain"
    assert classify_mode(1000, 750, 1000, 300, "cache_drain") == "normal"
    print("SELF_TEST_99PCT_OK", flush=True)


def main():
    if "--self-test" in sys.argv[1:]:
        run_self_test()
        return 0

    signal.signal(signal.SIGTERM, handle_signal)
    signal.signal(signal.SIGINT, handle_signal)

    current_mode = None
    try:
        while _running:
            try:
                mem_total_kb, mem_avail_kb = read_mem_stats()
                zram_total_kb, zram_used_kb, disk_present, disk_used_kb, disk_prio = (
                    read_swap_stats()
                )
                new_mode = classify_mode(
                    zram_total_kb, zram_used_kb, mem_total_kb, mem_avail_kb, current_mode
                )
                ram_used_pct = (
                    (max(0, mem_total_kb - mem_avail_kb) * 100.0 / mem_total_kb)
                    if mem_total_kb > 0
                    else 0.0
                )
                zram_pct = (
                    (zram_used_kb * 100.0 / zram_total_kb)
                    if zram_total_kb > 0
                    else 100.0
                )

                if new_mode != current_mode:
                    swappiness, vfs_pressure = apply_mode(new_mode)
                    print(
                        f"mode={new_mode} ram={ram_used_pct:.1f}% zram={zram_pct:.1f}% "
                        f"disk_used_kb={disk_used_kb} disk_prio={disk_prio} "
                        f"swappiness={swappiness} vfs_cache_pressure={vfs_pressure}",
                        flush=True,
                    )
                    current_mode = new_mode

                if (
                    new_mode == "ssd_spillover"
                    and disk_present
                    and zram_pct < 100.0
                    and disk_prio < 100
                    and disk_used_kb == 0
                ):
                    set_disk_swap_priority(promote=True)
                    print(
                        f"action=promote_disk_swap ram={ram_used_pct:.1f}% "
                        f"zram={zram_pct:.1f}% disk_prio={disk_prio}->{DISK_PROMOTED_PRIO}",
                        flush=True,
                    )
                elif (
                    new_mode != "ssd_spillover"
                    and disk_present
                    and disk_prio > 100
                    and ram_used_pct <= RAM_DEMOTE_MAX_PCT
                    and (
                        disk_used_kb == 0
                        or mem_avail_kb >= disk_used_kb + DEMOTE_HEADROOM_KB
                    )
                ):
                    set_disk_swap_priority(promote=False)
                    print(
                        f"action=demote_disk_swap ram={ram_used_pct:.1f}% "
                        f"zram={zram_pct:.1f}% disk_prio={disk_prio}->-1",
                        flush=True,
                    )
            except (OSError, subprocess.CalledProcessError) as exc:
                print(f"warn: {exc}", file=sys.stderr, flush=True)
            time.sleep(POLL_INTERVAL_SEC)
    finally:
        try:
            apply_mode("normal")
        except OSError:
            pass
        try:
            _, _, disk_present, disk_used_kb, disk_prio = read_swap_stats()
            if disk_present and disk_prio > 100 and disk_used_kb == 0:
                set_disk_swap_priority(promote=False)
        except (OSError, subprocess.CalledProcessError):
            pass
    return 0


if __name__ == "__main__":
    sys.exit(main())
GUARD_EOF
chown root:root /usr/local/sbin/critical-swap-guard
chmod 0755 /usr/local/sbin/critical-swap-guard

cat <<'EOF' > /etc/systemd/system/critical-swap-guard.service
[Unit]
Description=Critical Disk Swap Guard (Spills over to SSD swap at 99% RAM)
After=swap.target dev-zram0.swap
Wants=swap.target

[Service]
Type=simple
ExecStart=/usr/local/sbin/critical-swap-guard
Restart=always
RestartSec=2
Nice=-10
OOMScoreAdjust=-900
MemoryMin=16M

[Install]
WantedBy=multi-user.target
EOF
chown root:root /etc/systemd/system/critical-swap-guard.service
chmod 0644 /etc/systemd/system/critical-swap-guard.service

/usr/local/sbin/critical-swap-guard --self-test
systemctl daemon-reload
systemctl enable --now critical-swap-guard.service
systemctl restart critical-swap-guard.service

echo "[7/7] Setup Verification Summary:"
echo ""
echo "--- zramctl ---"
zramctl
echo ""
echo "--- swapon --show ---"
swapon --show
echo ""
echo "--- free -h ---"
free -h
echo ""
echo "--- systemd swap & guard units ---"
for unit in swap.target dev-zram0.swap swapfile.swap critical-swap-guard.service; do
  printf "%-30s active=%-10s load=%s\n" \
    "$unit" \
    "$(systemctl is-active "$unit" 2>/dev/null || echo inactive)" \
    "$(systemctl show -p LoadState --value "$unit" 2>/dev/null || echo unknown)"
done
