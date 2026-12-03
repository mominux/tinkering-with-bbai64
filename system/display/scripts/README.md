## **Part 1 — Fresh-install display workaround**

### **1.1 Download the installation script**

Download the script⁠

The script:

- Verifies that it is running on a BeagleBone AI-64.
- Checks that the boot partition is mounted.
- Detects and modifies the default extlinux boot entry.
- Preserves existing kernel arguments, root partition configuration and other boot entries.
- Creates a timestamped backup of `extlinux.conf`.
- Installs a persistent udev rule for TIDSS.
- Applies the runtime PM workaround immediately.
- Supports repeated execution without duplicating kernel parameters.
- Provides a dry-run mode.

It does not modify the kernel image, disable DPMS, change the default systemd target or automatically reboot the board.

### **1.2 Installation procedure**

For a fresh installation, boot the board with the LCD disconnected if necessary, connect through UART or SSH, and copy the script to the board.

First, preview the proposed changes:

```
sudo python3 bbai64-display-workaround.py --dry-run
```

Check that the displayed boot partition and selected boot entry correspond to your intended installation.

Apply the changes:

```
sudo python3 bbai64-display-workaround.py
```

Then shut down the board:

```
sudo poweroff
```

Connect the LCD and power the board on.

### **1.3 Persistent runtime PM configuration**

The script installs the following udev rule:

```
ACTION=="add|bind", SUBSYSTEM=="platform", KERNEL=="4a00000.dss", TEST=="power/control", ATTR{power/control}:="on"
```

This targets only the TI display subsystem and applies the policy during device discovery or driver binding. The syntax follows the official [udev documentation](https://www.freedesktop.org/software/systemd/man/latest/udev.html?utm_source=chatgpt.com).&#x20;

[image](https://www.google.com/s2/favicons?domain=https://freedesktop.org\&sz=32)

freedesktop.org



Unlike a temporary write to sysfs, the installed rule is intended to reapply the configuration after reboot.

### **1.4 Post-installation verification**

| Verification command                                             | Expected result               |
| ---------------------------------------------------------------- | ----------------------------- |
| `cat /proc/cmdline`                                              | Both kernel arguments present |
| `cat /sys/module/drm_kms_helper/parameters/fbdev_emulation`      | `N`                           |
| `cat /sys/bus/platform/devices/4a00000.dss/power/control`        | `on`                          |
| `cat /sys/bus/platform/devices/4a00000.dss/power/runtime_status` | `active`                      |
| `systemctl is-active lightdm`                                    | `active` on the XFCE image    |

We should then repeat a DPMS Off → On test and verify that the graphical interface returns.

### **1.5 Important note about microSD-to-eMMC flashing**

As we discovered previously, the BeagleBoard flasher can regenerate the target's extlinux configuration.

**microSD**

Workarounds installed

BeagleBoard eMMC flasher

**eMMC**

Boot configuration may be regenerated

**Remove microSD, boot from eMMC and rerun script**

Verify both workarounds on the target installation

Do not assume that applying the workaround to the microSD installation automatically fixes the eMMC boot configuration.

### **1.6 Rollback procedure**

To restore normal TIDSS runtime power management:

```
sudo rm /etc/udev/rules.d/99-bbai64-display-pm.rules
sudo udevadm control --reload-rules
```

```
echo auto | sudo tee \
/sys/bus/platform/devices/4a00000.dss/power/control
```

To undo the cold-boot workaround, restore the original `extlinux.conf` from the timestamped backup, provided no subsequent boot configuration changes would be lost.

### **1.7 Script validation status**

| Test                                       | Result  |
| ------------------------------------------ | ------- |
| Python execution and argument parsing      | Passed  |
| microSD boot configuration selection       | Passed  |
| eMMC boot configuration selection          | Passed  |
| Preservation of other boot entries         | Passed  |
| Repeated execution of configuration parser | Passed  |
| Duplicate kernel argument handling         | Passed  |
| Rejection of duplicate boot labels         | Passed  |
| Protection against editing flasher entries | Passed  |
| Installation on physical BeagleBone        | Pending |
| Persistence after cold reboot              | Pending |

I tested the configuration-editing logic using representative microSD and eMMC configurations. I have not executed the installer on physical BeagleBone hardware.

The two underlying workarounds have been verified on your board, but the automated installer and its persistence mechanism still require hardware validation.
