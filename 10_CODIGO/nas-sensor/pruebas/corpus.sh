#!/bin/bash
set -u
BIN="${1:?uso: corpus.sh <ruta-al-arnes>}"
DIR=$(mktemp -d)
trap 'rm -rf "$DIR"' EXIT

ok=0; mal=0
esperar_ejecutable() {
  local intento
  for intento in 1 2 3 4 5 6 7 8 9 10; do
    "$BIN" >/dev/null 2>&1
    [ $? != 126 ] && return 0
    sleep 0.3
  done
  echo "FALLO: $BIN sigue sin poder ejecutarse (codigo 126) tras 3 segundos." >&2
  exit 1
}
esperar_ejecutable

# --- Trozos reutilizables --------------------------------------------------
# Cabecera IPv4 de 20 bytes, protocolo TCP (06), origen 192.168.1.23.
IP4_TCP='\x45\x00\x00\x3c\x1c\x46\x40\x00\x40\x06\x00\x00\xc0\xa8\x01\x17\xcb\x00\x71\x07'
# La misma con protocolo ICMP (01).
IP4_ICMP='\x45\x00\x00\x3c\x1c\x46\x40\x00\x40\x01\x00\x00\xc0\xa8\x01\x17\xcb\x00\x71\x07'
# Las dos direcciones de una cabecera IPv6. Origen 2a06:4883:5000::65.
IP6_SRC='\x2a\x06\x48\x83\x50\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x65'
IP6_DST='\x28\x06\x02\xa0\x10\x1e\x3d\x82\x00\x00\x00\x00\x00\x00\x00\x38'
# TCP de 20 bytes al puerto 80. El byte 13 son las banderas.
TCP_SYN='\xd4\x31\x00\x50\x00\x00\x00\x00\x00\x00\x00\x00\x50\x02\x72\x10\x00\x00\x00\x00'
TCP_SYNACK='\xd4\x31\x00\x50\x00\x00\x00\x00\x00\x00\x00\x00\x50\x12\x72\x10\x00\x00\x00\x00'
TCP_ACK='\xd4\x31\x00\x50\x00\x00\x00\x00\x00\x00\x00\x00\x50\x10\x72\x10\x00\x00\x00\x00'

# ip6 <siguiente-encabezado> -- cabecera IPv6 de 40 bytes completa.
ip6() { printf "\x60\x00\x00\x00\x00\x14$1\x40${IP6_SRC}${IP6_DST}"; }

sano() { # nombre salida codigo
  local nombre="$1" salida="$2" ec="$3"
  if [ "$ec" != 0 ] && [ "$ec" != 1 ] && [ "$ec" != 2 ]; then
    echo "  FALLO $nombre -> codigo de salida $ec (se esperaba 0, 1 o 2)"
    return 1
  fi
  if echo "$salida" | grep -qE 'runtime error|SUMMARY: (Address|Undefined)Sanitizer'; then
    echo "  FALLO $nombre -> el desinfectante disparo:"
    echo "$salida" | sed 's/^/         /'
    return 1
  fi
  return 0
}

comprobar() { # nombre archivo familia
  local salida ec
  salida=$("$BIN" "$2" "$3" 2>&1); ec=$?
  if sano "$1" "$salida" "$ec"; then
    echo "  OK    $1 (salida=$ec)"
    ok=$((ok+1))
  else
    mal=$((mal+1))
  fi
}

esperar() { # nombre archivo familia texto-esperado
  local salida ec
  salida=$("$BIN" "$2" "$3" 2>&1); ec=$?
  if ! sano "$1" "$salida" "$ec"; then
    mal=$((mal+1)); return
  fi
  if [ "$salida" != "$4" ]; then
    echo "  FALLO $1"
    echo "          dijo        «$salida»"
    echo "          se esperaba «$4»"
    mal=$((mal+1)); return
  fi
  echo "  OK    $1"
  ok=$((ok+1))
}

