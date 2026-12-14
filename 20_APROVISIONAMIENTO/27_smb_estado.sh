#!/bin/bash
# Ayudante de estado SMB en vivo para el panel /estado de nasd.
#
# Separación de privilegios (Saltzer & Schroeder, mínimo privilegio):
#   - smbstatus exige root; nasd corre como usuario «nas» con NoNewPrivileges=yes.
#   - Este ayudante se activa por socket systemd (/run/nas-smb/estado.sock, 0660
#     root:nas), responde {"escrituras": N} a partir de «smbstatus -L --json»
#     (MS-SMB2 §2.2.13.1.1: FILE_WRITE_DATA | FILE_APPEND_DATA sobre /srv/nas/datos)
#     con caché de 1.5 s y sale solo tras 30 s sin consultas (0 % CPU y 0
#     escrituras a disco cuando nadie mira /estado).
#
# Idempotente. Uso: sudo ./27_smb_estado.sh

set -euo pipefail

BIN=/usr/local/libexec/nas-smb-estado.py
SOCK_UNIT=/etc/systemd/system/nas-smb-estado.socket
SVC_UNIT=/etc/systemd/system/nas-smb-estado.service
DIR_DATOS=/srv/nas/datos

verde() { printf '\033[32m%s\033[0m\n' "$*"; }
rojo()  { printf '\033[31m%s\033[0m\n' "$*"; }

[ "$(id -u)" -eq 0 ] || { rojo "Ejecute con sudo."; exit 1; }
command -v smbstatus >/dev/null 2>&1 || { rojo "Falta smbstatus (Samba no instalado)."; exit 1; }
command -v python3 >/dev/null 2>&1 || { rojo "Falta python3."; exit 1; }
id -g nas >/dev/null 2>&1 || { rojo "Falta el grupo 'nas'."; exit 1; }

install -d -m 0755 -o root -g root /usr/local/libexec

cat > "$BIN" <<'PYEOF'
#!/usr/bin/env python3
"""Ayudante activado por socket systemd que informa escrituras SMB activas."""

import json
import os
import select
import socket
import subprocess
import sys
import time

DATOS_PREFIX = os.environ.get("NAS_SMB_DATOS", "/srv/nas/datos").rstrip("/")
CACHE_TTL_S = 1.5
IDLE_EXIT_S = 30.0

_cache_val = 0
_cache_at = 0.0


def _es_escritura(open_entry: dict) -> bool:
    mask = open_entry.get("access_mask")
    if not isinstance(mask, dict):
        return False
    if mask.get("WRITE_DATA") or mask.get("APPEND_DATA"):
        return True
    raw_hex = mask.get("hex")
    if isinstance(raw_hex, str):
        try:
            # MS-SMB2 §2.2.13.1.1: FILE_WRITE_DATA (0x2) | FILE_APPEND_DATA (0x4)
            return (int(raw_hex, 16) & 0x6) != 0
        except ValueError:
            return False
    return False


def _bajo_datos(service_path: str) -> bool:
    p = (service_path or "").rstrip("/")
    return p == DATOS_PREFIX or p.startswith(DATOS_PREFIX + "/")


def contar_escrituras() -> int:
    global _cache_val, _cache_at
    ahora = time.monotonic()
    if _cache_at > 0 and (ahora - _cache_at) < CACHE_TTL_S:
        return _cache_val

    proc = subprocess.run(
        ["/usr/bin/smbstatus", "-L", "--json"],
        capture_output=True,
        text=True,
        timeout=3,
        check=False,
    )
    if proc.returncode != 0 or not proc.stdout.strip():
        return _cache_val

    data = json.loads(proc.stdout)
    open_files = data.get("open_files") or {}
    total = 0
    for info in open_files.values():
        if not isinstance(info, dict):
            continue
        if not _bajo_datos(info.get("service_path", "")):
            continue
        opens = info.get("opens") or {}
        if any(isinstance(o, dict) and _es_escritura(o) for o in opens.values()):
            total += 1

    _cache_val = total
    _cache_at = ahora
    return total


def main() -> int:
    if os.environ.get("LISTEN_FDS", "0") != "1":
        sys.stderr.write("nas-smb-estado: requiere activación por socket systemd (LISTEN_FDS=1)\n")
        return 1

    srv = socket.fromfd(3, socket.AF_UNIX, socket.SOCK_STREAM)
    srv.setblocking(False)
    try:
        while True:
            ready, _, _ = select.select([srv], [], [], IDLE_EXIT_S)
            if not ready:
                return 0
            try:
                conn, _ = srv.accept()
            except BlockingIOError:
                continue
            with conn:
                conn.settimeout(2.0)
                try:
                    n = contar_escrituras()
                    payload = json.dumps({"escrituras": n}) + "\n"
                    conn.sendall(payload.encode("utf-8"))
                except Exception:
                    pass
    finally:
        srv.close()


if __name__ == "__main__":
    raise SystemExit(main())
PYEOF

chmod 0755 "$BIN"
chown root:root "$BIN"

cat > "$SOCK_UNIT" <<'EOF'
[Unit]
Description=Socket de estado SMB en vivo para nasd

[Socket]
ListenStream=/run/nas-smb/estado.sock
DirectoryMode=0755
SocketUser=root
SocketGroup=nas
SocketMode=0660

[Install]
WantedBy=sockets.target
EOF

cat > "$SVC_UNIT" <<EOF
[Unit]
Description=Ayudante de estado SMB en vivo para nasd
Requires=nas-smb-estado.socket

[Service]
Type=simple
ExecStart=$BIN
Environment=NAS_SMB_DATOS=$DIR_DATOS
User=root
Group=root
ProtectSystem=strict
ProtectHome=yes
PrivateTmp=yes
NoNewPrivileges=yes
MemoryMax=32M
StandardOutput=journal
StandardError=journal
EOF

systemctl daemon-reload
systemctl enable --now nas-smb-estado.socket
verde "nas-smb-estado.socket activo en /run/nas-smb/estado.sock (0660 root:nas)."
