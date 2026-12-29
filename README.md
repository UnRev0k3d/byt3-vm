# byt3-vm

English | [العربية](README.ar.md)

Reproducible Windows 10 virtual machine for malware analysis: a small set of essential tools, a clean and quiet system, and a different hardware identity on every build.

> [!WARNING]
> For virtual machines only. `prepare.ps1` turns off protection and updates, and has no undo. Take a snapshot first, and do not run any sample before the network is isolated.

<p align="center"><img src="docs/images/preview.png" alt="Isolation test inside Windows: every check passed, result ISOLATED" width="640"></p>

## Features
- **One command:** `setup.ps1` runs every step inside Windows, continues by itself after each restart, and resumes where it stopped.
- **Checked downloads:** tools come from their official sources and are checked by SHA-256, or by a required Microsoft signature where no hash is published. FakeNet-NG, Resource Hacker and the Npcap installer are not covered by either check.
- **Incremental installs:** three levels. Running it again downloads only what is missing.
- **Quiet system:** Defender and updates off; OneDrive, Copilot, Edge and bundled apps removed. Less noise in network and process logs.
- **Changing identity:** vendor, model, serial numbers and MAC address are set from the host, and folder names and some program names inside Windows are random.
- **Warns you when something comes back:** Windows can turn Defender, updates or the firewall on again later. A small watcher checks 8 minutes after sign-in and then every hour, and shows a warning. It changes no settings and uses no network.
- **Isolation that is tested, not assumed:** one check on the host and one inside Windows. Server certificates tell the real internet from the fake one.
- **A report for every run:** `report.md` lists what worked, what failed and what needs manual action.

## Levels
They follow the order of the book *Practical Malware Analysis*. Each level includes the previous one.

| Level | Adds |
|---|---|
| `basic` | PEStudio, PE-bear, Detect It Easy, FLOSS, Strings, Process Monitor, Process Explorer, Regshot, Autoruns, Wireshark, FakeNet-NG, ImHex, Resource Hacker, 7-Zip, and the Helium browser |
| `intermediate` (advanced static analysis) | Ghidra, Binary Ninja, capa, Python |
| `advanced` (advanced dynamic analysis) | x64dbg, dnSpyEx, System Informer |

## Quick start
First time? Follow the [full guide](GUIDE.md): both machines, isolation, snapshots and an analysis session, step by step.

You need a Linux computer with VirtualBox 7, and a Windows 10 (22H2, 64-bit) VM with 4 GB of memory, a 100 GB dynamic disk and one NAT card. Use a local account without spaces in its name, and do not install Guest Additions.

1. Install Windows, shut the VM down, and on your computer run:
   ```bash
   git clone https://github.com/UnRev0k3d/byt3-vm && cd byt3-vm
   ./host/new-identity.sh WINDOWS_VM
   ```
2. Start the VM, turn Tamper Protection off by hand, and take a snapshot.
3. Inside Windows, download this project (Code, then Download ZIP), extract it, and open PowerShell as administrator in the `guest` folder:
   ```powershell
   Set-ExecutionPolicy -Scope Process Bypass -Force
   .\setup.ps1
   ```
   It asks for the level, then restarts twice. Sign in after each restart if Windows asks. By default it also removes Edge, renames the computer and hides VM traces: `-KeepEdge`, `-KeepName` and `-NoHide` skip those parts.
4. Install Npcap by hand, and do anything else `report.md` lists under "Needs attention".
5. Isolate the network and prove it. Inside Windows: `.\network.ps1 -Lab`. On your computer: `./host/isolation.sh on WINDOWS_VM`. Then inside Windows: `.\test-isolation.ps1 -NoServer`
6. Run `.\verify.ps1 -Cleanup`, shut the VM down, and take a clean snapshot.

> [!NOTE]
> The Microsoft Store stops working too: its installer service has to be off, because it starts Windows Update again a few minutes after boot.

## Documentation
- [Full guide](GUIDE.md): from nothing to the first analysis session
- [Usage reference](docs/USAGE.md): every script and option, where things are, how to add a tool

The in-VM tools guide (`tools-guide.html`) is currently in Arabic only.

## Files

| File | Purpose |
|---|---|
| `host/new-identity.sh` | Vendor, model, serials, BIOS, disk, ACPI and MAC |
| `host/isolation.sh` | Isolates both machines and checks the isolation from the host |
| `guest/setup.ps1` | All steps in one command |
| `guest/prepare.ps1` | Updates, Defender, bundled apps, privacy, settings |
| `guest/install.ps1`, `manifest.json` | Downloads and verifies the tools |
| `guest/setup-shell.ps1` | Right-click menu, PATH commands, shortcuts |
| `guest/replace-edge.ps1` | Optional: removes Edge once Helium is installed. WebView2 stays |
| `guest/hide-vm.ps1` | Optional: removes VM traces from inside Windows |
| `guest/network.ps1` | Lab address or automatic address |
| `guest/test-isolation.ps1` | Proves the isolation from inside Windows |
| `guest/watch.ps1` | Warns when something that was turned off comes back |
| `guest/verify.ps1` | Checks protection, visible traces and isolation |
| `guest/show-identity.ps1` | The hardware identity that programs see |

## Compared with FLARE-VM

| | FLARE-VM | byt3-vm |
|---|---|---|
| Tools | More than 130 packages | About 20 essential tools |
| Source | Chocolatey and MyGet | Official sites directly, no package manager |
| Defender | Turned off by hand beforehand | Automatic once Tamper Protection is off |
| Changing hardware identity | No | Yes |
| Levels | No: a default set of packages, editable in the installer | Three |
| Warning when protection or updates come back | Not included | Yes |
| Network isolation test | From the host: `vbox-adapter-check.py` checks the card types | From the host and from inside Windows |
| Windows versions | 10 and later | 10 only |
| Maintenance | Mandiant's team | `manifest.json` is updated by hand |

If you need a wide range of tools, use [FLARE-VM](https://github.com/mandiant/flare-vm). This project is independent of it and contains none of its code.

## What stays visible
VirtualBox's PCI device IDs (`80EE`), timing differences, and the analysis tools themselves. The aim is to make detection harder. It cannot be prevented completely.

## Related projects
Each project works alone. Together they form a complete lab.
- [byt3-control](https://github.com/UnRev0k3d/byt3-control): the Debian machine that plays the internet for this VM and records its traffic.
- [byt3-lab](https://github.com/UnRev0k3d/byt3-lab): harmless training programs and analysis cases for beginners.

This repository does not redistribute any tool. Each has its own licence: PEStudio's basic edition is for private, non-professional use only, and Binary Ninja Free is for non-commercial use.

License: MIT.
