#!/usr/bin/env python3
"""Comprueba un paquete del respaldo del correo de 07 sin extraerlo.

Lo usa 24_respaldo_correo.sh tras cada bajada. Es código de 01: no se ejecuta
nada que venga del VPS, solo se leen sus datos. El esquema de MANIFIESTO.json
lo dio 07 el 2026-11-28:

  {"version": 1, "creado_utc": "...", "total_archivos": int, "total_bytes": int,
   "omitidos": int, "entradas": [{"ruta": "...", "categoria": "dkim|maildir|config",
   "tamano": int, "modo": "0600", "sha256": "hex64"}]}

Reglas: rutas relativas sin «..»; solo archivos regulares (y carpetas), nada
de enlaces; el tar y las entradas coinciden exactamente; tamaño y sha256 por
archivo; al menos un dkim/*.private con modo 0600.

Nunca se extrae nada a disco: cada miembro se lee en memoria por bloques. Así
un nombre hostil (CWE-22) no puede escribir fuera de ningún sitio.

Uso: comprobar_correo.py PAQUETE.tar.gz   -> salida 0 si está bien; 1 y el motivo si no.
"""

from __future__ import annotations

import hashlib
import json
import sys
import tarfile
from pathlib import PurePosixPath

MANIFIESTO = "MANIFIESTO.json"
MAX_MIEMBROS = 200_000
MAX_MANIFIESTO = 64 * 1024 * 1024
CATEGORIAS = {"dkim", "maildir", "config"}


def ruta_segura(nombre: str) -> bool:
    p = PurePosixPath(nombre)
    return bool(nombre) and not p.is_absolute() and ".." not in p.parts and "\\" not in nombre


def comprobar(paquete: str) -> list[str]:
    """Devuelve la lista de problemas; vacía si el paquete está bien."""
    problemas: list[str] = []
    hallados: dict[str, tuple[int, str]] = {}
    manifiesto = None
    try:
        with tarfile.open(paquete, mode="r:gz") as tar:
            for n, m in enumerate(tar, 1):
                if n > MAX_MIEMBROS:
                    return [f"más de {MAX_MIEMBROS} miembros"]
                nombre = m.name[2:] if m.name.startswith("./") else m.name
                nombre = nombre.rstrip("/")
                if not nombre:
                    continue
                if not ruta_segura(nombre):
                    problemas.append(f"ruta no segura: {m.name!r}")
                    continue
                if m.isdir():
                    continue
                if not m.isreg():
                    problemas.append(f"no es un archivo regular: {nombre}")
                    continue
                f = tar.extractfile(m)
                if f is None:
                    problemas.append(f"no se puede leer: {nombre}")
                    continue
                if nombre == MANIFIESTO:
                    if m.size > MAX_MANIFIESTO:
                        problemas.append("MANIFIESTO.json demasiado grande")
                        continue
                    try:
                        manifiesto = json.loads(f.read().decode("utf-8"))
                    except (ValueError, UnicodeDecodeError) as e:
                        problemas.append(f"MANIFIESTO.json no es JSON válido: {e}")
                    continue
                if nombre in hallados:
                    problemas.append(f"ruta repetida en el tar: {nombre}")
                h = hashlib.sha256()
                total = 0
                for bloque in iter(lambda: f.read(1024 * 1024), b""):
                    h.update(bloque)
                    total += len(bloque)
                hallados[nombre] = (total, h.hexdigest())
    except (tarfile.TarError, OSError, EOFError) as e:
        return [f"el paquete no se lee entero: {e}"]

    if manifiesto is None:
        return problemas + ["falta MANIFIESTO.json"]
    if not isinstance(manifiesto, dict) or manifiesto.get("version") != 1:
        return problemas + ["versión de manifiesto desconocida"]
    entradas = manifiesto.get("entradas")
    if not isinstance(entradas, list):
        return problemas + ["el manifiesto no trae lista de entradas"]

    declaradas: dict[str, dict] = {}
    for e in entradas:
        if not isinstance(e, dict) or not isinstance(e.get("ruta"), str):
            problemas.append("entrada sin ruta")
            continue
        ruta = e["ruta"]
        if not ruta_segura(ruta):
            problemas.append(f"ruta no segura en el manifiesto: {ruta!r}")
        if ruta in declaradas:
            problemas.append(f"ruta repetida en el manifiesto: {ruta}")
        if e.get("categoria") not in CATEGORIAS:
            problemas.append(f"categoría desconocida en {ruta}")
        declaradas[ruta] = e

    for ruta in sorted(set(declaradas) - set(hallados)):
        problemas.append(f"falta en el tar: {ruta}")
    for ruta in sorted(set(hallados) - set(declaradas)):
        problemas.append(f"sobra en el tar: {ruta}")
    for ruta in sorted(set(declaradas) & set(hallados)):
        tam, suma = hallados[ruta]
        e = declaradas[ruta]
        if e.get("tamano") != tam:
            problemas.append(f"tamaño distinto: {ruta}")
        if str(e.get("sha256", "")).lower() != suma:
            problemas.append(f"sha256 distinto: {ruta}")

    if manifiesto.get("total_archivos") != len(entradas):
        problemas.append("total_archivos no cuadra con las entradas")
    if manifiesto.get("total_bytes") != sum(t for t, _ in hallados.values()):
        problemas.append("total_bytes no cuadra con el contenido")
    if not any(
        r.startswith("dkim/") and r.endswith(".private") and e.get("modo") == "0600"
        for r, e in declaradas.items()
    ):
        problemas.append("no hay ninguna llave dkim/*.private con modo 0600")
    return problemas


def main(argv: list[str]) -> int:
    if len(argv) != 2:
        print("Uso: comprobar_correo.py PAQUETE.tar.gz", file=sys.stderr)
        return 2
    problemas = comprobar(argv[1])
    if problemas:
        for p in problemas[:20]:
            print(p)
        return 1
    print("OK")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
