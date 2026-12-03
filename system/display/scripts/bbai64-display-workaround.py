#!/usr/bin/env python3
"""Install the tested BBAI-64 display workarounds. Run on the target board."""
import argparse
import difflib
import os
from pathlib import Path
import re
import stat
import subprocess
import tempfile
from datetime import datetime, timezone

BOOT = Path('/boot/firmware')
CONF = BOOT / 'extlinux/extlinux.conf'
POWER = Path('/sys/bus/platform/devices/4a00000.dss/power/control')
RULE = Path('/etc/udev/rules.d/99-bbai64-display-pm.rules')
RULE_TEXT = ('# BBAI-64 temporary display wake workaround; remove after a kernel fix.\n'
             'ACTION=="add|bind", SUBSYSTEM=="platform", KERNEL=="4a00000.dss", '
             'TEST=="power/control", ATTR{power/control}:="on"\n')
PARAMS = {'plymouth.enable': '0', 'drm_kms_helper.fbdev_emulation': '0'}


def edit_config(text, requested=None):
    """Change only the selected boot entry; reject ambiguous or unsafe input."""
    lines = text.splitlines(keepends=True)
    labels, defaults, menu_defaults = [], [], []
    for i, line in enumerate(lines):
        match = re.match(r'^\s*(label|default)\s+([^\r\n]+)', line, re.I)
        if match:
            kind, name = match.group(1).lower(), match.group(2).strip()
            (labels if kind == 'label' else defaults).append((i, name))
        elif re.fullmatch(r'\s*menu\s+default\s*', line, re.I) and labels:
            menu_defaults.append(labels[-1][1])
    names = [name for _, name in labels]
    if not labels or len(set(names)) != len(names):
        raise ValueError('Missing or duplicate LABEL entries; inspect extlinux.conf manually.')
    candidates = set([name for _, name in defaults] + menu_defaults)
    if requested is not None:
        name = requested
    elif len(candidates) == 1:
        name = candidates.pop()
    elif not candidates and len(labels) == 1:
        name = names[0]
    else:
        raise ValueError('Ambiguous default. Inspect the boot menu and use --label with the exact normal entry.')
    if name not in names:
        raise ValueError(f'Boot label not found: {name!r}')
    if re.search(r'\b(copy|flash|flasher)\b', name, re.I):
        raise ValueError('Refusing to edit a flash/copy entry.')
    n = names.index(name)
    start = labels[n][0]
    end = labels[n+1][0] if n+1 < len(labels) else len(lines)
    entries = [i for i in range(start+1, end) if re.match(r'^\s*append\s+', lines[i], re.I)]
    if len(entries) != 1:
        raise ValueError('Selected entry must contain exactly one APPEND line.')
    i = entries[0]
    line = lines[i]
    m = re.fullmatch(r'([ \t]*append[ \t]+)([^\r\n]*)(\r?\n)?', line, re.I)
    if not m:
        raise ValueError('Unsupported APPEND syntax.')
    prefix, args, ending = m.groups()
    if '#' in args or args.rstrip().endswith('\\'):
        raise ValueError('Inline comment or continuation in APPEND; edit manually.')
    if 'init=/usr/sbin/init-beagle-flasher' in args or args.strip() == '-':
        raise ValueError('Refusing to edit a flasher or empty APPEND line.')
    # Preserve all unrelated arguments, including their spacing and quoting.
    for key, value in PARAMS.items():
        pattern = r'(?<!\S)' + re.escape(key) + r'(?:=[^\s]+)?(?=\s|$)'
        matches = list(re.finditer(pattern, args))
        if len(matches) == 1 and matches[0].group() == f'{key}={value}':
            continue
        args = re.sub(pattern, '', args).rstrip() + f' {key}={value}'
    lines[i] = prefix + args + (ending or '')
    return ''.join(lines), name


