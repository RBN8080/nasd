#!/bin/bash
# Gestión de acceso SMB enjaulado por usuario — ADR-0118.
#
#   ADR-0020          un único UID POSIX (nas) escribe en datos/ (RF-21)
#   ADR-0055          aislamiento por usuario en datos/homeUsers/<usuario>/
#   ADR-0117 / 0118   mínimo 10 caracteres en cuentas no privilegiadas
#   P1                si un cambio no está en un script, no existe
#   P4                cero secretos en el repositorio, argumentos o historial
#
# Da acceso SMB completo (lectura, escritura, creación, renombrado, borrado,
# compatibilidad Windows 11 con firma obligatoria e iOS/macOS vía fruit) a una
# cuenta ya registrada en nasd, enjaulándola estrictamente en su carpeta
# /srv/nas/datos/homeUsers/<usuario>/.
#
# Mantiene la jerarquía del NAS:
#   - El superusuario (nas) conserva [datos] (/srv/nas/datos) y ve todo,
#     incluido homeUsers/<usuario>.
#   - El usuario estándar solo accede a [<usuario>] (/srv/nas/datos/homeUsers/<usuario>)
#     y recibe NT_STATUS_ACCESS_DENIED si intenta abrir [datos].
#   - Con «access based share enum = yes» en [global], al explorar el servidor
#     cada cuenta ve únicamente los recursos a los que tiene acceso.
#
# Uso:
#   sudo ./26_smb_usuario.sh alta <usuario>        habilita recurso SMB enjaulado
#   sudo ./26_smb_usuario.sh clave <usuario>       fija o rota su contraseña SMB (TTY)
#   sudo ./26_smb_usuario.sh baja <usuario>        revoca acceso SMB (no borra archivos)
#   sudo ./26_smb_usuario.sh listar                muestra usuarios SMB configurados
#   sudo ./26_smb_usuario.sh verificar <usuario>   comprueba invariantes de aislamiento

set -euo pipefail
set +x

PUNTO=/srv/nas
CONTENEDOR="$PUNTO/datos/homeUsers"
DUENO_POSIX=nas
REGISTRO_NASD=/var/lib/nasd/usuarios
SMB_CONF=/etc/samba/smb.conf
SMB_USUARIOS=/etc/samba/smb-usuarios.conf
AJUSTES=/etc/nas/ajustes.conf
INSTALADO=/usr/local/sbin/nas-smb-usuario
LOCK=/run/lock/nas-smb-usuario.lock
COMENTARIO_UNIX="Cuenta SMB enjaulada NAS"
MIN_CLAVE=10

rojo()  { printf '\033[31m%s\033[0m\n' "$*"; }
verde() { printf '\033[32m%s\033[0m\n' "$*"; }
aviso() { printf '\033[33m%s\033[0m\n' "$*"; }

uso() {
  cat >&2 <<'FIN'
Uso:
  sudo 26_smb_usuario.sh alta <usuario>        Habilita acceso SMB enjaulado para una cuenta nasd
  sudo 26_smb_usuario.sh clave <usuario>       Fija o actualiza la contraseña SMB (requiere TTY)
  sudo 26_smb_usuario.sh baja <usuario>        Revoca acceso SMB y elimina credencial Samba (no borra datos)
  sudo 26_smb_usuario.sh listar                Lista cuentas SMB enjauladas y su estado
  sudo 26_smb_usuario.sh verificar <usuario>   Comprueba permisos, aislamiento y endurecimiento
FIN
  exit 2
}

requiere_root() {
  [ "$(id -u)" -eq 0 ] || { rojo "Ejecute con sudo."; exit 1; }
}

# Misma lista positiva que autenticacion.NombreValido y fsposix.componenteSeguro
# (ADR-0055), más nombres reservados de sistema y Samba.
validar_nombre() {
  local u="$1"
  if [[ ! "$u" =~ ^[a-z][a-z0-9_-]{1,31}$ ]]; then
    rojo "Nombre inválido '$u': solo minúsculas, dígitos, '-' y '_', empezando por letra (2-32)."
    exit 1
  fi
  case "$u" in
    admin|nas|root|respaldo|nobody|datos|global|homes|printers|homeusers|daemon|bin|sys|www-data|smbd|nmbd|samba)
      rojo "El nombre '$u' está reservado y no puede gestionarse con este script."
      exit 1
      ;;
  esac
}

