# byt3-vm

English | [العربية](README.ar.md)

Reproducible Windows 10 virtual machine for malware analysis: a small set of essential tools, a clean and quiet system, and a different hardware identity on every build.

> [!WARNING]
> For virtual machines only. `prepare.ps1` turns off protection and updates, and has no undo. Take a snapshot first, and do not run any sample before the network is isolated.

## Features
- **One command:** `setup.ps1` runs every step, continues by itself after each restart, and resumes where it stopped.
- **Verifiable downloads:** tools come from their official sources, checked by SHA-256 or Authenticode signature where the vendor provides one. Tools that offer neither are noted in `manifest.json`.
- **Incremental installs:** three levels. Running it again downloads only what is missing.
- **Quiet system:** Defender and updates off; OneDrive, Copilot, Edge and bundled apps removed. Less noise in network and process logs.
- **Changing identity:** vendor, model, serial numbers, MAC address and tool file names are random for each machine.
- **Warns you when something comes back:** Windows can turn Defender, updates or the firewall on again later. A small watcher tells you before it deletes a sample or fills your capture. It changes nothing and uses no network.
- **Isolation that is tested, not assumed:** one check on the host and one inside Windows. Server certificates tell the real internet from the fake one.
- **A report for every run:** `report.md` lists what worked, what failed and what needs manual action.

## Levels
They follow the order of the book *Practical Malware Analysis*. Each level includes the previous one.

| Level | Adds |
|---|---|
| `basic` | PEStudio, PE-bear, Detect It Easy, FLOSS, Strings, Process Monitor, Process Explorer, Regshot, Autoruns, Wireshark, FakeNet-NG, ImHex, Resource Hacker, and the Helium browser |
| `intermediate` (advanced static analysis) | Ghidra, Binary Ninja, capa, Python |
| `advanced` (advanced dynamic analysis) | x64dbg, dnSpyEx, System Informer |

## Quick start
First time? Follow the [full guide](GUIDE.md): both machines, isolation, snapshots and an analysis session, step by step.

1. Install Windows 10 in VirtualBox and shut the VM down. On your computer (Linux): `./host/new-identity.sh VM_NAME`
2. Start it, turn Tamper Protection off by hand, and take a snapshot.
3. Inside Windows, in PowerShell as administrator, from the `guest` folder:
   ```powershell
   Set-ExecutionPolicy -Scope Process Bypass -Force
   .\setup.ps1
   ```
   Without questions: `.\setup.ps1 -Level basic -AcceptLicenses`
4. Install Npcap by hand, isolate the network, prove the isolation, and take a clean snapshot.

> [!NOTE]
> Turning updates off also stops the Microsoft Store, because its service starts Windows Update again a few minutes after boot.

## Documentation
- [Full guide](GUIDE.md): from nothing to the first analysis session
- [Usage reference](docs/USAGE.md): every script and option, where things are, how to add a tool

The in-VM tools guide (`tools-guide.html`) is currently in Arabic only.

## Files

| File | Purpose |
|---|---|
| `host/new-identity.sh` | Vendor, model, serials, BIOS, disk, ACPI and MAC |
| `host/isolation.sh` | Isolates both machines and checks it from the host |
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
| Bundled apps | Configurable, no default list | Ready-made list |
| Changing hardware identity | No | Yes |
| Levels | No, packages are chosen by hand | Three |
| Warning when protection or updates come back | Not included | Yes |
| Network isolation test | Not included | Two scripts, host and guest |
| Windows versions | 10 and later | 10 only |
| Maintenance | Mandiant's team | `manifest.json` is updated by hand |

If you need a wide range of tools, use [FLARE-VM](https://github.com/mandiant/flare-vm). This project is independent of it and contains none of its code.

## What stays visible
VirtualBox's PCI device IDs (`80EE`), timing differences, and the analysis tools themselves. The aim is to make detection harder. It cannot be prevented completely.

## Related projects
Each project works alone. Together they form a complete lab.
- [byt3-control](https://github.com/UnRev0k3d/byt3-control): the Debian machine that plays the internet for this VM and records its traffic.
- [byt3-lab](https://github.com/UnRev0k3d/byt3-lab): harmless training programs and analysis cases for beginners.

This repository does not redistribute any tool. Each has its own licence. Binary Ninja Free is for non-commercial use.

License: MIT.
