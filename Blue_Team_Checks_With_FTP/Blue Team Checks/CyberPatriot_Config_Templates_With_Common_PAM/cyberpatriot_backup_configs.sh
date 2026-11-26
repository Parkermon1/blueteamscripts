#!/usr/bin/env bash
set -Eeuo pipefail

# Back up all live configuration targets represented in the supplied template ZIP.
# Stage the templates for review; NEVER automatically overwrite live configurations.
# Usage: sudo bash cyberpatriot_backup_configs.sh '/path/to/templates.zip'

if (( EUID != 0 )); then echo 'Run with sudo.' >&2; exit 1; fi
if (( $# != 1 )); then echo "Usage: sudo bash $0 '/path/to/templates.zip'" >&2; exit 1; fi
ZIP=$1
[[ -f $ZIP ]] || { echo "Missing ZIP: $ZIP" >&2; exit 1; }
command -v python3 >/dev/null || { echo 'python3 is required' >&2; exit 1; }

# sudo preserves the calling user's home in SUDO_USER, even though $HOME may be /root.
if [[ -n ${SUDO_USER:-} && ${SUDO_USER} != root ]]; then
    USER_HOME=$(getent passwd "$SUDO_USER" | cut -d: -f6)
    OWNER=$SUDO_USER
else
    USER_HOME=$HOME
    OWNER=$(id -un)
fi
[[ -d $USER_HOME && $USER_HOME == /* ]] || { echo 'Could not resolve home directory.' >&2; exit 1; }
STAMP=$(date +%Y%m%d_%H%M%S)
DEST="$USER_HOME/cyberpatriot-config-backups/$STAMP"
mkdir -p "$DEST/originals" "$DEST/templates" "$DEST/reports"

# Templates are untrusted input. Extract only ordinary files and reject unsafe paths.
python3 - "$ZIP" "$DEST/templates" <<'PY'
import os, pathlib, sys, zipfile
archive, dest = sys.argv[1:]
with zipfile.ZipFile(archive) as z:
    for info in z.infolist():
        if info.is_dir():
            continue
        path = pathlib.PurePosixPath(info.filename)
        if path.is_absolute() or '..' in path.parts or not path.parts:
            raise SystemExit('Unsafe archive entry: ' + info.filename)
        # Store flat by basename; filenames in this specific template bundle are unique.
        out = pathlib.Path(dest) / path.name
        if out.exists():
            raise SystemExit('Duplicate filename: ' + path.name)
        with z.open(info) as src, open(out, 'xb') as dst:
            import shutil
            shutil.copyfileobj(src, dst)
PY

# This is an inventory, not a promise to replace the live files.
# /etc/pam.d and /usr/share/pam-configs are backed up as complete trees.
TARGETS=(
  /etc/security/pwquality.conf.d/99-cyberpatriot.conf
  /etc/security/pwquality.conf
  /etc/security/faillock.conf
  /etc/login.defs
  /etc/sudoers
  /etc/sudoers.d
  /etc/ssh/sshd_config
  /etc/ssh/sshd_config.d
  /etc/sysctl.conf
  /etc/sysctl.d
  /etc/lightdm/lightdm.conf
  /etc/lightdm/lightdm.conf.d
  /etc/modprobe.d
  /etc/security/limits.conf
  /etc/security/limits.d
  /etc/systemd/coredump.conf
  /etc/systemd/coredump.conf.d
  /etc/systemd/journald.conf
  /etc/systemd/journald.conf.d
  /etc/apt/apt.conf.d/20auto-upgrades
  /etc/apt/sources.list
  /etc/apt/sources.list.d
  /etc/vsftpd.conf
  /etc/default/ufw
  /etc/pam.d
  /usr/share/pam-configs
  /etc/nginx/nginx.conf
  /etc/nginx/conf.d
  /etc/nginx/sites-available
  /etc/nginx/sites-enabled
)

REPORT="$DEST/reports/backup-status.txt"
printf 'Timestamp: %s\nSource ZIP: %s\n\n' "$STAMP" "$ZIP" > "$REPORT"
for path in "${TARGETS[@]}"; do
    if [[ -e "$path" || -L "$path" ]]; then
        mkdir -p "$DEST/originals$(dirname "$path")"
        if cp -a -- "$path" "$DEST/originals$path"; then
            printf 'BACKED UP %s\n' "$path" | tee -a "$REPORT"
        else
            printf 'FAILED    %s\n' "$path" | tee -a "$REPORT"
        fi
    else
        printf 'ABSENT    %s\n' "$path" >> "$REPORT"
    fi
done

cat > "$DEST/README.txt" <<'EOF'
BACKUP CONTENTS
  originals/  - snapshots of existing live configuration files and directories
  templates/  - supplied CyberPatriot template files, NOT installed
  reports/    - backup status log

IMPORTANT:
  No live configuration files were changed by this script.
  SETTINGS_ONLY templates must be merged, not copied wholesale.
  PAM common-auth/common-password templates are reference-only and must NOT
  overwrite the active PAM stack. A PAM error can lock out administrator access.
  APT repository templates apply to different distributions; choose the right OS.
  For NGINX, preserve site-specific roots and routes, and validate with nginx -t.
  For SSH, validate with sshd -t and test a second login before closing the first.
  For sudoers, validate with visudo -c.
  Check the image README before applying any template.

The backups can include password hashes and other sensitive configuration data.
Keep this directory private and do not share it publicly.
EOF

# Backups may contain /etc/shadow-adjacent or authentication-sensitive material.
chmod 700 "$DEST" "$DEST/originals" "$DEST/templates" "$DEST/reports"
chmod 600 "$DEST/README.txt" "$REPORT"
# Preserve original file ownership/modes within originals, while making the parent private.
if [[ $OWNER != root ]]; then
    chown "$OWNER":"$(id -gn "$OWNER")" "$USER_HOME/cyberpatriot-config-backups" "$DEST" "$DEST/templates" "$DEST/reports" "$DEST/README.txt" "$REPORT" 2>/dev/null || true
    # Keep originals root-owned and inaccessible to the non-root user: some contain secrets.
    chmod 700 "$DEST/originals"
fi
printf '\nBackup completed: %s\nNo live configuration was replaced.\n' "$DEST"