usuario_en_nasd() {
  local u="$1"
  [ -r "$REGISTRO_NASD" ] || return 1
  awk -F: -v u="$u" '/^[[:space:]]*(#|$)/ {next} $1 == u {ok=1; exit} END {exit !ok}' "$REGISTRO_NASD"
}

usuario_en_samba() {
  local u="$1"
  local cuenta
  cuenta=$(pdbedit -L 2>/dev/null | awk -F: -v u="$u" '$1 == u {c++} END {print c+0}')
  [ "$cuenta" -gt 0 ]
}

instalar_copia_sistema() {
  local origen
  origen=$(readlink -f "${BASH_SOURCE[0]}")
  if [ "$origen" != "$INSTALADO" ]; then
    install -m 0755 -o root -g root "$origen" "$INSTALADO"
  fi
}

verificar_base_samba() {
  mountpoint -q "$PUNTO" || { rojo "$PUNTO no está montado."; exit 1; }
  [ -d "$PUNTO/datos" ] && [ ! -L "$PUNTO/datos" ] || { rojo "Falta $PUNTO/datos o es un enlace."; exit 1; }
  id -u "$DUENO_POSIX" >/dev/null 2>&1 || { rojo "Falta el usuario POSIX '$DUENO_POSIX'."; exit 1; }
  [ -f "$SMB_CONF" ] || { rojo "Falta $SMB_CONF. Ejecute antes 02_instalar_samba.sh."; exit 1; }

  if ! awk -v inc="$SMB_USUARIOS" '
    /^[[:space:]]*[#;]/ {next}
    /^[[:space:]]*include[[:space:]]*=[[:space:]]*/ {
      sub(/^[[:space:]]*include[[:space:]]*=[[:space:]]*/, "")
      sub(/[[:space:]]*$/, "")
      if ($0 == inc) { ok=1; exit }
    }
    END { exit !ok }
  ' "$SMB_CONF"; then
    rojo "$SMB_CONF no incluye $SMB_USUARIOS."
    echo "Actualice $SMB_CONF con 02_instalar_samba.sh antes de usar este script." >&2
    exit 1
  fi

  if [ ! -f "$SMB_USUARIOS" ]; then
    cat > "$SMB_USUARIOS" <<'FIN'
# Generado por 20_APROVISIONAMIENTO/26_smb_usuario.sh — proyecto NAS.
# Recursos SMB enjaulados por usuario (ADR-0118). Gestionar con 26_smb_usuario.sh.
FIN
    chmod 0644 "$SMB_USUARIOS"
    chown root:root "$SMB_USUARIOS"
  fi
}

asegurar_usuario_unix() {
  local u="$1"
  if ! id -u "$u" >/dev/null 2>&1; then
    useradd --system --no-create-home --home-dir /nonexistent \
      --shell /usr/sbin/nologin --comment "$COMENTARIO_UNIX" "$u"
    verde "Usuario POSIX sin login creado: $u (/usr/sbin/nologin)."
    return 0
  fi

  local shell_actual grupos
  shell_actual=$(getent passwd "$u" | cut -d: -f7)
  case "$shell_actual" in
    /usr/sbin/nologin|/sbin/nologin|/bin/false|/usr/bin/false) ;;
    *)
      rojo "El usuario del sistema '$u' ya existe con shell interactiva ($shell_actual). Abortando por seguridad."
      exit 1
      ;;
  esac
  grupos=" $(id -Gn "$u") "
  for g in root sudo adm wheel ssh "$DUENO_POSIX"; do
    case "$grupos" in
      *" $g "*)
        rojo "El usuario '$u' pertenece al grupo privilegiado '$g'. Abortando por seguridad."
        exit 1
        ;;
    esac
  done
}

