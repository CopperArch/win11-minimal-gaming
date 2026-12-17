<div align="center">

# Win11 Minimal Gaming

**A debloated, gaming-first Windows 11 Pro ISO, built from Microsoft's latest release.**
Install it, and the machine boots straight into Steam Big Picture with every driver and app ready.

[![Validate](https://github.com/CopperArch/win11-minimal-gaming/actions/workflows/validate.yml/badge.svg)](https://github.com/CopperArch/win11-minimal-gaming/actions/workflows/validate.yml)
![Windows 11](https://img.shields.io/badge/Windows%2011-latest%20release-0078D4?logo=windows11&logoColor=white)
![Language](https://img.shields.io/badge/ISO-English%20International%20(en--GB)-555)

</div>

---

## Quick start

Open **PowerShell** on any Windows 10/11 PC and paste:

```powershell
irm https://raw.githubusercontent.com/CopperArch/win11-minimal-gaming/master/get.ps1 | iex
```

That's it. Accept the UAC prompt, and about 1.5–2.5 hours later **`Win11-Minimal.iso`** is in your **Downloads** folder.

The one-liner:

1. elevates itself and downloads this repo (no git needed),
2. installs the one prerequisite, the Windows ADK *Deployment Tools* (`oscdimg.exe`), if missing,
3. downloads **the newest Windows 11 release, English International**, straight from Microsoft,
4. strips and tunes the image offline, injects the unattended setup, and rebuilds a bootable ISO.

> Needs ~40 GB free on `C:` and an internet connection. Re-running is safe — the Windows download is reused.

Flash the ISO to USB with [Rufus](https://rufus.ie) (**"DD / ISO image"** mode) and install.
When booting the USB, **press any key** at *"Press any key to boot from CD or DVD"* — after that, restarts
fall through to the installed disk on their own, even with the USB still plugged in.

---

## What you get after installing

Setup only stops once, to ask **which disk** to install to. Everything after that is automatic,
behind a full-screen animated *GAMING* loader:

| | |
|---|---|
| **Drivers** | Windows Update driver catalog (chipset, network, audio, Bluetooth) → newest **NVIDIA Game Ready** / **AMD Adrenalin** / **Intel** GPU driver straight from the vendor → AMD or Intel **chipset** drivers keyed off your CPU |
| **Windows** | All current cumulative, security and .NET updates installed on first boot — you start fully patched |
| **Gaming** | **Steam**, auto-launching into **Big Picture** on every boot, with a *Game Mode* desktop icon to jump back in |
| **Browser** | **Helium** (set as default) and Google Chrome |
| **Dev / AI** | **Claude Code**, **opencode**, **T3 Code**, Git for Windows, .NET Desktop Runtime |
| **System** | Dark mode, best available resolution (4K → 1440p → 1080p) at max refresh, 150% scaling, Ultimate Performance power plan |

The machine restarts once if a driver or update needs it, then logs in automatically and lands in Big Picture.
Leave the machine online during first boot — a **wired connection is recommended**.

### Removed or disabled

- **Microsoft Edge** (removed offline; WebView2 kept), **OneDrive**, Copilot/Recall, Teams, Outlook, Xbox app, widgets and ~50 other inbox apps
- **Telemetry**: DiagTrack, CEIP tasks, error reporting, advertising ID, activity history, suggestions/ads
- Non-gaming services (print spooler, Superfetch, maps, biometrics, smart card, …)
- Language fonts, IE, WordPad, Media Player, Steps Recorder and other legacy capabilities
- **Automatic** Windows Update — replaced by a controlled updater (below)

Windows Defender stays fully enabled. Result: an ISO of roughly **5.5 GB** (vs ~7.9 GB official).

### Staying up to date without Windows Update running wild

| Task | When | What it does |
|---|---|---|
| `MinimalGaming-WindowsUpdateCheck` | Saturdays | **Security updates install automatically.** Other OS updates pop a window: *Install now* or delay 1 week / 2 weeks / 4 weeks / 1 year |
| `MinimalGaming-DriverCheck` | Sundays | Installs new hardware drivers silently — never touches the GPU driver |

Run either by hand (elevated): `C:\ProgramData\WindowsUpdateCheck\Update-Windows.ps1` or `C:\ProgramData\DriverUpdate\Update-Drivers.ps1`.

---

## Other ways to build

<details>
<summary><b>From a clone (GUI or console)</b></summary>

```powershell
git clone https://github.com/CopperArch/win11-minimal-gaming.git
cd win11-minimal-gaming
.\Build-Iso.cmd            # GUI with progress + live log; output -> Downloads
.\Build-Iso.ps1 -NoGui     # same, plain console
```

Options (all scripts): `-OutDir <folder>`, `-SkipDownload` (reuse the downloaded ISO),
`-Language "English"` (US English instead of English International).
</details>

<details>
<summary><b>Manual, stage by stage</b></summary>

```powershell
winget install --id Microsoft.WindowsADK -e      # once — provides oscdimg.exe
.\build-windows.ps1 -OutDir "$env:USERPROFILE\Downloads"   # elevated
```
</details>

<details>
<summary><b>Test in a VM first (recommended)</b></summary>

Enable Hyper-V (`Enable-WindowsOptionalFeature -Online -FeatureName Microsoft-Hyper-V -All`),
create a **Generation 2** VM with 4 GB+ RAM and a network adapter, attach the ISO and let it run.
Expect: one disk prompt → automatic login → loader → restart → Steam Big Picture.
</details>

---

## How it works

```
win11-minimal-gaming/
├─ get.ps1                  one-line bootstrap (download repo → build → ISO in Downloads)
├─ Build-Iso.cmd / .ps1     launcher: elevate, install ADK, run the build (GUI or -NoGui)
├─ build-windows.ps1        resolve latest release → download → slim → inject → oscdimg
├─ autounattend.xml         unattended setup: hardware-check bypass, local "Gamer" account, autologon
├─ build-time/
│  └─ slim-image.ps1        offline DISM: single Pro edition, Appx/capability/feature removal,
│                           Edge removal, .NET 3.5, /ResetBase, WIM → ESD
└─ on-device/               copied into the ISO, runs on the installed PC
   ├─ first-boot-tweaks.ps1 privacy, performance, drivers, apps, updates (once, at first login)
   ├─ Update-Drivers.ps1    driver-only Windows Update (WU API, Type='Driver')
   ├─ Update-Windows.ps1    OS updates: security auto, the rest on your terms
   ├─ Start-GameMode.ps1    every login: loader → Steam Big Picture
   └─ Show-BootLoader.ps1   the full-screen animated GAMING loader
```

- **Always the latest Windows.** Microsoft's SKU ids change every release, so nothing is hardcoded:
  the build reads the current release's edition id from microsoft.com and looks up the
  *English International* SKU live (Windows 11 26H2, build 26300, at the time of writing).
- **Explorer stays the real shell.** Big Picture launches on top of a normal desktop, so
  *Exit to Desktop* always lands on a working desktop — no black-screen failure mode.
- **Vendor-direct GPU drivers.** GPUs are identified by PCI vendor/device id (they show as
  "Basic Display Adapter" before a driver exists), then resolved against NVIDIA's driver API
  (desktop vs. laptop aware) or AMD's current Adrenalin release.

## Notes & limits

- **Local account, blank password, autologon.** Blank-password accounts can only sign in at
  the physical console, never over the network. Set a password in Settings if you want one
  (autologon then stops — expected).
- **Hardware checks bypassed** (TPM, Secure Boot, CPU, RAM) — for machines without them.
- **Disk partitioning is left interactive** on purpose, so the answer file can never wipe the wrong drive.
- **Unactivated** — no product key is included. Activate from Settings with your own key.
- This repo never ships Microsoft media; you build the ISO yourself from Microsoft's servers.

## Troubleshooting

| Problem | Fix |
|---|---|
| Apps/drivers didn't install | First boot had no internet. Connect, then run (elevated): `powershell -ExecutionPolicy Bypass -File C:\Windows\Setup\Scripts\first-boot-tweaks.ps1 -NoReboot` |
| What happened at first boot? | Full log: `C:\ProgramData\first-boot-tweaks.log` |
| "Path already mounted" during build | `dism /Cleanup-Mountpoints`, then re-run |
| No download link from Microsoft | Their anti-bot throttling is IP based — wait ~15 min and retry |
| Stop booting into Big Picture | `Unregister-ScheduledTask -TaskName GameMode-Login` |
| Bring back Edge / OneDrive / auto-updates | Official installers; for WU remove the `NoAutoUpdate` policy and re-enable `wuauserv`/`UsoSvc` |
