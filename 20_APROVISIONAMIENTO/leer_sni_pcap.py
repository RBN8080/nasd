"""Extrae el SNI (nombre pedido) del ClientHello TLS de cada conexion en un pcap.

Sirve para leer la captura temporal `nas-captura-cf` (RELEVO, 2026-12-03): el
nombre viaja en claro aunque nasd corte la conexion al aceptarla, porque el
cliente lo manda junto con el ACK. Probado ese dia con dos nombres desde el VPS.

Uso: python -I leer_sni_pcap.py archivo.pcap [archivo2.pcap ...]
Lee solo IPv6/IPv4 + TCP sobre Ethernet (linktype 1). Une los primeros segmentos
con datos de cada flujo (el ClientHello puede ir en dos) y lee la extension 0.
Los archivos son dato: no se ejecuta nada de su contenido.
"""
import struct
import sys
from collections import OrderedDict


def paquetes(ruta):
    with open(ruta, "rb") as f:
        cab = f.read(24)
        if len(cab) < 24:
            return
        magia = cab[:4]
        if magia in (b"\xd4\xc3\xb2\xa1", b"\x4d\x3c\xb2\xa1"):
            e = "<"
        elif magia in (b"\xa1\xb2\xc3\xd4", b"\xa1\xb2\x3c\x4d"):
            e = ">"
        else:
            raise SystemExit(f"{ruta}: no es pcap clasico")
        linktype = struct.unpack(e + "I", cab[20:24])[0]
        if linktype != 1:
            raise SystemExit(f"{ruta}: linktype {linktype}, se esperaba Ethernet (1)")
        while True:
            h = f.read(16)
            if len(h) < 16:
                return
            seg, useg, incl, _orig = struct.unpack(e + "IIII", h)
            yield seg + useg / 1e6, f.read(incl)


def tcp_de(trama):
    tipo = struct.unpack("!H", trama[12:14])[0]
    p = 14
    if tipo == 0x8100:
        tipo = struct.unpack("!H", trama[16:18])[0]
        p = 18
    if tipo == 0x86DD:
        if trama[p + 6] != 6:
            return None
        src = trama[p + 8:p + 24]
        dst = trama[p + 24:p + 40]
        t = p + 40
        fam = 6
    elif tipo == 0x0800:
        ihl = (trama[p] & 0x0F) * 4
        if trama[p + 9] != 6:
            return None
        src = trama[p + 12:p + 16]
        dst = trama[p + 16:p + 20]
        t = p + ihl
        fam = 4
    else:
        return None
    sport, dport, seq = struct.unpack("!HHI", trama[t:t + 8])
    off = (trama[t + 12] >> 4) * 4
    flags = trama[t + 13]
    return fam, src, dst, sport, dport, seq, flags, trama[t + off:]


def ip_txt(fam, b):
    import ipaddress
    return str(ipaddress.ip_address(b))


def sni(datos):
    """Devuelve (sni, alpn) del ClientHello o (None, motivo)."""
    if len(datos) < 5 or datos[0] != 0x16:
        return None, "no_tls" if datos else "sin_datos"
    largo_reg = struct.unpack("!H", datos[3:5])[0]
    cuerpo = datos[5:5 + largo_reg]
    if len(cuerpo) < 4 or cuerpo[0] != 0x01:
        return None, "no_clienthello"
    p = 4 + 2 + 32
    if p >= len(cuerpo):
        return None, "corto"
    p += 1 + cuerpo[p]                                   # session id
    p += 2 + struct.unpack("!H", cuerpo[p:p + 2])[0]    # cipher suites
    p += 1 + cuerpo[p]                                   # compresion
    if p + 2 > len(cuerpo):
        return None, "sin_extensiones"
    fin = p + 2 + struct.unpack("!H", cuerpo[p:p + 2])[0]
    p += 2
    nombre, alpn = None, None
    while p + 4 <= min(fin, len(cuerpo)):
        tipo, largo = struct.unpack("!HH", cuerpo[p:p + 4])
        ext = cuerpo[p + 4:p + 4 + largo]
        if tipo == 0 and len(ext) >= 5:
            n = struct.unpack("!H", ext[3:5])[0]
            nombre = ext[5:5 + n].decode("ascii", "replace")
        elif tipo == 16 and len(ext) >= 3:
            alpn = []
            q = 2
            while q < len(ext):
                n = ext[q]
                alpn.append(ext[q + 1:q + 1 + n].decode("ascii", "replace"))
                q += 1 + n
        p += 4 + largo
    return nombre, ",".join(alpn) if alpn else ""


def main():
    flujos = OrderedDict()
    for ruta in sys.argv[1:]:
        for ts, trama in paquetes(ruta):
            r = tcp_de(trama)
            if not r:
                continue
            fam, src, dst, sport, dport, seq, flags, carga = r
            clave = (ip_txt(fam, src), sport, ip_txt(fam, dst), dport)
            f = flujos.setdefault(clave, {"t": ts, "segs": {}, "syn": False})
            if flags & 0x02:
                f["syn"] = True
            if carga and len(f["segs"]) < 4:
                f["segs"].setdefault(seq, carga)
    for (src, sport, dst, dport), f in flujos.items():
        datos = b"".join(f["segs"][k] for k in sorted(f["segs"]))
        nombre, extra = sni(datos)
        from datetime import datetime, timezone
        t = datetime.fromtimestamp(f["t"], timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.%fZ")[:-4]
        print(f"{t}\t{src}\t{dport}\tsni={nombre}\t{extra}")


if __name__ == "__main__":
    main()
