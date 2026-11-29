#!/bin/bash
# Copia en casa del respaldo del correo de 07 (acordado con 07 el 2026-11-28).
#
# QUÉ HACE: cada día baja del VPS los paquetes correo-*.tar.gz que 07 deja en
# /var/backups/07_correo/ (llave DKIM, Maildir y MANIFIESTO.json con SHA-256),
# comprueba cada uno entero contra su manifiesto (comprobar_correo.py: tamaño y
# sha256 por archivo, sin enlaces ni rutas hostiles, llave DKIM presente) y
# aplica la retención de aquí. Es la prueba de restauración que piden NIST SP
# 800-34 y CIS Controls v8 (11.5), hecha con código propio: no se ejecuta nada
# que venga del VPS.
#
# EN CLARO, POR DECISIÓN DEL RESPONSABLE (2026-11-28 14:37, en la sesión de
# 07): no se cifra con age. La llave DKIM viaja por SSH y se guarda sin cifrar,
# así que el destino es 0700 de un usuario propio: ni Samba (publica datos/)
# ni nasd (corre como «nas») pueden leerlo.
#
# POR QUÉ UN TEMPORIZADOR Y NO DENTRO DE nasd: nasd es el proceso expuesto a
# Internet. Darle una llave que entra al VPS uniría dos superficies que hoy
# están separadas. Es el mismo patrón que el DDNS y que 17_respaldar_identidad.sh.
#
# DEL LADO DEL VPS (lo monta 06): usuario respaldo07, llave forzada a
# «rrsync -ro /var/backups/07_correo/»: solo lectura, rutas relativas a esa
# carpeta (de ahí el «./»), sin shell ni reenvío de puertos (restrict).
#
# Uso:  sudo ./24_respaldo_correo.sh --instalar   usuario, llave, unidades (sin activar)
#       sudo systemctl start nas-respaldo-correo   prueba: una bajada a mano
#       sudo ./24_respaldo_correo.sh --activar    activa el temporizador diario

set -euo pipefail

USUARIO=correo07
CASA=/var/lib/nas-correo07
LLAVE="$CASA/id_ed25519"
CONOCIDOS="$CASA/known_hosts"
DESTINO=/srv/nas/correo07
EJECUTABLE=/usr/local/sbin/nas-respaldo-correo
BIBLIOTECA=/usr/local/lib/nas-correo07
COMPROBADOR="python3 -B $BIBLIOTECA/comprobar_correo.py"
SERVICIO=/etc/systemd/system/nas-respaldo-correo.service
TEMPORIZADOR=/etc/systemd/system/nas-respaldo-correo.timer

REMOTO=respaldo07@mx.example.org
# Llave pública del servidor SSH del VPS, fijada aquí. Huella comprobada el
# 2026-11-28 contra la que dio 07: SHA256:8bX/qfEt7Cp0+tpHRJhyMkUigS1h0QPqQgg8nCxZjOU.
# Si 06 la cambia, se actualiza esta línea; nunca se acepta una nueva sola.
HOST_KEY='mx.example.org ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIDxunO2M10zRm8HA0gk8nITl07k/L1FFVRqd4h0BFt1Z'

# Retención: el VPS guarda 14 paquetes. Aquí se guardan 60 días, y nunca menos
# de los 14 más recientes, para que un VPS que deja de producir no vacíe la
# copia de casa por antigüedad.
DIAS=60
MINIMO=14
# Sin este margen libre no se baja nada: el volumen es también el de las fotos.
LIBRE_MIN_KIB=$((5 * 1024 * 1024))

rojo()  { printf '\033[31m%s\033[0m\n' "$*"; }
verde() { printf '\033[32m%s\033[0m\n' "$*"; }
aviso() { printf '\033[33m%s\033[0m\n' "$*"; }
diario() { logger -t nas-respaldo-correo -p "user.$1" "$2"; }

