# Tinkering with BeagleBone AI-64

A personal engineering playground for exploring, debugging and experimenting with embedded Linux on the BeagleBone AI-64, based on the Texas Instruments J721E (TDA4VM) SoC.

This repository collects practical scripts, technical documentation, debugging notes, experiments and kernel patches developed while investigating the board's hardware and software capabilities. The goal is to make the investigations reproducible and share useful findings with the embedded Linux and BeagleBoard communities.

## Repository contents

| Area | Description |
| --- | --- |
| [System diagnostics](system/scripts/) | Collect system information, kernel configuration, device tree, firmware inventory, driver bindings, power management information and boot logs. |
| [Display workarounds](system/display/scripts/) | Apply temporary workarounds for display initialization and DPMS recovery issues. |

## Available tools

| Tool | Purpose | Documentation |
| --- | --- | --- |
| [`bbai64-collect-system-info.sh`](system/scripts/bbai64-collect-system-info.sh) | Collect a diagnostic baseline without changing system configuration. | [Usage](system/scripts/README.md) |
| [`bbai64-display-workaround.py`](system/display/scripts/bbai64-display-workaround.py) | Configure boot parameters and TIDSS runtime power management to mitigate two observed display failures. | [Usage](system/display/scripts/README.md) |

## Test environment

The initial investigations use the following configuration:

| Component | Configuration |
| --- | --- |
| Board | BeagleBone AI-64 |
| SoC | TI J721E / TDA4VM, SR1.1 |
| Architecture | AArch64 |
| Distribution | Debian 13 (Trixie), BeagleBoard XFCE image |
| Kernel | `7.3.5-arm64-k3-r13` |
| Preemption | `PREEMPT_RT` |
| Graphics | DRM/KMS, TIDSS, Cadence MHDP8546, Xorg, LightDM and XFCE |
| Storage | microSD and eMMC |

Future investigations may use different software versions and configurations. Test-specific details will be documented alongside the corresponding experiments.

## Areas of investigation

- Linux kernel, bootloader and device-tree integration
- Hardware bring-up, firmware and driver initialization
- DRM/KMS, display initialization and runtime power management
- RemoteProc, RPMsg, Cortex-R5F, DSP and PRU
- GPU, hardware cryptography and Edge AI acceleration
- Linux security, eBPF and systemd
- Kernel debugging, tracing, patch development and regression testing

These are areas of interest, not a list of completed or validated features.

## Project status

This is an evolving, experimental repository, not an official BeagleBoard BSP or a production-ready software release.

The manual display workarounds have been verified on the target board. The automated installation and diagnostic scripts still require target-side validation. The exact causes of the display failures and permanent kernel fixes remain under investigation.

Review scripts before running them, especially those requiring root privileges. Review diagnostic archives for sensitive information before sharing them publicly.

## License

See [LICENSE](LICENSE) for licensing information.
