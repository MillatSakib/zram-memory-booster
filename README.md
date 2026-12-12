# ⚡ zram-memory-booster

<p align="center">
  <strong>Automated Two-Tier Linux Memory Optimizer: zRAM (`zstd`) + 99% RAM Critical SSD Swap Guard</strong>
</p>

<p align="center">
  <a href="https://github.com/MillatSakib/zram-memory-booster/blob/main/LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue.svg" alt="License: MIT"></a>
  <a href="https://www.kernel.org/"><img src="https://img.shields.io/badge/Linux-Kernel%205.x%2B-orange.svg?logo=linux&logoColor=white" alt="Linux Kernel"></a>
  <a href="https://systemd.io/"><img src="https://img.shields.io/badge/systemd-zram--generator-red.svg?logo=systemd&logoColor=white" alt="systemd"></a>
  <a href="https://facebook.github.io/zstd/"><img src="https://img.shields.io/badge/compression-Zstandard%20(zstd)-green.svg" alt="zstd"></a>
  <a href="https://github.com/MillatSakib/zram-memory-booster/stargazers"><img src="https://img.shields.io/github/stars/MillatSakib/zram-memory-booster?style=flat" alt="GitHub Stars"></a>
</p>

---

## 📌 Overview

**zram-memory-booster** is a production-grade, automated Linux memory management stack designed for Debian and Ubuntu systems. It pairs fast in-RAM **`zstd`-compressed zRAM** with a **10GB emergency SSD `/swapfile`** and an ultra-lightweight **3-stage Python systemd daemon (`critical-swap-guard.service`)**.

Unlike static swap setups that either wear out your SSD prematurely or freeze at 100% RAM exhaustion, this architecture keeps all normal swapping strictly inside compressed RAM (`0B` disk swap usage) and only spills over to the SSD `/swapfile` at the exact critical threshold (**`99.0%` RAM used**, preserving `~1%` safety headroom).

---

## 🚀 Key Features

- **⚡ Two-Tier Prioritized Swap**:
  - **Tier 1 (`Priority 100`)**: `/dev/zram0` (`ram * 0.85`, `zstd` compression) handles all day-to-day anonymous page swapping inside RAM with zero disk I/O.
  - **Tier 2 (`Priority -1` default)**: `10GB` `/swapfile` remains idle (`0B` used) under normal workloads and acts as a crash-proof emergency safety net.
- **🧠 3-Stage Intelligent Swap Guard (`critical-swap-guard.service`)**:
  - Polls `/proc/meminfo` and `/proc/swaps` directly in memory every `0.25s` with **zero subprocess forks** and **`~0.0%` CPU overhead** (`~5.7 MB` RSS).
  - Protected against OOM kills (`OOMScoreAdjust=-900`, `MemoryMin=16M`, `Nice=-10`).
- **🛡️ Zero Premature SSD Wear**:
  - Automatically drops `vm.swappiness` from `180` to `1` and raises `vm.vfs_cache_pressure` to `200` when `zram >= 85%`, forcing the kernel to reclaim disposable page cache before touching SSD swap.
- **🚨 99% RAM Safety Spillover**:
  - As soon as physical RAM reaches `99.0%` (`MemAvailable <= 1%`), the guard shifts to `ssd_spillover` (`swappiness=100`, `vfs_cache_pressure=50`) and dynamically promotes `/swapfile` priority to `200` if `zram < 100%`, routing overflow directly to SSD so the system never locks up at 100% RAM.
- **🔄 Automatic Cleanup & Recovery**:
  - Once memory pressure subsides (`RAM <= 95%` with `>= 1 GiB` extra available headroom), `/swapfile` is automatically flushed and demoted back to lowest priority (`-1`).
- **🪄 One-Command Install or AI Agent Prompt**:
  - Run `sudo ./setup-zram.sh` directly, or paste the self-contained prompt below into any AI coding agent on a fresh machine.

---

