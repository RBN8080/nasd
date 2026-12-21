#!/bin/bash
# Phase 1, step 3 - open SMB and the web port to the local network only.
#
#   Charter §7.1.3   default DENY policy; every opening justified in a decision
#   ADR-0032         the web is served on port 80, so the address alone is enough
#   RN-04 / RNF-07   the configured LAN only, read from /etc/nas/ajustes.conf
#
# Usage: sudo ./03_cortafuegos.sh

set -euo pipefail

PUERTO_WEB=80   # ADR-0032
PUERTO_WG=61820   # WireGuard directo, puerto del primer acceso móvil documentado
PUERTO_TLS=443  # ADR-0048
WG_CONF=/etc/wireguard/wg0.conf
CERT_TLS=/etc/nas/tls/fullchain.pem

# El bloque de WireGuard se emite SOLO si el túnel está configurado. Un puerto
# abierto sin nada escuchando detrás es superficie regalada (P8) — es el mismo
# criterio con el que ADR-0032 retiró la regla del 8080. Así, este script sirve
# igual antes y después de la Fase 5 sin tener dos versiones.
if [ -f "$WG_CONF" ]; then
  BLOQUE_WG="
    # --- Fase 5, tunel WireGuard ---
    #
    # DESDE CUALQUIER ORIGEN, y no es un descuido: el responsable se conecta
    # desde redes que no se pueden enumerar de antemano. WireGuard no responde
    # NADA sin una clave valida —ni RST ni ICMP—, asi que para un rastreador
    # este puerto es indistinguible de uno cerrado.
    udp dport $PUERTO_WG accept

    # Lo que entra POR el tunel llega a la web y a SMB, y a nada mas.
    # ADR-0042: la Fase 5 da acceso completo a los dispositivos del responsable.
    iifname \"wg0\" tcp dport { $PUERTO_WEB, 445 } accept
    iifname \"wg0\" icmp type echo-request accept
"
  echo "WireGuard configurado: se incluyen las reglas del túnel (puerto $PUERTO_WG)."
else
  BLOQUE_WG=""
  echo "Sin $WG_CONF: NO se abre el puerto de WireGuard (P8)."
fi

rojo()  { printf '\033[31m%s\033[0m\n' "$*"; }
verde() { printf '\033[32m%s\033[0m\n' "$*"; }

# Los seis valores de esta red — ADR-0095. RED estaba escrito aquí y otra vez
# en 02_instalar_samba.sh, sin nada que atara las dos copias: cambiar una y
# olvidar la otra dejaba Samba y el cortafuegos sirviendo a redes distintas.
AJUSTES=/etc/nas/ajustes.conf
[ -f "$AJUSTES" ] || { rojo "Falta $AJUSTES. Cópielo de ajustes.conf.ejemplo y edítelo (ver LEEME.md)."; exit 1; }
# shellcheck disable=SC1090  # ruta fija conocida, no una variable arbitraria
. "$AJUSTES"
: "${RED:?falta RED en $AJUSTES}"

# El 443 se emite SOLO si el certificado existe — mismo criterio que arriba y
# que ADR-0032. Y aquí pesa más: ADR-0042 fija como REGLA VINCULANTE que sin
# TLS no se expone nada a Internet, «ni de prueba». Si este script pudiera
# abrir el 443 sin certificado, esa regla sería una intención en vez de un
# control.
#
# WEB_INTERNET (ajustes.conf) decide para quién: «si», o sin la línea, para
# cualquiera (ADR-0048); «no», solo para casa. Lo pidió el responsable el
# 2026-12-03 tras el barrido de Cloudflare: cerrar la web a Internet un tiempo
# y quedarse con la LAN y el túnel, que no usa el 443 (entra al 80 por wg0).
#
# Con «no», el IPv6 de casa se lee de la interfaz al aplicar, igual que nasd al
# arrancar («redes propias aprendidas»): lo delega el proveedor y puede
# cambiar. Si cambia, el 443 deja de abrirse también en casa —falla cerrado—,
# http://NODO_IP sigue igual y basta con volver a correr este script.
WEB_INTERNET=${WEB_INTERNET:-si}
if [ ! -f "$CERT_TLS" ]; then
  BLOQUE_TLS=""
  echo "Sin $CERT_TLS: NO se abre el $PUERTO_TLS. Instale antes el certificado (23_dominio_njalla.sh, ADR-0042)."