esperar3() { # nombre arg1 arg2 arg3 texto-esperado (para --misma)
  local salida ec
  salida=$("$BIN" "$2" "$3" "$4" 2>&1); ec=$?
  if ! sano "$1" "$salida" "$ec"; then
    mal=$((mal+1)); return
  fi
  if [ "$salida" != "$5" ]; then
    echo "  FALLO $1"
    echo "          dijo        «$salida»"
    echo "          se esperaba «$5»"
    mal=$((mal+1)); return
  fi
  echo "  OK    $1"
  ok=$((ok+1))
}

echo "== Lo que SI es un toque =="
printf "${IP4_TCP}${TCP_SYN}" > "$DIR/syn4"
esperar "IPv4 SYN a un puerto cerrado" "$DIR/syn4" 4 "origen=192.168.1.23 puerto=80 tipo=syn"

printf "${IP4_ICMP}\x08\x00\x00\x00\x00\x00\x00\x00" > "$DIR/ping4"
esperar "IPv4 echo request" "$DIR/ping4" 4 "origen=192.168.1.23 puerto=0 tipo=ping"

ip6 '\x06' > "$DIR/syn6"; printf "${TCP_SYN}" >> "$DIR/syn6"
esperar "IPv6 SYN" "$DIR/syn6" 6 "origen=2a06:4883:5000:0:0:0:0:65 puerto=80 tipo=syn"

ip6 '\x3a' > "$DIR/ping6"; printf '\x80\x00\x00\x00\x00\x00\x00\x00' >> "$DIR/ping6"
esperar "IPv6 echo request" "$DIR/ping6" 6 "origen=2a06:4883:5000:0:0:0:0:65 puerto=0 tipo=ping"

echo
echo "== Lo que NO es un toque, y es la mitad que impide un falso positivo =="
printf "${IP4_TCP}${TCP_SYNACK}" > "$DIR/synack4"
esperar "SYN+ACK (respuesta a algo NUESTRO)" "$DIR/synack4" 4 "no-es-un-toque"

printf "${IP4_TCP}${TCP_ACK}" > "$DIR/ack4"
esperar "ACK suelto (trafico ya establecido)" "$DIR/ack4" 4 "no-es-un-toque"

printf "${IP4_ICMP}\x00\x00\x00\x00\x00\x00\x00\x00" > "$DIR/pong4"
esperar "IPv4 echo REPLY" "$DIR/pong4" 4 "no-es-un-toque"

# ICMPv6 QUE NO ES UN ECHO REQUEST. Estos dos importan mas de lo que parece: el
# descubrimiento de vecinos IPv6 es CONSTANTE en la LAN -- medido el 18/08 --, y
# si se dejara de mirar el tipo, cada anuncio de vecino de la casa se anotaria
# como un toque y el anillo se llenaria de ruido domestico.
ip6 '\x3a' > "$DIR/pong6"; printf '\x81\x00\x00\x00\x00\x00\x00\x00' >> "$DIR/pong6"
esperar "ICMPv6 echo REPLY" "$DIR/pong6" 6 "no-es-un-toque"

ip6 '\x3a' > "$DIR/vecino6"; printf '\x87\x00\x00\x00\x00\x00\x00\x00' >> "$DIR/vecino6"
esperar "ICMPv6 solicitud de vecino" "$DIR/vecino6" 6 "no-es-un-toque"

# Un fragmento que no es el primero no lleva cabecera de transporte: leer ahi
# las banderas seria interpretar datos como si fueran cabecera.
printf '\x45\x00\x00\x3c\x1c\x46\x00\x01\x40\x06\x00\x00\xc0\xa8\x01\x17\xcb\x00\x71\x07' > "$DIR/frag4"
printf "${TCP_SYN}" >> "$DIR/frag4"
esperar "fragmento con pinta de SYN" "$DIR/frag4" 4 "no-es-un-toque"