asegurar_carpeta_usuario() {
  local u="$1"
  local ruta="$CONTENEDOR/$u"

  if [ -L "$CONTENEDOR" ]; then
    rojo "$CONTENEDOR es un enlace simbólico. Abortando."
    exit 1
  fi
  if [ ! -d "$CONTENEDOR" ]; then
    install -d -m 0700 -o "$DUENO_POSIX" -g "$DUENO_POSIX" "$CONTENEDOR"
  fi

  if [ -L "$ruta" ]; then
    rojo "$ruta es un enlace simbólico. Abortando."
    exit 1
  fi
  if [ ! -d "$ruta" ]; then
    install -d -m 0700 -o "$DUENO_POSIX" -g "$DUENO_POSIX" "$ruta"
    verde "Carpeta de usuario creada: $ruta ($DUENO_POSIX:$DUENO_POSIX 0700)."
  else
    local dueno
    dueno=$(stat -c '%U:%G' "$ruta")
    if [ "$dueno" != "$DUENO_POSIX:$DUENO_POSIX" ]; then
      rojo "$ruta pertenece a $dueno y debe pertenecer a $DUENO_POSIX:$DUENO_POSIX (ADR-0020)."
      exit 1
    fi
  fi
}

# Reescribe $SMB_USUARIOS de forma atómica tras validar con testparm una copia
# temporal de smb.conf apuntando al archivo candidato.
aplicar_archivo_usuarios() {
  local candidato="$1"
  local tmpdir tmp_dest=""

  tmpdir=$(mktemp -d /tmp/nas-smb-test.XXXXXX)
  # shellcheck disable=SC2064
  trap "rm -rf -- '$tmpdir' '$tmp_dest'" RETURN

  awk -v viejo="$SMB_USUARIOS" -v nuevo="$candidato" '
    /^[[:space:]]*include[[:space:]]*=[[:space:]]*/ {
      linea = $0
      sub(/^[[:space:]]*include[[:space:]]*=[[:space:]]*/, "", linea)
      sub(/[[:space:]]*$/, "", linea)
      if (linea == viejo) {
        print "include = " nuevo
        next
      }
    }
    { print }
  ' "$SMB_CONF" > "$tmpdir/smb.conf"

  if ! testparm -s "$tmpdir/smb.conf" >/dev/null 2>&1; then
    rojo "testparm rechazó la configuración candidata; no se modificó $SMB_USUARIOS."
    testparm -s "$tmpdir/smb.conf" >&2 || true
    return 1
  fi

  tmp_dest=$(mktemp /etc/samba/.smb-usuarios.XXXXXX)
  # shellcheck disable=SC2064
  trap "rm -rf -- '$tmpdir' '$tmp_dest'" RETURN
  chmod 0644 "$tmp_dest"
  chown root:root "$tmp_dest"
  cat "$candidato" > "$tmp_dest"
  mv -f "$tmp_dest" "$SMB_USUARIOS"
  tmp_dest=""

  if ! testparm -s >/dev/null 2>&1; then
    rojo "testparm falló tras escribir $SMB_USUARIOS."
    return 1
  fi

  # reload (SIGHUP) aplica la configuración sin cortar sesiones SMB activas.
  systemctl reload smbd
}

generar_sin_bloque() {
  local u="$1"
  local salida="$2"
  awk -v ini="# --- inicio:usuario:${u} ---" -v fin="# --- fin:usuario:${u} ---" '
    $0 == ini { saltar=1; next }
    $0 == fin { saltar=0; next }
    !saltar { lineas[++n] = $0 }
    END {
      while (n > 0 && lineas[n] ~ /^[[:space:]]*$/) n--
      for (i = 1; i <= n; i++) print lineas[i]
    }
  ' "$SMB_USUARIOS" > "$salida"
}

escribir_bloque_usuario() {
  local u="$1"
  local ruta="$CONTENEDOR/$u"
  local tmpdir candidato

  tmpdir=$(mktemp -d /tmp/nas-smb-build.XXXXXX)
  # shellcheck disable=SC2064
  trap "rm -rf -- '$tmpdir'" RETURN
  candidato="$tmpdir/smb-usuarios.conf"

  generar_sin_bloque "$u" "$candidato"

  cat >> "$candidato" <<EOF

# --- inicio:usuario:${u} ---
[${u}]
   comment = Carpeta personal de ${u} (ADR-0118)
   path = ${ruta}
   browseable = yes
   read only = no
   guest ok = no
   valid users = ${u}
   force user = ${DUENO_POSIX}
   force group = ${DUENO_POSIX}
   create mask = 0600
   force create mode = 0600
   directory mask = 0700
   force directory mode = 0700
   follow symlinks = no
   wide links = no
# --- fin:usuario:${u} ---
EOF

  aplicar_archivo_usuarios "$candidato"
}

