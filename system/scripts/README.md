This is a diagnostic collection script. It is designed specifically for our BeagleBone AI-64 hardware bring-up investigation and can be reused before and after each fix.

**bbai64-collect-system-info.sh**

Bash · Version 1.0 · 16 KB


## **1. What the script collects**

| Category         | Collected information                                                                        |
| ---------------- | -------------------------------------------------------------------------------------------- |
| System           | OS, architecture, CPU, memory, storage, systemd version and failed services                  |
| Boot             | Kernel arguments, extlinux configuration, boot files and existing display workaround         |
| Kernel           | Build version, complete configuration, built-in drivers, loaded modules and package metadata |
| Device tree      | Live device tree, compatible strings, device status and firmware properties                  |
| Firmware         | Installed firmware filenames and symbolic links                                              |
| Drivers          | Platform devices, driver bindings, PCI, USB and device nodes                                 |
| RemoteProc       | Processor names, firmware, operational states and recovery configuration                     |
| RPMsg            | Communication devices and associated drivers                                                 |
| GPU              | Driver information and DRM device availability                                               |
| Crypto           | Driver information and registered cryptographic algorithms                                   |
| Power management | Runtime PM states, usage counters, autosuspend delays and power domains                      |
| Security         | BPF, BTF, LSM, kernel security configuration and security-related sysfs settings             |
| Packages         | Installed packages, versions, architectures and APT repositories                             |
| Logs             | Complete available `dmesg`, current boot journal, warnings and subsystem-specific messages   |

## **2. How to use it**

Copy the script to your BeagleBone.

Execute:

```
chmod +x bbai64-collect-system-info.sh
```

```
sudo ./bbai64-collect-system-info.sh
```

The script generates a timestamped compressed archive in your current directory.

You can also specify an existing output directory:

```
sudo ./bbai64-collect-system-info.sh \
    --output-dir /home/mominux
```

## **3. Generated archive structure**

**bbai64-diagnostics-[timestamp]-[id].tar.gz**

system/

System baseline

boot/

Boot configuration

kernel/

Configuration and drivers

devicetree/

Live hardware description

firmware/

Firmware inventory

drivers/

Device bindings

remoteproc/

DSP, R5F, PRU and RPMsg

power/

Runtime PM and power domains

security/

eBPF, BTF and LSM

packages/

Installed software

logs/

Kernel and systemd logs

\_collection/

Collection status and errors

README.txt

The `_collection/status.tsv` file is particularly useful. It identifies successfully collected reports, unavailable interfaces and commands that failed or timed out.

## **4. Safety and validation**

The script does **not** install packages, change kernel parameters, modify device-tree configuration, load drivers, start remote processors, change power management settings or remove our display workarounds.

| Validation                    | Result  |
| ----------------------------- | ------- |
| Bash syntax                   | Passed  |
| Argument handling             | Passed  |
| Archive generation            | Passed  |
| Archive integrity             | Passed  |
| Handling missing utilities    | Passed  |
| Device-tree fallback logic    | Passed  |
| Basic credential filtering    | Passed  |
| Physical BeagleBone execution | Pending |

**Limitations:** I tested the script in a Linux environment, not on physical BeagleBone hardware. If `dtc` is unavailable, the script collects selected live device-tree properties instead of installing it. Credential filtering is best-effort; review the archive before uploading because logs may still contain sensitive information.