# Cabecera de extension: la cadena no se sigue a proposito. Perdida conocida.
ip6 '\x00' > "$DIR/ext6"; printf "${TCP_SYN}" >> "$DIR/ext6"
esperar "IPv6 con cabecera de extension" "$DIR/ext6" 6 "no-es-un-toque"

# EL NIBBLE DE VERSION, AISLADO. Aqui la IHL y todo lo demas son VALIDOS y lo
# unico malo es la version: si se deja de mirar, esto se anota como un toque.
# Los casos de basura de mas abajo NO lo cubrian -- morian antes por la IHL.
printf '\x55\x00\x00\x3c\x1c\x46\x40\x00\x40\x06\x00\x00\xc0\xa8\x01\x17\xcb\x00\x71\x07' > "$DIR/v5"
printf "${TCP_SYN}" >> "$DIR/v5"
esperar "IPv4 que dice ser version 5" "$DIR/v5" 4 "no-es-un-toque"

printf '\x50\x00\x00\x00\x00\x14\x06\x40' > "$DIR/v5_6"
printf "${IP6_SRC}${IP6_DST}${TCP_SYN}" >> "$DIR/v5_6"
esperar "IPv6 que dice ser version 5" "$DIR/v5_6" 6 "no-es-un-toque"

# La familia la pone el NUCLEO, no el paquete: un IPv4 anunciado como IPv6
# tiene que rechazarse por el nibble de version, no analizarse a medias.
printf "${IP4_TCP}${TCP_SYN}" > "$DIR/mentira"
esperar "IPv4 anunciado como IPv6" "$DIR/mentira" 6 "no-es-un-toque"

printf '\x44\x00\x00\x3c\x1c\x46\x40\x00\x40\x06\x00\x00\xc0\xa8\x01\x17\xcb\x00\x71\x07' > "$DIR/ihl4"
printf '\xd4\x31\x00\x50\x00\x00\x00\x00\x00\x02\x00\x00\x50\x02\x72\x10\x00\x00\x00\x00' >> "$DIR/ihl4"
esperar "IHL ilegal que alinearia un falso SYN" "$DIR/ihl4" 4 "no-es-un-toque"

echo
echo "== Entrada malformada: aqui solo se exige NO REVENTAR =="
: > "$DIR/vacio"
comprobar "archivo vacio" "$DIR/vacio" 4
comprobar "archivo vacio, como IPv6" "$DIR/vacio" 6

printf '\x45' > "$DIR/un_byte"
comprobar "un solo byte" "$DIR/un_byte" 4

# IHL = 4 -> 16 bytes, por debajo del minimo del protocolo.
printf '\x44\x00\x00\x3c\x1c\x46\x40\x00\x40\x06\x00\x00\xc0\xa8\x01\x17' > "$DIR/ihl_corta"
comprobar "IPv4 con IHL menor que 5" "$DIR/ihl_corta" 4

# IHL = 15 -> 60 bytes declarados sobre un paquete de 20.
printf '\x4f\x00\x00\x3c\x1c\x46\x40\x00\x40\x06\x00\x00\xc0\xa8\x01\x17\xcb\x00\x71\x07' > "$DIR/ihl_larga"
comprobar "IPv4 con IHL mayor que el paquete" "$DIR/ihl_larga" 4

# Cabecera IP completa y TCP cortado a la mitad.
printf "${IP4_TCP}\xd4\x31\x00\x50\x00\x00" > "$DIR/tcp_corto"
comprobar "IPv4 con TCP truncado" "$DIR/tcp_corto" 4

printf '\x00\x00\x00\x00' > "$DIR/version_cero"
comprobar "nibble de version invalido" "$DIR/version_cero" 4
comprobar "nibble de version invalido, IPv6" "$DIR/version_cero" 6

ip6 '\x06' > "$DIR/ip6_solo"
comprobar "IPv6 sin nada detras" "$DIR/ip6_solo" 6

printf '\x60\x00\x00\x00\x00\x14\x06\x40\x2a\x06' > "$DIR/ip6_corta"
comprobar "IPv6 truncada a la mitad" "$DIR/ip6_corta" 6