fijar_clave_interactiva() {
  local u="$1"
  if [ ! -t 0 ]; then
    aviso "SIN TERMINAL INTERACTIVA: la contraseña SMB de '$u' NO se ha fijado."
    echo "El recurso [$u] queda cerrado hasta que el responsable ejecute con TTY:"
    echo
    echo "    sudo $INSTALADO clave $u"
    echo
    return 2
  fi

  local clave clave2
  echo "== Contraseña SMB para '$u' =="
  echo "Mínimo $MIN_CLAVE caracteres (ADR-0117 / ADR-0118). Puede coincidir con la web o ser distinta."
  echo
  read -rs -p "Contraseña SMB de $u: " clave; echo
  read -rs -p "Repítala:             " clave2; echo

  if [ "$clave" != "$clave2" ]; then
    unset clave clave2
    rojo "No coinciden. No se ha cambiado nada."
    return 1
  fi
  if [ "${#clave}" -lt "$MIN_CLAVE" ]; then
    unset clave clave2
    rojo "Demasiado corta: mínimo $MIN_CLAVE caracteres. No se ha cambiado nada."
    return 1
  fi

  if usuario_en_samba "$u"; then
    printf '%s\n%s\n' "$clave" "$clave" | smbpasswd -s "$u" >/dev/null
  else
    printf '%s\n%s\n' "$clave" "$clave" | smbpasswd -s -a "$u" >/dev/null
  fi
  unset clave clave2
  smbpasswd -e "$u" >/dev/null
  verde "Contraseña SMB activa para '$u'."
}

obtener_nodo_ip() {
  if [ -f "$AJUSTES" ]; then
    # shellcheck disable=SC1090
    ( . "$AJUSTES"; printf '%s' "${NODO_IP:-}" )
  fi
}

cmd_alta() {
  local u="$1"
  validar_nombre "$u"
  verificar_base_samba

  if ! usuario_en_nasd "$u"; then
    rojo "La cuenta '$u' no existe en el registro de nasd ($REGISTRO_NASD)."
    echo "Déla de alta primero en el panel web (/administracion) o con nasd --crear-usuario." >&2
    exit 1
  fi

  instalar_copia_sistema

  exec 9>"$LOCK"
  flock -x 9

  asegurar_usuario_unix "$u"
  asegurar_carpeta_usuario "$u"
  escribir_bloque_usuario "$u"
  verde "Recurso SMB [$u] configurado en $SMB_USUARIOS y smbd recargado."

  local falta_clave=0
  if usuario_en_samba "$u"; then
    echo "El usuario '$u' ya tiene credencial en Samba; no se toca su contraseña."
    echo "Para cambiarla: sudo $INSTALADO clave $u"
  else
    local rc=0
    fijar_clave_interactiva "$u" || rc=$?
    if [ "$rc" -eq 2 ]; then
      falta_clave=1
    elif [ "$rc" -ne 0 ]; then
      exit "$rc"
    fi
  fi

  local ip
  ip=$(obtener_nodo_ip)
  ip="${ip:-IP_DEL_NODO}"
  echo
  if [ "$falta_clave" -eq 1 ]; then
    aviso "Alta completada para '$u', PENDIENTE DE CONTRASEÑA SMB (ver arriba)."
  else
    verde "Alta SMB completada para '$u'."
  fi
  printf '  Windows:  \\\\%s\\%s   (usuario: %s)\n' "$ip" "$u" "$u"
  printf '  iOS/Mac:  smb://%s/%s   (usuario: %s)\n' "$ip" "$u" "$u"
  printf '  Raíz:     %s/%s (sin acceso a [datos])\n' "$CONTENEDOR" "$u"
}

