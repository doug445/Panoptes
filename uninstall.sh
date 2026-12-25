#!/usr/bin/env bash
#
# Panoptes — the all-seeing network watch
# https://github.com/doug445/Panoptes
#
# Copyright (c) 2026 William MacKinnon <spilled-bowline0j@icloud.com>
# SPDX-License-Identifier: MIT
#
# Removes the tools install.sh placed with their man pages, and the MAC randomization drop-in if it
# is still the one we shipped, the kill-switch service pieces (via
# `warp-killswitch uninstall`) and the tray sudoers rules. Touches nothing
# else: no resolver settings are reverted. If you ran harden-dns.sh or
# warp-killswitch down, undo those with their own commands first —
# harden-dns.sh leaves /etc/NetworkManager/conf.d/00-resolved-dns.conf, the hook
# /etc/NetworkManager/dispatcher.d/50-panoptes-dns, a locked resolved.conf
# (backups beside each, *.bak.<time>) and panoptes-dns-primary.timer (stop it
# with: systemctl disable --now panoptes-dns-primary.timer, then remove
# /etc/systemd/system/panoptes-dns-primary.{service,timer} and
# /usr/local/libexec/panoptes-dns-primary).
#
# Usage:
#   sudo ./uninstall.sh [--dry-run]

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NM_SRC="$ROOT/share/nm/mac-randomization.conf"
NM_CONF=/etc/NetworkManager/conf.d/mac-randomization.conf
SYS_DIR=/usr/local/bin
SYS_MAN=/usr/local/share/man
USER_DIR="${HOME}/.local/bin"
USER_MAN="${HOME}/.local/share/man"
ICON_DIR="${HOME}/.local/share/icons"
if [ -n "${SUDO_USER:-}" ] && [ "$SUDO_USER" != root ]; then
    USER_DIR="$(getent passwd "$SUDO_USER" | cut -d: -f6)/.local/bin"
    USER_MAN="$(getent passwd "$SUDO_USER" | cut -d: -f6)/.local/share/man"
    ICON_DIR="$(getent passwd "$SUDO_USER" | cut -d: -f6)/.local/share/icons"
fi

SYS_TOOLS=(netmaster probesource wifi-recover.sh audit-dns.sh harden-dns.sh warp-killswitch dns-toggle
           panoptes-deps.sh ech-build.sh ech-browsers.sh warp-setup.sh proton-setup.sh
           endpoint-setup.sh persistwatch panoptes-triage)
USER_TOOLS=(netcheck netwatch nettop checkdns dns-tray dns-status.sh warp-tray proton-fallback persistcheck)

DRY=0
[ "${1:-}" = "--dry-run" ] && DRY=1

removed=0
# The kill-switch service pieces first, while the helper that knows them is
# still installed; then the sudoers rules install.sh wrote.
if [ -x "$SYS_DIR/warp-killswitch" ]; then
    if [ "$DRY" -eq 1 ]; then echo "  would run: warp-killswitch uninstall"
    else "$SYS_DIR/warp-killswitch" uninstall | sed 's/^/  /'; fi
fi
# The endpoint component's rules, pack, config and service (packages stay).
if [ -x "$SYS_DIR/endpoint-setup.sh" ]; then
    if [ "$DRY" -eq 1 ]; then echo "  would run: endpoint-setup.sh --uninstall --yes"
    else "$SYS_DIR/endpoint-setup.sh" --uninstall --yes | sed 's/^/  /'; fi
fi
for f in /etc/sudoers.d/panoptes-dns-toggle /etc/sudoers.d/panoptes-warp-killswitch; do
    [ -e "$f" ] || continue
    if [ "$DRY" -eq 1 ]; then echo "  would remove $f"
    else rm -f "$f"; echo "  removed $f"; fi
    removed=$((removed + 1))
done
for f in "${SYS_TOOLS[@]}"; do
    [ -e "$SYS_DIR/$f" ] || continue
    if [ "$DRY" -eq 1 ]; then echo "  would remove $SYS_DIR/$f"
    else rm -f "$SYS_DIR/$f"; echo "  removed $SYS_DIR/$f"; fi
    removed=$((removed + 1))
done
for f in "${USER_TOOLS[@]}"; do
    [ -e "$USER_DIR/$f" ] || continue
    if [ "$DRY" -eq 1 ]; then echo "  would remove $USER_DIR/$f"
    else rm -f "$USER_DIR/$f"; echo "  removed $USER_DIR/$f"; fi
    removed=$((removed + 1))
done
# The man page of each tool above.
drop_man() {  # $1 = man root, then tool names
    local dir=$1 t f; shift
    for t in "$@"; do
        for f in "$dir"/man[0-9]/"$t".[0-9]; do
            [ -e "$f" ] || continue
            if [ "$DRY" -eq 1 ]; then echo "  would remove $f"
            else rm -f "$f"; echo "  removed $f"; fi
            removed=$((removed + 1))
        done
    done
}
drop_man "$SYS_MAN" "${SYS_TOOLS[@]}"
drop_man "$USER_MAN" "${USER_TOOLS[@]}"
# The tray icons install.sh copied from share/icons; only the files we ship.
for src in "$ROOT"/share/icons/*.svg; do
    [ -f "$src" ] || continue
    f="$ICON_DIR/$(basename "$src")"
    [ -e "$f" ] || continue
    if [ "$DRY" -eq 1 ]; then echo "  would remove $f"
    else rm -f "$f"; echo "  removed $f"; fi
    removed=$((removed + 1))
done

# The MAC randomization drop-in. Removed only when it is byte-for-byte the file
# we shipped -- if it has been edited, or predates Panoptes, it is somebody
# else's config and we leave it alone and say so. A copy install.sh displaced
# is put back.
if [ -f "$NM_CONF" ]; then
    if [ -f "$NM_SRC" ] && cmp -s "$NM_SRC" "$NM_CONF"; then
        if [ "$DRY" -eq 1 ]; then
            echo "  would remove $NM_CONF"
            if [ -f "$NM_CONF.pre-panoptes" ]; then
                echo "  would restore $NM_CONF.pre-panoptes -> $NM_CONF"
            fi
        elif [ -f "$NM_CONF.pre-panoptes" ]; then
            mv -f "$NM_CONF.pre-panoptes" "$NM_CONF"
            echo "  restored $NM_CONF from .pre-panoptes"
        else
            rm -f "$NM_CONF"
            echo "  removed $NM_CONF"
        fi
        removed=$((removed + 1))
    else
        echo "  left $NM_CONF alone -- it is not the file Panoptes ships"
    fi
fi

[ "$removed" -eq 0 ] && echo "Nothing to remove." || echo ""
echo "Resolver settings and services were left untouched."
echo "NetworkManager was not restarted; any MAC change reverts on next restart."