printf 'esto no es un paquete, es texto plano y encima largo' > "$DIR/texto"
comprobar "texto plano" "$DIR/texto" 4
comprobar "texto plano, como IPv6" "$DIR/texto" 6

echo
echo "== El historial que el sensor relee al arrancar =="

printf '%s\n' \
  '# Historial de toques -- anillo de 2000, del mas antiguo al mas reciente.' \
  '# Un toque por linea: instante origen puerto tipo.' \
  '# total-visto: 62' \
  '2026-09-04T03:36:51Z 192.168.1.18 80 syn' \
  '2026-08-31T22:26:07Z 2a06:4884:1000::5 443 syn' > "$DIR/hist_ok"
esperar "historial completo" "--historial" "$DIR/hist_ok" \
"toque momento=1788493011 origen=192.168.1.18 puerto=80 tipo=syn
toque momento=1788215167 origen=2a06:4884:1000::5 puerto=443 tipo=syn
total=62 leidos=2"

# LA EPOCA, que es donde se rompe una cuenta de dias mal escrita: 1970-01-01
# tiene que dar exactamente 0. Sin este caso, un desfase constante de un dia
# pasaria desapercibido en todos los demas, que solo se comparan consigo mismos.
printf '%s\n' '1970-01-01T00:00:00Z 10.0.0.1 22 ping' > "$DIR/hist_epoca"
esperar "la epoca da cero" "--historial" "$DIR/hist_epoca" \
"toque momento=0 origen=10.0.0.1 puerto=22 tipo=ping
total=0 leidos=1"

printf '%s\n' '# total-visto: 62' > "$DIR/hist_solo_cab"
esperar "solo cabeceras" "--historial" "$DIR/hist_solo_cab" "total=62 leidos=0"

# UN CORTE DE LUZ A MEDIA LINEA. Lo de arriba se conserva y lo cortado se tira:
# es la diferencia entre perder una linea y perder el archivo entero, que es lo
# que veniamos haciendo en cada arranque.
printf '%s\n%s' '2026-09-04T03:36:51Z 192.168.1.18 80 syn' \
  '2026-09-04T03:37:0' > "$DIR/hist_cortado"
esperar "cortado a media linea" "--historial" "$DIR/hist_cortado" \
"toque momento=1788493011 origen=192.168.1.18 puerto=80 tipo=syn
total=0 leidos=1"

# UNA FECHA IMPOSIBLE SE RECHAZA, no se convierte. Febrero no tiene 31 dias, y
# un instante inventado se pintaria en el panel como si fuera cierto.
printf '%s\n' '2026-02-31T10:00:00Z 10.0.0.1 80 syn' > "$DIR/hist_feb31"
esperar "31 de febrero" "--historial" "$DIR/hist_feb31" "total=0 leidos=0"

printf '%s\n' '2026-09-04T03:36:51Z 10.0.0.1 70000 syn' > "$DIR/hist_puerto"
esperar "puerto fuera de rango" "--historial" "$DIR/hist_puerto" "total=0 leidos=0"

# Una direccion mas larga de lo que cabe NO se recorta: media direccion es un
# dato falso. Se descarta la linea entera.
printf '%s\n' "2026-09-04T03:36:51Z $(printf 'a%.0s' $(seq 1 50)) 80 syn" > "$DIR/hist_largo"
esperar "origen mas largo que el campo" "--historial" "$DIR/hist_largo" "total=0 leidos=0"

# La T y la Z son separadores, no adorno: si se dejaran de mirar, cualquier
# linea con numeros en los sitios correctos entraria como un toque.
printf '%s\n' '2026-09-04 03:36:51Z 10.0.0.1 80 syn' > "$DIR/hist_sinT"
esperar "instante sin la T" "--historial" "$DIR/hist_sinT" "total=0 leidos=0"