cmd_clave() {
  local u="$1"
  validar_nombre "$u"
  verificar_base_samba

  if ! usuario_en_nasd "$u"; then
    rojo "La cuenta '$u' no existe en $REGISTRO_NASD."
    exit 1
  fi
  if ! id -u "$u" >/dev/null 2>&1; then
    rojo "Falta el usuario POSIX '$u'. Ejecute primero: sudo $INSTALADO alta $u"
    exit 1
  fi
  if ! grep -qFx "# --- inicio:usuario:${u} ---" "$SMB_USUARIOS"; then
    rojo "El recurso [$u] no está dado de alta en $SMB_USUARIOS. Ejecute primero: sudo $INSTALADO alta $u"
    exit 1
  fi

  instalar_copia_sistema
  exec 9>"$LOCK"
  flock -x 9
  fijar_clave_interactiva "$u"
}

cmd_baja() {
  local u="$1"
  validar_nombre "$u"
  verificar_base_samba
  instalar_copia_sistema

  exec 9>"$LOCK"
  flock -x 9

  local tmpdir candidato
  tmpdir=$(mktemp -d /tmp/nas-smb-baja.XXXXXX)
  # shellcheck disable=SC2064
  trap "rm -rf -- '$tmpdir'" RETURN
  candidato="$tmpdir/smb-usuarios.conf"

  if grep -qFx "# --- inicio:usuario:${u} ---" "$SMB_USUARIOS"; then
    generar_sin_bloque "$u" "$candidato"
    aplicar_archivo_usuarios "$candidato"
    smbcontrol smbd close-share "$u" >/dev/null 2>&1 || true
    verde "Recurso SMB [$u] retirado de $SMB_USUARIOS y sesiones cerradas."
  else
    echo "El recurso [$u] no figuraba en $SMB_USUARIOS."
  fi

  if usuario_en_samba "$u"; then
    smbpasswd -x "$u" >/dev/null
    verde "Credencial Samba eliminada para '$u'."
  fi

  if id -u "$u" >/dev/null 2>&1; then
    local gecos shell_actual
    gecos=$(getent passwd "$u" | cut -d: -f5)
    shell_actual=$(getent passwd "$u" | cut -d: -f7)
    if [ "$gecos" = "$COMENTARIO_UNIX" ] && [ "$shell_actual" = "/usr/sbin/nologin" ]; then
      userdel "$u"
      verde "Usuario POSIX de servicio '$u' retirado."
    else
      aviso "Usuario POSIX '$u' conservado (no fue creado por este script)."
    fi
  fi

  echo "Nota: no se tocaron los archivos de $CONTENEDOR/$u ni la cuenta web en nasd."
}

cmd_listar() {
  verificar_base_samba
  local usuarios
  usuarios=$(awk '/^# --- inicio:usuario:[^ ]+ ---$/ { sub(/^# --- inicio:usuario:/, ""); sub(/ ---$/, ""); print }' "$SMB_USUARIOS")
  if [ -z "$usuarios" ]; then
    echo "No hay cuentas SMB enjauladas configuradas en $SMB_USUARIOS."
    return 0
  fi

  printf '%-16s %-8s %-8s %-8s %s\n' "USUARIO" "NASD" "SAMBA" "CARPETA" "RUTA"
  local u en_nasd en_smb en_dir ruta
  while IFS= read -r u; do
    [ -n "$u" ] || continue
    ruta="$CONTENEDOR/$u"
    if usuario_en_nasd "$u"; then en_nasd="si"; else en_nasd="NO"; fi
    if usuario_en_samba "$u"; then en_smb="si"; else en_smb="falta"; fi
    if [ -d "$ruta" ] && [ ! -L "$ruta" ]; then en_dir="ok"; else en_dir="FALTA"; fi
    printf '%-16s %-8s %-8s %-8s %s\n' "$u" "$en_nasd" "$en_smb" "$en_dir" "$ruta"
  done <<< "$usuarios"
}

