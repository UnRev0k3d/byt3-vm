# Building a malware analysis lab from scratch

English | [العربية](GUIDE.ar.md)

Two machines on your computer: **Windows** runs the sample, and **Debian** plays the internet for it and records everything it sends. Neither reaches the real internet during analysis.

```mermaid
flowchart LR
  W["Windows<br/>10.10.10.10"] -->|"internal network malnet"| D["Debian<br/>10.10.10.1"]
  D -. "second card for management, unplugged during analysis" .-> H["Your computer"]
  W -. "no route" .-x I["Internet"]
```

> [!WARNING]
> `setup.ps1` turns off protection and updates and has no undo. Run it only inside a virtual machine, after a snapshot. A VM lowers the risk but does not remove it: keep VirtualBox updated, and do not analyse on a computer holding data you cannot afford to lose.

## What you need

| | Reasonable minimum |
|---|---|
| Your computer | Linux with VirtualBox 7, 16 GB of memory, 100 GB free |
| Windows | Windows 10 64-bit (22H2) from Microsoft, 4 to 6 GB of memory, 100 GB dynamic disk |
| Debian | Debian 13, 2 GB of memory, 20 GB disk |
| Projects | `byt3-vm` for Windows, `byt3-control` for Debian, `byt3-lab` for training (optional) |

The scripts in `host/` are written for Linux. On another system everything inside the two machines works the same, and you set up the network in the VirtualBox window.