# Una cabecera ilegible no puede inventar una cuenta: mejor perder el total que
# publicar uno falso. Las lineas de debajo se siguen leyendo igual.
printf '%s\n' '# total-visto: 99999999999999999999999999' \
  '2026-09-04T03:36:51Z 10.0.0.1 80 syn' > "$DIR/hist_total_roto"
esperar "total-visto que no cabe" "--historial" "$DIR/hist_total_roto" \
"toque momento=1788493011 origen=10.0.0.1 puerto=80 tipo=syn
total=0 leidos=1"

echo
echo "== El anillo de cada toque: privada o de fuera (ADR-0101) =="
# Lo privado lo dice el protocolo, no esta casa. El IPv6 publico de casa va al
# anillo de fuera: ese prefijo solo lo conoce nasd.
for o in 10.0.0.1 127.0.0.1 172.16.0.1 172.31.255.255 192.168.1.18 169.254.3.4 \
         0:0:0:0:0:0:0:1 fe80:0:0:0:1:2:3:4 febf:0:0:0:0:0:0:1 fd00:0:0:0:0:0:0:1 fc12:0:0:0:0:0:0:1; do
  esperar "privada: $o" "--privada" "$o" "privada"
done
for o in 172.15.0.1 172.32.0.1 192.169.0.1 203.0.113.7 8.8.8.8 \
         2a06:4884:1000:0:0:0:0:1d fec0:0:0:0:0:0:0:1 fe00:0:0:0:0:0:0:1 2001:db8:0:0:0:0:0:1; do
  esperar "de fuera: $o" "--privada" "$o" "de-fuera"
done
# Lo que no se reconoce no es privado: se queda en el anillo que importa.
for o in "" "300.1.2.3" "10" "abcde:0:0:0:0:0:0:1" ":" "basura"; do
  esperar "ilegible: «$o»" "--privada" "$o" "de-fuera"
done

echo
echo "== El anillo del rele: la misma direccion, se escriba como se escriba (ADR-0122) =="
esperar3 "rele: larga y corta" "--misma" "3fff:9d0:2000:239:0:0:498:b811" "3fff:9d0:2000:239::498:b811" "misma"
esperar3 "rele: identica" "--misma" "3fff:9d0:2000:239::498:b811" "3fff:9d0:2000:239::498:b811" "misma"
esperar3 "rele: mayusculas" "--misma" "3FFF:9D0:2000:239::498:B811" "3fff:9d0:2000:239::498:b811" "misma"
esperar3 "IPv4 igual" "--misma" "192.0.2.53" "192.0.2.53" "misma"
esperar3 "otra IPv6" "--misma" "3fff:9d0:2000:239::498:b812" "3fff:9d0:2000:239::498:b811" "distinta"
esperar3 "IPv4 contra IPv6" "--misma" "192.0.2.53" "::ffff:192.0.2.53" "distinta"
for o in "" "basura" "300.1.2.3" "3fff:9d0::zz" ":::"; do
  esperar3 "ilegible: «$o»" "--misma" "$o" "$o" "distinta"
done

echo
echo "== La cuota de cada origen: un barrido no borra el rastro de los demas (ADR-0124) =="
esperar3 "red: la misma IPv4" "--red" "192.168.1.40" "192.168.1.40" "misma"
esperar3 "red: IPv4 con el mismo principio" "--red" "192.168.1.4" "192.168.1.40" "distinta"
esperar3 "red: misma /64" "--red" "2001:db8:0:1:0:0:0:1" "2001:db8:0:1:a:b:c:d" "misma"
esperar3 "red: otra /64" "--red" "2001:db8:0:1:0:0:0:1" "2001:db8:0:11:0:0:0:1" "distinta"