elif [ "$WEB_INTERNET" = "no" ]; then
  : "${INTERFAZ:?falta INTERFAZ en $AJUSTES}"
  PREFIJOS_CASA=$(ip -6 -o addr show dev "$INTERFAZ" scope global \
    | awk '{print $4}' \
    | python3 -c 'import ipaddress, sys; print(", ".join(sorted({str(ipaddress.ip_interface(l.strip()).network) for l in sys.stdin if l.strip()})))')
  if [ -n "$PREFIJOS_CASA" ]; then
    BLOQUE_TLS="
    # --- Fase 6, web solo para casa (WEB_INTERNET=no) ---
    #
    # IPv6 de casa leído de $INTERFAZ al aplicar. Desde Internet el 443 cae
    # en silencio, como cualquier otro puerto; desde fuera se entra por el
    # túnel.
    ip6 saddr { $PREFIJOS_CASA } tcp dport $PUERTO_TLS accept
"
    echo "WEB_INTERNET=no: el $PUERTO_TLS queda solo para casa ($PREFIJOS_CASA)."
  else
    BLOQUE_TLS=""
    echo "WEB_INTERNET=no y $INTERFAZ sin IPv6 global: NO se abre el $PUERTO_TLS. La LAN sigue por http://${NODO_IP:-la IP del nodo}."
  fi
else
  BLOQUE_TLS="
    # --- Fase 6, web expuesta (ADR-0048) ---
    #
    # DESDE CUALQUIER ORIGEN, y a diferencia de WireGuard esto SI es superficie
    # permanente y anonima: detras hay una web que responde a cualquiera, no
    # un WireGuard que calla sin clave. Se acepta porque ADR-0042 lo autoriza
    # y porque el certificado ya existe, que era su condicion.
    #
    # No distingue familia a proposito: si algun dia entra IPv6, funciona sin
    # tocar nada.
    tcp dport $PUERTO_TLS accept
"
  echo "Certificado presente: se abre el $PUERTO_TLS (ADR-0048)."
fi

[ "$(id -u)" -eq 0 ] || { rojo "Ejecute con sudo."; exit 1; }
command -v nft >/dev/null || { echo "Instalando nftables..."; apt-get install -y nftables; }

REGLAS=/etc/nftables.conf
[ -f "$REGLAS.original" ] || cp "$REGLAS" "$REGLAS.original" 2>/dev/null || true

cat > "$REGLAS" <<EOF
#!/usr/sbin/nft -f
# Generado por 20_APROVISIONAMIENTO/03_cortafuegos.sh — proyecto NAS.
# Charter §7.1.3: política DENY por defecto. Cada apertura tiene su ADR.

flush ruleset