## 🧠 How It Works

```
[ Application Memory Pressure ]
              │
              ▼
┌───────────────────────────────────────────────────────────┐
│ Stage 1: normal (RAM < 99% and zRAM <= 75%)               │
│ • swappiness = 180, vfs_cache_pressure = 100              │
│ • Swaps only into /dev/zram0 (Priority 100, zstd in RAM)  │
│ • SSD /swapfile stays at 0B (Priority -1)                 │
└───────────────────────────────────────────────────────────┘
              │  (zRAM >= 85%)
              ▼
┌───────────────────────────────────────────────────────────┐
│ Stage 2: cache_drain (RAM < 99% and zRAM >= 85%)          │
│ • swappiness = 1, vfs_cache_pressure = 200                │
│ • Drains disposable RAM page/slab cache first             │
│ • Prevents premature disk writes while cache is freeable  │
└───────────────────────────────────────────────────────────┘
              │  (RAM >= 99.0%, hysteresis exit <= 97.5%)
              ▼
┌───────────────────────────────────────────────────────────┐
│ Stage 3: ssd_spillover (Critical Emergency Headroom)      │
│ • swappiness = 100, vfs_cache_pressure = 50               │
│ • Promotes /swapfile to Priority 200 if zRAM < 100%       │
│ • Overflow routes straight to 10GB SSD /swapfile          │
│ • Auto-demotes back to -1 once RAM <= 95% (+1 GiB free)   │
└───────────────────────────────────────────────────────────┘
```

### State Transition Summary

| Guard Mode | Trigger Condition | `vm.swappiness` | `vm.vfs_cache_pressure` | `/swapfile` Priority | Purpose |
| :--- | :--- | :---: | :---: | :---: | :--- |
| **`normal`** | `RAM < 99%` & `zRAM <= 75%` | `180` | `100` | `-1` (Idle) | Fast compressed in-RAM swapping |
| **`cache_drain`** | `RAM < 99%` & `zRAM >= 85%` | `1` | `200` | `-1` (Idle) | Reclaim RAM file/slab cache before SSD |
| **`ssd_spillover`** | `RAM >= 99.0%` (exit `<= 97.5%`) | `100` | `50` | `200` (if `zram < 100%`) | Preserve 1% RAM headroom via SSD overflow |

---

## 📋 Compatibility & Requirements

| Requirement | Supported Specification |
| :--- | :--- |
| **Operating System** | Ubuntu (20.04+), Debian (11+), Linux Mint, Pop!_OS, Elementary OS, etc. |
| **Kernel Version** | Linux Kernel 5.4 or newer (with `zram` module support) |
| **Init System** | `systemd` |
| **Runtime** | `python3` (automatically installed by `setup-zram.sh` if missing) |
| **Disk Space** | At least `10 GB` free on `/` (or custom size passed as argument) |
| **Privileges** | Root / `sudo` access |

---

## 📦 Quick Installation

### Option 1: Automated Script (Recommended)

1. **Clone the repository:**
   ```bash
   git clone https://github.com/MillatSakib/zram-memory-booster.git
   cd zram-memory-booster
   ```

2. **Make the script executable:**
   ```bash
   chmod +x setup-zram.sh
   ```

3. **Run with `sudo` (default `10G` emergency SSD swap):**
   ```bash
   sudo ./setup-zram.sh
   ```
   *(Optional)* Specify a custom emergency swap size (e.g., `16G`):
   ```bash
   sudo ./setup-zram.sh 16G
   ```

---

## 🤖 Automated Setup via Any AI Coding Agent

You do **not** need to memorize any Linux commands or even clone this repository on a new machine. Simply copy the self-contained specification prompt below and give it to **any autonomous AI coding agent** (such as **Google Antigravity, Claude Code, Cursor, Windsurf, GitHub Copilot, or OpenAI Codex CLI**).