## 1. Debian
1. **Download the right image.** From the [official download folder](https://cdimage.debian.org/debian-cd/current/amd64/iso-cd/) take the file named `debian-13.x.x-amd64-netinst.iso`, not `edu` or `mac`.
   - This is the same small image that is used for USB sticks (netinst). There is no separate "server" edition: your choices in the installer make it a server.
   - You do not need a USB stick. Select the ISO file directly when creating the VM.
   - To check it: `sha256sum FILE.iso`, and compare with `SHA256SUMS` in the same folder.
2. Create the VM with two network cards: the first **Internal Network** named `malnet`, the second **NAT**.
3. During installation:
   - Network card: choose the second one (usually `enp0s8`). The first has no internet.
   - Root password: leave it empty, so that your user gets `sudo`.
   - Software selection: clear the desktop environment and GNOME, keep `standard system utilities`. Add `SSH server` if you want to copy pcap files to your computer.
4. Install `byt3-control`:
   ```bash
   sudo apt install -y git
   git clone https://github.com/UnRev0k3d/byt3-control && cd byt3-control
   sudo ./debian/install.sh
   sudo lab start test && sudo lab status && sudo lab stop
   ```

## 2. Windows
1. Create the VM with one NAT card. Leave Shared Clipboard and Drag and Drop off, add no shared folders, and do not install Guest Additions.
2. Install Windows with a local account whose name has English letters and no spaces, then shut it down.
3. On your computer, give it a new hardware identity:
   ```bash
   ./host/new-identity.sh WINDOWS_VM
   ```
4. Start Windows and turn **Tamper Protection** off by hand: Windows Security, Virus & threat protection, Manage settings. Windows does not let any script do this.
5. Take a snapshot. This is your way back if you want to start over.

## 3. The one command
Inside Windows, download this project from its GitHub page (Code, then Download ZIP). Extract it, enter the `guest` folder, and open PowerShell there as administrator:
```powershell
Set-ExecutionPolicy -Scope Process Bypass -Force
.\setup.ps1
```
It asks for the level and the Binary Ninja licence, then continues alone and restarts twice. Sign in after each restart. The `advanced` level took about 20 minutes in our test, depending on the internet connection.

| Step | What happens |
|---|---|
| `prepare.ps1` | Updates and Defender off; OneDrive, Copilot and bundled apps removed; less tracking |
| `install.ps1` | Downloads only the missing tools from their sources and verifies them |
| `replace-edge.ps1` | Removes Edge; Helium becomes the browser. To keep Edge: `-KeepEdge` |
| `setup-shell.ps1` | Right-click menu, shortcuts sorted into folders, tools guide |
| `hide-vm.ps1` | Hides VM traces. To skip: `-NoHide` |
| `watch.ps1` | Installs a watcher that warns you if something comes back. To skip: `-NoWatch` |
| `verify.ps1` | Final check 7 minutes after boot, because Windows turns some things back on late |

If a step stops, read the reason, fix it, and run `.\setup.ps1` again. It continues from the same place.

**What is left for you:** open `report.md` on the desktop and read "Needs attention":
- **Npcap** is downloaded for you, but its free edition cannot be installed silently. Without it Wireshark captures nothing.
- **Default browser:** choose Helium in Settings, Apps, Default apps. Windows does not let a script do this, and without it HTML files open in Internet Explorer.
- **HxD** is optional and its site refuses automatic downloads. ImHex does the same job.

## 4. Isolation
After all downloads are finished. Inside Windows, then on your computer:
```powershell
.\network.ps1 -Lab
```
```bash
./host/isolation.sh manage-off DEBIAN_VM
./host/isolation.sh on WINDOWS_VM DEBIAN_VM
```
Then prove it with two tests inside Windows:

| State | Command | Expected |
|---|---|---|
| Debian running, `lab` stopped | `.\test-isolation.ps1 -NoServer` | No address answers at all. This is the strictest test |
| After `sudo lab start` | `.\test-isolation.ps1` | Only the fake internet answers |

Both must print `ISOLATED`, and so must `isolation.sh check`. **If a single line says FAILED, do not run any sample.**

> [!NOTE]
> Do not test isolation with `ping 8.8.8.8` while `lab` is running. Debian answers for every address, so the internet seems to be there. That is why the script asks for the certificates of real servers.

## 5. The clean snapshot
1. Check that the tools open and that `report.md` shows no failures.
2. Delete the installers and setup files: `.\verify.ps1 -Cleanup`
3. Shut both machines down and take a snapshot of each, named for example `clean`.
4. Delete older snapshots to save space.

## 6. Every analysis session
1. Go back to `clean`, and move the sample in as a password-protected archive.
2. `./host/isolation.sh check WINDOWS_VM DEBIAN_VM`
3. On Debian: `sudo lab start sample1`
4. Analyse the file statically and write down your hypothesis. Then start Process Monitor, Regshot and Wireshark, and only then the sample.
5. On Debian: `sudo lab stop`. The capture is in `~/captures`.
6. Shut Windows down, then copy the pcap to your computer:
   ```bash
   VBoxManage modifyvm DEBIAN_VM --natpf2 "ssh,tcp,127.0.0.1,2222,,22"   # once, with Debian powered off
   ./host/isolation.sh manage-on DEBIAN_VM
   scp -P 2222 'USER@127.0.0.1:captures/*.pcap' .
   ./host/isolation.sh manage-off DEBIAN_VM
   ```
7. Go back to `clean`. Do not keep working on a machine that has run a sample.

Wireshark filters to start with: `dns`, `http.request`, `tcp.flags.syn == 1 && tcp.flags.ack == 0`, `tls.handshake.extensions_server_name`.

Start with the `byt3-lab` samples: harmless training programs that produce real files, registry changes and traffic.

## If a warning appears
The watcher looks 8 minutes after sign-in and then once an hour. It shows a message only if something that was turned off is on again.

| What came back | Why it matters |
|---|---|
| Defender or Tamper Protection | It can delete your samples and tools, or upload them to Microsoft |
| Windows Update | It can restart the VM in the middle of your work, and adds traffic to your capture |
| Windows firewall | It can block the sample, so you see less than it really does |
| OneDrive or Edge | Extra traffic, and OneDrive can copy your files to the cloud |

Do not start a sample. Go back to the `clean` snapshot, which is the surest fix. If the snapshot has the same problem, run `prepare.ps1`, restart, and take a new one. A capture made while the warning was showing may contain traffic that is not from the sample.

## Problems we met

| Problem | Cause and solution |
|---|---|
| Windows Update comes back | The repair service `WaaSMedicSvc`, the Store's `InstallService` and the language components task turn it on. The script closes all three, so the Store stops too |
| Tools disappear after installation | Defender deleted them. Run `prepare.ps1`, restart, then `install.ps1` |
| Another installation is running | Windows is finishing its own work after boot. `setup.ps1` waits for it |
| A download fails its hash check | A newer version was released. Update `version` and `sha256` in `manifest.json` from the vendor's site. Do not skip the check |
| Both machines close suddenly | Your computer ran out of memory. Leave at least 3 GB outside the VMs |
| The disk cannot be enlarged | VirtualBox refuses while snapshots exist. Enlarge it before the first one |
| The sample does nothing | It may have detected the VM, wait for a specific answer, or stop because every domain answers. Make its domain non-existent in the DNS rules |

## Limits
- Hiding makes detection harder, not impossible: VirtualBox's PCI ID stays visible.
- HTTPS content is not visible if the sample checks the certificate. The domain name still shows in DNS.
- Escaping a VM is rare but possible. Do not open files from an infected machine on your computer, and treat the pcap as a dangerous file.