quedan() { # nombre archivo cuota patron esperado
  local salida ec n
  salida=$("$BIN" --anillo "$3" "$2" 2>&1); ec=$?
  if ! sano "$1" "$salida" "$ec"; then
    mal=$((mal+1)); return
  fi
  n=$(printf '%s\n' "$salida" | grep -c -- "$4")
  if [ "$n" != "$5" ]; then
    echo "  FALLO $1 -> $n lineas con «$4», se esperaban $5"
    mal=$((mal+1)); return
  fi
  echo "  OK    $1"
  ok=$((ok+1))
}
toques() { # origen cuantos primer-puerto
  awk -v o="$1" -v n="$2" -v p="$3" \
    'BEGIN { for (i = 0; i < n; i++) print "2026-12-19T19:20:13Z", o, p + i, "syn" }'
}
# El del pentest: dos aparatos de casa y luego un barrido de 5.000 puertos.
{ toques 192.168.1.14 50 100; toques 192.168.1.30 150 100; toques 192.168.1.40 5000 1; } > "$DIR/hist_barrido"
quedan "barrido: el primer aparato sigue entero" "$DIR/hist_barrido" 200 "origen=192.168.1.14 " 50
quedan "barrido: el segundo aparato sigue entero" "$DIR/hist_barrido" 200 "origen=192.168.1.30 " 150
quedan "barrido: quien barre se queda en su cuota" "$DIR/hist_barrido" 200 "origen=192.168.1.40 " 200
quedan "barrido: guarda lo ultimo, no lo primero" "$DIR/hist_barrido" 200 "puerto=5000 " 1
quedan "barrido: lo suyo antiguo es lo que sale" "$DIR/hist_barrido" 200 "puerto=4800 " 0
# Estrenar una direccion por toque dentro de la /64 no estrena cuota.
awk 'BEGIN { for (i = 0; i < 900; i++) printf "2026-12-19T19:20:13Z 2001:db8:0:1:0:0:0:%x 443 syn\n", i }' > "$DIR/hist_64"
quedan "IPv6: una /64 es un solo origen" "$DIR/hist_64" 200 "origen=2001:db8:0:1:" 200
# Lleno con once origenes: once cuotas no caben y sale el mas antiguo de todos.
for o in 1 2 3 4 5 6 7 8 9 10 11; do toques "192.168.1.$o" 200 1; done > "$DIR/hist_lleno"
quedan "lleno: no pasa de su capacidad" "$DIR/hist_lleno" 200 "^toque " 2000
quedan "lleno: sale el mas antiguo" "$DIR/hist_lleno" 200 "origen=192.168.1.1 " 0
quedan "lleno: el ultimo entra entero" "$DIR/hist_lleno" 200 "origen=192.168.1.11 " 200
# El anillo del rele: con cuota igual a la capacidad se porta como antes.
toques 192.168.1.40 2500 1 > "$DIR/hist_rele"
quedan "rele: sin reparto caben 2000" "$DIR/hist_rele" 2000 "^toque " 2000
quedan "rele: conserva el ultimo" "$DIR/hist_rele" 2000 "puerto=2500 " 1
quedan "rele: sale el mas antiguo" "$DIR/hist_rele" 2000 "puerto=500 " 0

echo
echo "== Historial malformado: aqui solo se exige NO REVENTAR =="
comprobar "historial que no existe" "--historial" "$DIR/no_existe_ninguno"
: > "$DIR/hist_vacio"
comprobar "historial vacio" "--historial" "$DIR/hist_vacio"
printf 'esto no es un historial, es texto plano y encima largo\n' > "$DIR/hist_texto"
comprobar "historial de texto plano" "--historial" "$DIR/hist_texto"
printf '2026-09-04T03:36:51Z\n' > "$DIR/hist_solo_fecha"
comprobar "solo el instante, sin nada mas" "--historial" "$DIR/hist_solo_fecha"
printf '2026-12-31T23:59:60Z 10.0.0.1 80 syn\n' > "$DIR/hist_intercalar"
comprobar "segundo intercalar" "--historial" "$DIR/hist_intercalar"
printf '\x00\x01\x02 binario crudo\n' > "$DIR/hist_binario"
comprobar "bytes binarios" "--historial" "$DIR/hist_binario"

echo
echo "RESULTADO: $ok correctas, $mal fallidas"
exit "$mal"