Because every parameter, systemd unit rule, priority rule, and daemon state transition is explicitly defined, the AI agent can inspect the target machine, provision zRAM and the 10GB `/swapfile`, write and self-test the `critical-swap-guard` daemon, and verify persistence across reboots completely on its own:

```text
Set up a tiered zram + emergency 10GB SSD swap system and enable everything persistently across reboots:
1. Install systemd-zram-generator if missing, ensure zswap is disabled, and configure /etc/systemd/zram-generator.conf for [zram0] with compression-algorithm=zstd, zram-size=ram * 0.85, swap-priority=100.
2. Configure /etc/sysctl.d/99-zram.conf with vm.swappiness=180, vm.page-cluster=0, vm.watermark_boost_factor=0, vm.watermark_scale_factor=125.
3. Unmask any masked swap units (`swap.target`, `dev-zram0.swap`, `systemd-zram-setup@zram0.service`, `swapfile.swap`, or any masked `*.swap` symlink in `/etc/systemd/system/`) so `swap.target` starts cleanly on boot. Remove/replace any existing default disk swapfile (like /swap.img), create a 10GB /swapfile (chmod 600, mkswap), activate it at default lowest negative priority (no pri= flag), persist `/swapfile none swap sw 0 0` in /etc/fstab, run `systemctl daemon-reload`, and verify `swap.target`, `dev-zram0.swap`, and `swapfile.swap` are all active and unmasked.
4. Create and enable (`systemctl enable --now`) a zero-fork Python3 systemd daemon `/usr/local/sbin/critical-swap-guard` with `/etc/systemd/system/critical-swap-guard.service` (After=swap.target dev-zram0.swap, Restart=always, Nice=-10, OOMScoreAdjust=-900, MemoryMin=16M) polling /proc/meminfo and /proc/swaps every 0.25s with 3 modes:
   - normal (RAM < 99% and zram <= 75%): swappiness=180, vfs_cache_pressure=100.
   - cache_drain (RAM < 99% and zram >= 85%): swappiness=1, vfs_cache_pressure=200 (drains RAM cache before touching SSD).
   - ssd_spillover (RAM >= 99.0% calculated via (MemTotal - MemAvailable)/MemTotal, hysteresis exit <= 97.5%): swappiness=100, vfs_cache_pressure=50; if zram < 100% and /swapfile has disk_used == 0 and prio < 100, run swapoff + `swapon -p 200 /swapfile` so swap goes directly to SSD at 99% RAM; once RAM <= 95.0% with MemAvailable >= disk_used + 1 GiB, demote /swapfile back to default negative priority via swapoff + swapon. Restore normal sysctls on SIGTERM/SIGINT, include a --self-test flag, and verify everything is active.
```

---

## 🔍 Verification & Monitoring

After setup completes, verify every component with the commands below:

### 1. Check Swap Devices & Priorities
```bash
swapon --show
```
*Expected Output:*
```
NAME       TYPE       SIZE USED PRIO
/dev/zram0 partition 12.6G 456K  100
/swapfile  file        10G   0B   -1
```

### 2. Check zRAM Compression Ratio
```bash
zramctl
```

### 3. Check Overall Memory & Swap Capacity
```bash
free -h
```

### 4. Check Guard Daemon Status, Logs & Self-Test
```bash
sudo /usr/local/sbin/critical-swap-guard --self-test
systemctl status critical-swap-guard.service --no-pager
journalctl -u critical-swap-guard.service -n 10 --no-pager
```

---

## ⚙️ Configuration Breakdown

The installer configures four persistent system components:

### 1. `/etc/systemd/zram-generator.conf`
```ini
[zram0]
zram-size = ram * 0.85
compression-algorithm = zstd
swap-priority = 100
```

### 2. `/etc/sysctl.d/99-zram.conf`
```ini
# Aggressive swap to fast compressed zram so filesystem page cache stays warm
vm.swappiness = 180
# Single-page swap I/O for zero-seek RAM compression
vm.page-cluster = 0
# Prevent kswapd watermark reclaim spikes
vm.watermark_boost_factor = 0
vm.watermark_scale_factor = 125
```