table inet filter {
  # Un solo aparato de la LAN no agota el servicio de todos — ADR-0124.
  set ritmo_lan {
    type ipv4_addr
    size 256
    flags dynamic,timeout
    timeout 1m
  }
  set smb_lan {
    type ipv4_addr
    size 256
    flags dynamic
  }

  chain entrada {
    type filter hook input priority 0; policy drop;

    ct state established,related accept
    ct state invalid drop
    iif lo accept

    # Diagnóstico dentro de la LAN.
    ip saddr $RED icmp type echo-request accept

    # ICMPv6 — OBLIGATORIO, no es diagnóstico. RFC 4890 §4.4.1.
    #
    # IPv6 no tiene ARP: la resolución de vecinos y el anuncio del router SON
    # ICMPv6. Con «policy drop» y sin estas reglas, el nodo descarta los
    # Router Advertisement y NUNCA obtiene dirección IPv6, aunque el router los
    # esté enviando correctamente cada pocos segundos.
    #
    # Eso fue exactamente lo que pasó: 06_ACCESO_REMOTO §8.4 registró que «la
    # LAN tiene IPv6 y la Pi no», y se persiguió durante dos sesiones en
    # accept_ra, en NetworkManager y en el router. La causa estaba aquí, en el
    # cortafuegos del propio nodo. Medido el 2026-08-01: con estas reglas
    # puestas, la Pi resuelve la puerta de enlace y sale a Internet por IPv6 en
    # menos de 3 segundos; sin ellas, jamás.
    #
    # No amplía superficie: son mensajes de control del protocolo. Los tipos de
    # descubrimiento van con hop limit 255, que por RFC 4861 §11.2 no puede
    # falsificarse desde fuera del enlace — un paquete remoto llega con menos.
    icmpv6 type { nd-router-advert, nd-router-solicit,
                  nd-neighbor-solicit, nd-neighbor-advert } accept

    # Errores de ICMPv6. Sin «packet-too-big» IPv6 se rompe en silencio: no hay
    # fragmentación en tránsito, así que el descubrimiento de MTU es la ÚNICA
    # forma de que una conexión con MTU menor funcione. Es el fallo clásico de
    # «la web carga y las descargas grandes se cuelgan».
    icmpv6 type { destination-unreachable, packet-too-big,
                  time-exceeded, parameter-problem } accept

    # Diagnóstico IPv6 dentro de la LAN, en paralelo a la regla IPv4 de arriba.
    icmpv6 type echo-request ip6 saddr fe80::/10 accept

    # SSH: sin esto el nodo se queda inaccesible. Charter §7.1.2.
    ip saddr $RED tcp dport 22 accept

    # Conexiones NUEVAS por aparato. El uso real llega a 14 por minuto; el
    # pentest del 2026-12-19 abrió 45 por segundo. Las ya abiertas no pasan por
    # aquí: una copia grande no lo nota.
    ip saddr $RED tcp dport { $PUERTO_WEB, $PUERTO_TLS, 445 } ct state new \\
      update @ritmo_lan { ip saddr limit rate over 10/second burst 100 packets } drop

    # Conexiones SMB A LA VEZ por aparato. Samba admite 64 en total («max smbd
    # processes»): sin esto, uno solo podía ocuparlas todas.
    ip saddr $RED tcp dport 445 ct state new \\
      add @smb_lan { ip saddr ct count over 16 } drop

    # SMB — D-01. Solo la LAN.
    ip saddr $RED tcp dport 445 accept

    # Web — ADR-0032. Solo la LAN.
    #
    # El 8080 se RETIRA a propósito: desde ADR-0032 no hay servicio detrás, y
    # una regla abierta sin nada escuchando es superficie regalada (P8).
    ip saddr $RED tcp dport $PUERTO_WEB accept
$BLOQUE_TLS$BLOQUE_WG
    # Todo lo demás cae en silencio.
  }

  chain reenvio {
    # SIGUE EN DROP CON EL TUNEL PUESTO, y es deliberado: el diseño de la
    # Fase 5 hace que el cliente hable con 192.168.1.38, que es una dirección
    # LOCAL del nodo. El kernel la entrega localmente y no reenvía nada, así
    # que el túnel NO alcanza ningún otro equipo de la casa.
    type filter hook forward priority 0; policy drop;
  }

  chain salida {
    type filter hook output priority 0; policy accept;
  }
}
EOF

echo "== Comprobando la sintaxis antes de aplicar =="
nft -c -f "$REGLAS" || { rojo "Las reglas tienen errores; NO se aplican."; exit 1; }
verde "Sintaxis correcta."

echo
# LA CONFIRMACIÓN NO SE QUITA: aplicar una política DENY mal escrita deja el
# nodo inalcanzable y exige teclado y pantalla. Se añade UNA vía no interactiva,
# acotada a un caso concreto y con su motivo:
#
#   12_wireguard.sh vuelve a llamar a este script para que incluya el bloque
#   del túnel. En ese momento las reglas YA están aplicadas y en vigor, la del
#   22 entre ellas, y lo único que cambia es AÑADIR una apertura. Preguntar ahí
#   no protege de nada y, sin terminal, «read» leería EOF y cancelaría.
#
# Cualquier otro uso debe seguir confirmando a mano.
if [ "${1:-}" = "--si" ]; then
  echo "Modo no interactivo (--si): reaplicando reglas ya vigentes."
else
  rojo "AVISO: se va a aplicar una política DENY por defecto."
  echo "El puerto 22 queda abierto para $RED, así que no debería perder SSH."
  echo "Si se conecta desde FUERA de $RED, perderá el acceso ahora mismo."
  read -r -p "Escriba SI para aplicar: " R
  [ "$R" = "SI" ] || { echo "Cancelado. Las reglas quedan escritas en $REGLAS sin aplicar."; exit 1; }
fi

nft -f "$REGLAS"
# «enable» recarga systemd entero, y dos recargas dejaron el nodo colgado (12-14
# y 12-21, RELEVO.md): solo si hace falta.
systemctl is-enabled --quiet nftables || systemctl enable nftables
verde "Reglas aplicadas y activadas al arranque."

echo
nft list ruleset | sed -n '1,40p'
echo
verde "Paso 3 completado."
echo "Siguiente: ./04_verificar.sh (no necesita sudo para casi nada)"
