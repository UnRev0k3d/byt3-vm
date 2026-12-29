# Using byt3-vm

English | [العربية](USAGE.ar.md)

Reference for the scripts and for daily use. To build the lab from the beginning read [GUIDE.md](../GUIDE.md).

## How the parts fit together

```mermaid
flowchart LR
  A["new-identity.sh<br/>on your computer"] --> B["setup.ps1<br/>inside Windows"]
  B --> P["prepare"] --> I["install"] --> E["replace-edge"] --> S["setup-shell"] --> H["hide-vm"] --> V["verify"]
  V --> N["network.ps1 and isolation.sh"] --> T["test-isolation.ps1"] --> C["snapshot"]
```

## Where is everything?

| Looking for | Place |
|---|---|
| The tools | The shortcuts folder on the desktop, from `01-Static-PE` to `09-Utilities` |
| Opening a file with a tool | Right-click an exe, dll, sys or scr file, then Open in |
| Command-line tools | Any terminal: `floss`, `capa`, `strings`, `7z` and others |
| Help for each tool | The HTML file on the desktop (Arabic) |
| Random names and the result of each step | `report.md` on the desktop |

Folder names and some program names are random, because some samples look for the names of analysis tools. You do not need to remember them.

## Scripts

### On your computer (Linux)

| Command | Purpose |
|---|---|
| `new-identity.sh VM` | Random hardware identity, with the VM powered off |
| `new-identity.sh VM --profile dell --kind laptop` | A chosen vendor and type: dell, hp, lenovo, asus, acer, msi |
| `new-identity.sh VM --disk-gb 120` | Enlarge the disk, before the first snapshot |
| `new-identity.sh VM --show` or `--revert` | Show the identity, or go back to the original |
| `isolation.sh check WIN DEBIAN` | Check only, changes nothing |
| `isolation.sh on WIN DEBIAN` | Move both machines to the internal network |
| `isolation.sh off WIN` | Put Windows back online. Never after running a sample |
| `isolation.sh manage-on` or `manage-off DEBIAN` | Connect or unplug the management card |

### Inside Windows (PowerShell as administrator)

| Command | Purpose |
|---|---|
| `setup.ps1` | All steps. Options: `-Level`, `-AcceptLicenses`, `-KeepEdge`, `-NoHide`, `-KeepName`, `-NoWatch` |
| `setup.ps1 -Stop` | Do not continue after the next restart |
| `prepare.ps1 -DryRun` | Show what would change |
| `prepare.ps1 -Only Debloat` | One part: Updates, Defender, Debloat, Privacy, Settings |
| `install.ps1 -Level advanced` | Move to a higher level, downloading only the difference |
| `install.ps1 -Only Ghidra,capa` | Specific tools |
| `setup-shell.ps1` or `-Undo` | Add or remove the menu and shortcuts |
| `hide-vm.ps1 -ComputerName NAME` | A computer name of your choice |
| `network.ps1 -Lab` or `-Online` | Lab address or automatic address |
| `test-isolation.ps1` or `-NoServer` | Prove the isolation with the fake internet on or off |
| `watch.ps1` or `-Remove` | Install or remove the watcher that warns when something comes back |
| `verify.ps1` or `-Isolated` | General check |
| `verify.ps1 -Cleanup` | Delete scripts and installers before the final snapshot |
| `show-identity.ps1` | The hardware identity that programs see |

> [!NOTE]
> After `-Cleanup` the scripts and their record of the random names are gone from Windows. To add tools later, go back to a snapshot taken before the cleanup, or build the VM again.

## Adding or updating a tool
Each tool is an entry in `guest/manifest.json`. Copy a similar entry and change:
- `name`, `version`, `category` and `level`
- `url`, from the tool's official site
- `sha256`, as published by the vendor, not calculated from a file you downloaded
- `check`: the program's path after installation, which is how the script knows the tool is present

Then try `.\install.ps1 -Only NAME -DryRun`. To show the tool in the menu and shortcuts, add it to `setup-shell.ps1`.