cmd_verificar() {
  local u="$1"
  validar_nombre "$u"

  local ok=0 mal=0 aviso_n=0
  si()   { printf '  \033[32mOK\033[0m       %s\n' "$1"; ok=$((ok+1)); }
  no()   { printf '  \033[31mFALLO\033[0m    %s\n' "$1"; mal=$((mal+1)); }
  pend() { printf '  \033[33mPENDIENTE\033[0m %s\n' "$1"; aviso_n=$((aviso_n+1)); }

  echo "===== Verificación SMB enjaulado: $u (ADR-0118) ====="

  local val
  val=$(testparm -s --parameter-name='access based share enum' 2>/dev/null | tr -d '[:space:]' || true)
  if [ "$val" = "Yes" ]; then si "access based share enum = Yes (oculta recursos ajenos al listar)"; else no "access based share enum = '$val' (esperado: Yes)"; fi

  val=$(testparm -s --parameter-name='server signing' 2>/dev/null | tr -d '[:space:]' || true)
  case "$val" in
    required|mandatory) si "server signing = $val (firma SMB obligatoria)" ;;
    auto|default|if_required) si "server signing = $val (firma SMB negociada, ADR-0120)" ;;
    *) no "server signing = '$val' (esperado: auto/if_required/required/mandatory)" ;;
  esac

  val=$(testparm -s --parameter-name='server min protocol' 2>/dev/null | tr -d '[:space:]' || true)
  case "$val" in
    SMB2|SMB2_02|SMB2_10|SMB3|SMB3_00|SMB3_02|SMB3_11) si "server min protocol = $val (SMB1 deshabilitado)" ;;
    *) no "server min protocol = '$val'" ;;
  esac

  val=$(testparm -v -s --parameter-name='allow insecure wide links' 2>/dev/null | tr -d '[:space:]' || true)
  if [ "$val" = "No" ]; then si "allow insecure wide links = No"; else no "allow insecure wide links = '$val'"; fi

  val=$(testparm -v -s --parameter-name='smb3 unix extensions' 2>/dev/null | tr -d '[:space:]' || true)
  if [ "$val" = "No" ]; then si "smb3 unix extensions = No"; else no "smb3 unix extensions = '$val'"; fi

  val=$(testparm -s --section-name=datos --parameter-name='valid users' 2>/dev/null | sed 's/^[[:space:]]*//;s/[[:space:]]*$//' || true)
  if [ "$val" = "$DUENO_POSIX" ]; then si "[datos] restringido exclusivamente a '$DUENO_POSIX'"; else no "[datos] valid users = '$val' (debe ser solo '$DUENO_POSIX')"; fi

  local ruta="$CONTENEDOR/$u"
  val=$(testparm -s --section-name="$u" --parameter-name=path 2>/dev/null | sed 's/^[[:space:]]*//;s/[[:space:]]*$//' || true)
  if [ "$val" = "$ruta" ]; then si "[$u] enjaulado en $ruta"; else no "[$u] path = '$val' (esperado: $ruta)"; fi

  val=$(testparm -s --section-name="$u" --parameter-name='valid users' 2>/dev/null | sed 's/^[[:space:]]*//;s/[[:space:]]*$//' || true)
  if [ "$val" = "$u" ]; then si "[$u] valid users = $u"; else no "[$u] valid users = '$val'"; fi

  val=$(testparm -s --section-name="$u" --parameter-name='read only' 2>/dev/null | tr -d '[:space:]' || true)
  if [ "$val" = "No" ]; then si "[$u] lectura y escritura completas (read only = No)"; else no "[$u] read only = '$val'"; fi

  val=$(testparm -s --section-name="$u" --parameter-name='force user' 2>/dev/null | tr -d '[:space:]' || true)
  if [ "$val" = "$DUENO_POSIX" ]; then si "[$u] force user = $DUENO_POSIX (ADR-0020 / RF-21)"; else no "[$u] force user = '$val'"; fi

  val=$(testparm -s --section-name="$u" --parameter-name='follow symlinks' 2>/dev/null | tr -d '[:space:]' || true)
  if [ "$val" = "No" ]; then si "[$u] follow symlinks = No"; else no "[$u] follow symlinks = '$val'"; fi

  val=$(testparm -s --section-name="$u" --parameter-name='wide links' 2>/dev/null | tr -d '[:space:]' || true)
  if [ "$val" = "No" ]; then si "[$u] wide links = No"; else no "[$u] wide links = '$val'"; fi

  if [ -d "$ruta" ] && [ ! -L "$ruta" ] && [ "$(stat -c '%U:%G:%a' "$ruta")" = "$DUENO_POSIX:$DUENO_POSIX:700" ]; then
    si "$ruta es directorio real $DUENO_POSIX:$DUENO_POSIX 0700"
  else
    no "$ruta no cumple directorio real $DUENO_POSIX:$DUENO_POSIX 0700"
  fi

  if usuario_en_nasd "$u"; then
    si "'$u' existe en el registro de nasd"
  else
    no "'$u' NO existe en $REGISTRO_NASD"
  fi

  if id -u "$u" >/dev/null 2>&1; then
    local sh_u estado_pw
    sh_u=$(getent passwd "$u" | cut -d: -f7)
    estado_pw=$(passwd -S "$u" 2>/dev/null | awk '{print $2}')
    if [ "$sh_u" = "/usr/sbin/nologin" ] && [ "$estado_pw" = "L" ]; then
      si "Usuario POSIX '$u' sin login (/usr/sbin/nologin, contraseña UNIX bloqueada)"
    else
      no "Usuario POSIX '$u' inesperado (shell=$sh_u, passwd=$estado_pw)"
    fi
  else
    no "Falta el usuario POSIX '$u'"
  fi

  if command -v smbclient >/dev/null 2>&1; then
    local salida_anon n_rechazo
    salida_anon=$(smbclient "//127.0.0.1/$u" -N -c ls 2>&1 || true)
    n_rechazo=$(printf '%s\n' "$salida_anon" | grep -ciE 'NT_STATUS_ACCESS_DENIED|NT_STATUS_LOGON_FAILURE|NT_STATUS_CONNECTION_DISCONNECTED' || true)
    if [ "${n_rechazo:-0}" -gt 0 ]; then
      si "Acceso anónimo rechazado en [$u]"
    else
      no "Acceso anónimo NO rechazado en [$u]"
    fi
    salida_anon=$(smbclient "//127.0.0.1/datos" -N -c ls 2>&1 || true)
    n_rechazo=$(printf '%s\n' "$salida_anon" | grep -ciE 'NT_STATUS_ACCESS_DENIED|NT_STATUS_LOGON_FAILURE|NT_STATUS_CONNECTION_DISCONNECTED' || true)
    if [ "${n_rechazo:-0}" -gt 0 ]; then
      si "Acceso anónimo rechazado en [datos]"
    else
      no "Acceso anónimo NO rechazado en [datos]"
    fi
  else
    no "Falta smbclient para probar acceso anónimo"
  fi

  if usuario_en_samba "$u"; then
    local flags
    flags=$(pdbedit -w -u "$u" 2>/dev/null | awk -F: '{print $5}')
    case "$flags" in
      *D*) pend "Cuenta Samba '$u' existe pero está deshabilitada ($flags). Ejecute: sudo $INSTALADO clave $u" ;;
      *U*) si "Cuenta Samba '$u' habilitada en passdb ($flags)" ;;
      *)   no "Estado Samba inesperado para '$u': $flags" ;;
    esac
  else
    pend "Falta fijar la contraseña SMB de '$u'. Ejecute con TTY: sudo $INSTALADO clave $u"
  fi

  echo "===== Resultado: $ok OK, $mal fallos, $aviso_n pendientes ====="
  [ "$mal" -eq 0 ]
}

[ $# -ge 1 ] || uso
requiere_root

case "$1" in
  alta)
    [ $# -eq 2 ] || uso
    cmd_alta "$2"
    ;;
  clave)
    [ $# -eq 2 ] || uso
    cmd_clave "$2"
    ;;
  baja)
    [ $# -eq 2 ] || uso
    cmd_baja "$2"
    ;;
  listar)
    [ $# -eq 1 ] || uso
    cmd_listar
    ;;
  verificar)
    [ $# -eq 2 ] || uso
    cmd_verificar "$2"
    ;;
  -h|--ayuda|--help)
    uso
    ;;
  *)
    uso
    ;;
esac