# ---------------------------------------------------------------------------
# La bajada. Es lo único que hace el temporizador, como $USUARIO.
# ---------------------------------------------------------------------------
bajar() {
  [ "$(id -un)" = "$USUARIO" ] || { rojo "--bajar corre como $USUARIO: use systemctl start nas-respaldo-correo"; exit 1; }
  # Sin volumen montado no se baja nada: acabaría en la memoria de arranque.
  if ! mountpoint -q /srv/nas; then
    diario err "El volumen /srv/nas NO está montado: no se baja nada"
    exit 1
  fi
  local libre
  libre=$(df -Pk "$DESTINO" | awk 'NR==2 {print $4}')
  if [ "$libre" -lt "$LIBRE_MIN_KIB" ]; then
    diario err "Quedan ${libre} KiB libres, menos del margen: no se baja nada"
    exit 1
  fi

  # Solo los paquetes, aunque rrsync ya limita la carpeta. --delay-updates deja
  # cada archivo con su nombre final solo cuando llegó entero. --chmod porque -a
  # copiaría los permisos del VPS (0640 y 0750, medido en la primera bajada) y
  # aquí la llave DKIM tiene que quedar solo para $USUARIO.
  rsync -a --chmod=D0700,F0600 --partial-dir=.parcial --delay-updates --timeout=300 \
    --include='correo-*.tar.gz' --exclude='*' \
    -e "ssh -i $LLAVE -o IdentitiesOnly=yes -o BatchMode=yes -o StrictHostKeyChecking=yes -o UserKnownHostsFile=$CONOCIDOS -o CheckHostIP=no -o UpdateHostKeys=no -o ConnectTimeout=30" \
    "$REMOTO:./" "$DESTINO/"

  # Cada paquete se comprueba una vez, entero, contra su manifiesto. La lista se
  # llama .verificados (antes .comprobados, cuando solo se miraba tar -tzf) para
  # que los paquetes viejos pasen también por la comprobación completa.
  local comprobados="$DESTINO/.verificados" malos=0 n=0 f motivo
  touch "$comprobados"
  rm -f -- "$DESTINO/.comprobados"
  # El glob sale ordenado y el nombre lleva la fecha en UTC: el orden del
  # arreglo es el orden en el tiempo, del más viejo al más nuevo.
  shopt -s nullglob
  local paquetes=("$DESTINO"/correo-*.tar.gz)
  for f in "${paquetes[@]}"; do
    grep -qxF "${f##*/}" "$comprobados" && continue
    if motivo=$($COMPROBADOR "$f" 2>&1); then
      echo "${f##*/}" >> "$comprobados"
      n=$((n + 1))
    else
      # Se aparta y no se borra: queda como prueba, deja de contar entre los
      # $MINIMO protegidos y la próxima pasada lo vuelve a bajar del VPS.
      install -d -m 0700 "$DESTINO/.danados"
      mv -f -- "$f" "$DESTINO/.danados/"
      diario err "Paquete dañado, apartado en .danados/: ${f##*/} (${motivo%%$'\n'*})"
      malos=$((malos + 1))
    fi
  done
  paquetes=("$DESTINO"/correo-*.tar.gz)

  # Retención: fuera los de más de $DIAS días, salvo los $MINIMO más recientes,
  # que son los últimos del arreglo y no entran en el recorrido.
  local i borrados=0
  for ((i = ${#paquetes[@]} - MINIMO - 1; i >= 0; i--)); do
    f=${paquetes[i]}
    if [ -n "$(find "$f" -maxdepth 0 -mtime +"$DIAS")" ]; then
      rm -f -- "$f"
      grep -vxF "${f##*/}" "$comprobados" > "$comprobados.nuevo" || true
      mv -f -- "$comprobados.nuevo" "$comprobados"
      diario info "Retención: borrado ${f##*/}"
      borrados=$((borrados + 1))
    fi
  done

  local total=$((${#paquetes[@]} - borrados))
  if [ "$malos" -gt 0 ]; then
    diario err "Bajada con $malos paquete(s) dañado(s); $total en casa"
    exit 1
  fi
  diario info "Bajada correcta: $n nuevo(s) comprobado(s), $total en casa"
}

instalar() {
  [ "$(id -u)" -eq 0 ] || { rojo "Ejecute con sudo."; exit 1; }
  command -v rsync > /dev/null || { rojo "Falta rsync."; exit 1; }
  mountpoint -q /srv/nas || { rojo "El volumen /srv/nas no está montado."; exit 1; }

  if ! id "$USUARIO" > /dev/null 2>&1; then
    useradd --system --home-dir "$CASA" --no-create-home --shell /usr/sbin/nologin "$USUARIO"
  fi
  install -d -m 0700 -o "$USUARIO" -g "$USUARIO" "$CASA" "$CASA/.ssh" "$DESTINO"

  # Una llave solo para esto. Se genera aquí y la privada no sale nunca del nodo.
  if [ ! -f "$LLAVE" ]; then
    sudo -u "$USUARIO" ssh-keygen -q -t ed25519 -N '' -C 'nas-respaldo-correo07' -f "$LLAVE"
  fi
  printf '%s\n' "$HOST_KEY" > "$CONOCIDOS"
  chown "$USUARIO:$USUARIO" "$CONOCIDOS"
  chmod 0600 "$CONOCIDOS"

  ORIGEN=$(readlink -f "${BASH_SOURCE[0]}")
  install -m 0755 -o root -g root "$ORIGEN" "$EJECUTABLE"
  # El comprobador va junto a este guion en el repositorio.
  install -d -m 0755 -o root -g root "$BIBLIOTECA"
  install -m 0644 -o root -g root "$(dirname "$ORIGEN")/comprobar_correo.py" "$BIBLIOTECA/comprobar_correo.py"

  cat > "$SERVICIO" <<EOF
# Generado por 20_APROVISIONAMIENTO/24_respaldo_correo.sh. NO editar (P1).
[Unit]
Description=Bajar a casa el respaldo del correo de 07
RequiresMountsFor=/srv/nas
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
User=$USUARIO
Group=$USUARIO
ExecStart=$EJECUTABLE --bajar
TimeoutStartSec=2h
Nice=10
IOSchedulingClass=idle
UMask=0077
ProtectSystem=strict
ReadWritePaths=$DESTINO
ProtectHome=yes
PrivateTmp=yes
NoNewPrivileges=yes
EOF

  # 07 publica a las 08:15 UTC ±10 min (02:05-02:25 aquí). A las 03:00 ya está,
  # y queda fuera de la franja de 05:00 a 06:30 en que el nodo se actualiza.
  cat > "$TEMPORIZADOR" <<EOF
# Generado por 20_APROVISIONAMIENTO/24_respaldo_correo.sh. NO editar (P1).
[Unit]
Description=Bajar a casa el respaldo del correo de 07, cada dia

[Timer]
OnCalendar=*-*-* 03:00
RandomizedDelaySec=10min
Persistent=true

[Install]
WantedBy=timers.target
EOF

  systemctl daemon-reload
  verde "Instalado sin activar. Llave pública para 06 (usuario respaldo07):"
  cat "$LLAVE.pub"
  aviso "Siguiente: probar con «sudo systemctl start nas-respaldo-correo» y después --activar."
}

activar() {
  [ "$(id -u)" -eq 0 ] || { rojo "Ejecute con sudo."; exit 1; }
  systemctl enable --now nas-respaldo-correo.timer > /dev/null 2>&1
  verde "Temporizador activo: $(systemctl show nas-respaldo-correo.timer -p NextElapseUSecRealtime --value)"
}

case "${1:-}" in
  --instalar) instalar ;;
  --bajar)    bajar ;;
  --activar)  activar ;;
  *) echo 'Uso: sudo ./24_respaldo_correo.sh --instalar | --activar   (--bajar lo usa el temporizador)' >&2; exit 1 ;;
esac