### 3. `/etc/fstab` (Emergency 10GB SSD Swapfile)
```fstab
# 10G emergency disk swap (spills over to SSD when RAM reaches 99%)
/swapfile none swap sw 0 0
```

### 4. `/usr/local/sbin/critical-swap-guard` & `/etc/systemd/system/critical-swap-guard.service`
- Runs the 3-stage Python guard daemon (`normal` -> `cache_drain` -> `ssd_spillover` at `99.0%` RAM) with `Nice=-10`, `OOMScoreAdjust=-900`, and `MemoryMin=16M`.

---

## 🧹 Uninstallation / Revert

To completely remove the guard daemon, disk swapfile, and zRAM configuration:

```bash
# 1. Stop and remove critical-swap-guard service
sudo systemctl disable --now critical-swap-guard.service 2>/dev/null || true
sudo rm -f /etc/systemd/system/critical-swap-guard.service
sudo rm -f /usr/local/sbin/critical-swap-guard

# 2. Disable and remove /swapfile + restore /etc/fstab
sudo swapoff /swapfile 2>/dev/null || true
sudo rm -f /swapfile
sudo sed -i '\|/swapfile|d; \|emergency disk swap|d' /etc/fstab

# 3. Turn off zram swap and remove configs
sudo swapoff /dev/zram0 2>/dev/null || true
sudo rm -f /etc/systemd/zram-generator.conf
sudo rm -f /etc/sysctl.d/99-zram.conf

# 4. Reload systemd and kernel sysctl defaults
sudo systemctl daemon-reload
sudo sysctl --system

# 5. (Optional) Remove the zram generator package
sudo apt-get remove --purge -y systemd-zram-generator
```

---

## ❓ Frequently Asked Questions (FAQ)

<details>
<summary><strong>Does polling /proc every 0.25s consume noticeable CPU or SSD I/O?</strong></summary>
<br>
No. The daemon stays inside a single persistent Python process and reads only the first few lines of virtual in-RAM files (<code>/proc/meminfo</code> and <code>/proc/swaps</code>) without spawning any subprocesses or touching disk. In steady state, CPU usage stays at <code>0.0%</code> (~81ms total CPU time over ~90 seconds) and memory usage is ~<code>5.7 MB</code>.
</details>

<details>
<summary><strong>Why trigger SSD spillover at 99% RAM instead of 100% RAM?</strong></summary>
<br>
Waiting until 100% RAM exhaustion leaves zero allocation headroom, causing desktop stuttering or premature OOM kills during sudden memory spikes. Triggering spillover at <code>99.0%</code> RAM (<code>~1%</code> free safety headroom) and temporarily promoting <code>/swapfile</code> priority above <code>/dev/zram0</code> ensures overflow pages write straight to SSD before RAM locks up—while still keeping SSD usage at <code>0B</code> below 99% RAM.
</details>

<details>
<summary><strong>Does zRAM steal 85% of my physical RAM right away?</strong></summary>
<br>
No. zRAM allocates physical memory dynamically as pages are compressed and swapped into it, consuming near <code>0 bytes</code> until memory pressure builds.
</details>

---

## 🤝 Contributing

Contributions, issues, and feature requests are welcome!
Feel free to check the [issues page](https://github.com/MillatSakib/zram-memory-booster/issues).

1. Fork the Project
2. Create your Feature Branch (`git checkout -b feature/AmazingFeature`)
3. Commit your Changes (`git commit -m 'Add some AmazingFeature'`)
4. Push to the Branch (`git push origin feature/AmazingFeature`)
5. Open a Pull Request

---

## 📄 License

Distributed under the **MIT License**. See `LICENSE` for more information.

---

<p align="center">
  Crafted with ❤️ by <a href="https://github.com/MillatSakib">Millat Sakib</a>
</p>
