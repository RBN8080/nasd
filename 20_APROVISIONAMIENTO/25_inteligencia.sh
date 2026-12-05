#!/usr/bin/env bash
# Preparar las credenciales de inteligencia o guardar una clave desde la TTY.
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

guardar_clave() (
    local campo=$1 proveedor=$2 clave linea escrito=0
    local temporal=
    if [[ ! -t 0 ]]; then
        printf '%s\n' 'Hace falta una terminal. En SSH usa ssh -t.' >&2
        return 1
    fi
    asegurar_archivo
    clave=$(systemd-ask-password --timeout=0 --echo=no "Pega la clave API de $proveedor y pulsa Enter:") || return 1
    if [[ -z $clave || ${#clave} -gt 512 || $clave =~ [^!-~] ]]; then
        printf '%s\n' 'La clave está vacía o contiene espacios o caracteres inválidos.' >&2
        return 1
    fi
    clave=${clave//\\/\\\\}
    clave=${clave//\"/\\\"}
    # Serializar rotaciones y conservar las demás claves.
    exec 9>/run/lock/nas-inteligencia.lock
    flock -x 9
    temporal=$(mktemp /etc/nasd/.inteligencia.XXXXXX)
    trap 'rm -f -- "$temporal"' EXIT
    {
        while IFS= read -r linea || [[ -n $linea ]]; do
            if [[ $linea =~ ^[[:space:]]*$campo[[:space:]]*= ]]; then
                if [[ $escrito == 0 ]]; then
                    printf '%s = "%s"\n' "$campo" "$clave"
                    escrito=1
                fi
            else
                printf '%s\n' "$linea"
            fi
        done < "$credencial"
        if [[ $escrito == 0 ]]; then
            printf '%s = "%s"\n' "$campo" "$clave"
        fi
    } > "$temporal"
    unset clave
    mv -f -- "$temporal" "$credencial"
    trap - EXIT
    printf 'Clave guardada en %s. El NAS la carga al iniciar nasd.\n' "$credencial"
)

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
        guardar_clave shodan_key Shodan
        guardar_clave ip2location_key IP2Location.io
        ;;
    *) printf '%s\n' 'Uso: nas-inteligencia [preparar|abuseipdb|urlscan|shodan|ip2location|red]' >&2; exit 2 ;;
esac
