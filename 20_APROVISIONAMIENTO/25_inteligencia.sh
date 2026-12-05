#!/usr/bin/env bash
# Preparar credenciales o recibir claves desde la TTY o el asistente de Windows.
set -euo pipefail
set +x
umask 077
export LC_ALL=C

credencial=/etc/nasd/inteligencia
configuracion=/etc/systemd/system/nasd.service.d
instalado=/usr/local/sbin/nas-inteligencia

if [[ $EUID != 0 ]]; then
    printf '%s\n' 'Ejecuta este comando con sudo.' >&2
    exit 1
fi

asegurar_archivo() {
    if [[ ! -e $credencial && ! -L $credencial ]]; then
        (set -o noclobber; printf '%s\n' 'abuseipdb_key = ""' 'urlscan_key = ""' > "$credencial")
    fi
    if [[ ! -f $credencial || -L $credencial || $(stat -c '%u:%g:%a' "$credencial") != 0:0:600 ]]; then
        printf '%s\n' 'La credencial debe ser un archivo regular root:root 0600.' >&2
        return 1
    fi
}

guardar_claves() (
    local campo clave linea
    local temporal=
    local -a campos=()
    local -A nuevas=() escritas=()
    while (($#)); do
        campo=$1 clave=$2
        shift 2
        if [[ -z $clave || ${#clave} -gt 512 || $clave =~ [^!-~] ]]; then
            printf 'Clave inválida para %s.\n' "$campo" >&2
            return 1
        fi
        clave=${clave//\\/\\\\}
        clave=${clave//\"/\\\"}
        campos+=("$campo")
        nuevas[$campo]=$clave
    done
    # Serializar rotaciones y conservar las demás claves.
    exec 9>/run/lock/nas-inteligencia.lock
    flock -x 9
    asegurar_archivo
    temporal=$(mktemp /etc/nasd/.inteligencia.XXXXXX)
    trap 'rm -f -- "$temporal"' EXIT
    {
        while IFS= read -r linea || [[ -n $linea ]]; do
            if [[ $linea =~ ^[[:space:]]*([a-z0-9_]+)[[:space:]]*= ]]; then
                campo=${BASH_REMATCH[1]}
                if [[ ${nuevas[$campo]+presente} ]]; then
                    if [[ ! ${escritas[$campo]+presente} ]]; then
                        printf '%s = "%s"\n' "$campo" "${nuevas[$campo]}"
                        escritas[$campo]=1
                    fi
                    continue
                fi
            fi
            printf '%s\n' "$linea"
        done < "$credencial"
        for campo in "${campos[@]}"; do
            if [[ ! ${escritas[$campo]+presente} ]]; then
                printf '%s = "%s"\n' "$campo" "${nuevas[$campo]}"
            fi
        done
    } > "$temporal"
    unset clave
    mv -f -- "$temporal" "$credencial"
    trap - EXIT
    printf 'Credenciales guardadas en %s. El NAS las carga al iniciar nasd.\n' "$credencial"
)

pedir_clave() {
    if [[ ! -t 0 ]]; then
        printf '%s\n' 'Hace falta una terminal. En SSH usa ssh -t.' >&2
        return 1
    fi
    systemd-ask-password --timeout=0 --echo=no "Pega la clave API de $1 y pulsa Enter:"
}

guardar_clave() {
    local clave
    clave=$(pedir_clave "$2") || return 1
    guardar_claves "$1" "$clave"
}

case ${1:-preparar} in
    preparar)
        asegurar_archivo
        if [[ $(realpath -- "$0") != "$instalado" ]]; then
            install -m 0755 -- "$0" "$instalado"
        fi
        install -d -m 0755 "$configuracion"
        dropin=$(mktemp)
        trap 'rm -f -- "$dropin"' EXIT
        printf '[Service]\nLoadCredential=inteligencia:%s\n' "$credencial" > "$dropin"
        install -m 0644 "$dropin" "$configuracion/inteligencia.conf"
        systemctl daemon-reload
        printf '%s\n' 'Credencial preparada para el siguiente inicio de nasd.'
        ;;
    abuseipdb) guardar_clave abuseipdb_key AbuseIPDB ;;
    urlscan) guardar_clave urlscan_key urlscan.io ;;
    shodan) guardar_clave shodan_key Shodan ;;
    ip2location) guardar_clave ip2location_key IP2Location.io ;;
    red)
        shodan=$(pedir_clave Shodan)
        ip2location=$(pedir_clave IP2Location.io)
        guardar_claves shodan_key "$shodan" ip2location_key "$ip2location"
        ;;
    red-stdin)
        if [[ -t 0 ]] || ! IFS= read -r -n 513 shodan || ! IFS= read -r -n 513 ip2location; then
            printf '%s\n' 'Entrada incompleta. Usa el asistente de Windows.' >&2
            exit 1
        fi
        guardar_claves shodan_key "$shodan" ip2location_key "$ip2location"
        ;;
    *) printf '%s\n' 'Uso: nas-inteligencia [preparar|abuseipdb|urlscan|shodan|ip2location|red|red-stdin]' >&2; exit 2 ;;
esac