def atomic_write(path, data, mode):
    fd, tmp = tempfile.mkstemp(prefix='.'+path.name+'.', dir=path.parent)
    try:
        with os.fdopen(fd, 'wb') as f:
            f.write(data)
            if stat.S_IMODE(os.fstat(f.fileno()).st_mode) != mode:
                os.fchmod(f.fileno(), mode)
            f.flush()
            os.fsync(f.fileno())
        os.replace(tmp, path)
    finally:
        if os.path.exists(tmp):
            os.unlink(tmp)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--dry-run', action='store_true', help='Show changes without writing anything')
    parser.add_argument('--label', help='Explicit normal boot label if default is ambiguous')
    opts = parser.parse_args()
    if os.geteuid() != 0:
        raise ValueError('Run using sudo on the BeagleBone AI-64.')
    model = Path('/proc/device-tree/model').read_bytes().rstrip(b'\0').decode()
    if not re.search(r'beaglebone[ -]*ai-?64', model, re.I):
        raise ValueError(f'Unsupported board: {model}')
    if not os.path.ismount(BOOT):
        raise ValueError(f'{BOOT} is not mounted. Refusing to edit a hidden mountpoint.')
    if not CONF.is_file() or CONF.is_symlink() or not POWER.is_file():
        raise ValueError('Expected extlinux configuration or TIDSS runtime PM interface missing.')
    if RULE.is_symlink() or (RULE.exists() and RULE.read_text() != RULE_TEXT):
        raise ValueError(f'Unexpected existing rule {RULE}; inspect manually.')
    if not Path('/etc/udev/rules.d').is_dir():
        raise ValueError('Expected udev rules directory missing.')
    original = CONF.read_bytes()
    old = original.decode('utf-8')
    new, label = edit_config(old, opts.label)
    policy = POWER.read_text().strip()
    if policy not in ('auto', 'on'):
        raise ValueError(f'Unexpected runtime PM policy: {policy}')
    print(f'Board: {model}\nSelected label: {label}\nTIDSS policy: {policy}')
    subprocess.run(['findmnt', '-n', '-o', 'SOURCE,TARGET', '--target', '/'], check=True)
    subprocess.run(['findmnt', '-n', '-o', 'SOURCE,TARGET', '--mountpoint', str(BOOT)], check=True)
    print(''.join(difflib.unified_diff(old.splitlines(True), new.splitlines(True),
                                     fromfile=str(CONF), tofile='proposed')), end='')
    print(f'Rule: {RULE}\n{RULE_TEXT}', end='')
    if opts.dry_run:
        print('Dry run: no changes made.')
        return
    # Install persistence and set the current device policy first. No reboot is automatic.
    if not RULE.exists():
        atomic_write(RULE, RULE_TEXT.encode(), 0o644)
    subprocess.run(['udevadm', 'control', '--reload-rules'], check=True)
    POWER.write_text('on\n')
    if POWER.read_text().strip() != 'on':
        raise ValueError('TIDSS policy verification failed.')
    if new != old:
        stamp = datetime.now(timezone.utc).strftime('%Y%m%dT%H%M%S%fZ')
        backup = CONF.with_name(f'{CONF.name}.bbai64-{stamp}.bak')
        with backup.open('xb') as f:
            f.write(original)
            f.flush()
            os.fsync(f.fileno())
        print(f'Original boot config backup: {backup}')
        atomic_write(CONF, new.encode(), stat.S_IMODE(CONF.stat().st_mode))
        if CONF.read_bytes() != new.encode():
            raise ValueError('Boot configuration verification failed; restore the backup.')
    else:
        print('Boot arguments already configured; no additional backup needed.')
    os.sync()
    print('Installed. Verify the boot device, then reboot manually and test cold boot and DPMS.')


if __name__ == '__main__':
    try:
        main()
    except (OSError, ValueError, subprocess.CalledProcessError) as exc:
        raise SystemExit(f'ERROR: {exc}\nInstallation may be partial; inspect the boot config and udev rule.')
