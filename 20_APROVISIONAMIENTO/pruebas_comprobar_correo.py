"""Pruebas de comprobar_correo.py con paquetes sintéticos."""

import hashlib
import io
import json
import os
import tarfile
import tempfile
import unittest

from comprobar_correo import comprobar

LLAVE = b"-----BEGIN PRIVATE KEY-----\nfalsa\n"
CORREO = b"From: a@b\n\nhola\n"


def entrada(ruta, datos, categoria, modo="0600"):
    return {"ruta": ruta, "categoria": categoria, "tamano": len(datos),
            "modo": modo, "sha256": hashlib.sha256(datos).hexdigest()}


def paquete(carpeta, archivos, manifiesto=None, extra=None):
    """archivos: {ruta: bytes}. extra: función que recibe el tar abierto."""
    if manifiesto is None:
        entradas = [entrada(r, d, r.split("/")[0]) for r, d in archivos.items()]
        manifiesto = {"version": 1, "creado_utc": "2026-11-28T20:44:58Z",
                      "total_archivos": len(entradas),
                      "total_bytes": sum(len(d) for d in archivos.values()),
                      "omitidos": 0, "entradas": entradas}
    ruta = os.path.join(carpeta, "p.tar.gz")
    with tarfile.open(ruta, "w:gz") as tar:
        def poner(nombre, datos):
            info = tarfile.TarInfo(nombre)
            info.size = len(datos)
            tar.addfile(info, io.BytesIO(datos))
        for r, d in archivos.items():
            poner(r, d)
        if manifiesto is not False:
            poner("MANIFIESTO.json", json.dumps(manifiesto).encode())
        if extra:
            extra(tar)
    return ruta


BUENOS = {"dkim/s1.private": LLAVE, "maildir/correo/new/1": CORREO,
          "config/vmailbox": b"x@y correo/\n"}


class Comprobar(unittest.TestCase):
    def setUp(self):
        self.t = tempfile.TemporaryDirectory()
        self.d = self.t.name

    def tearDown(self):
        self.t.cleanup()

    def test_paquete_bueno(self):
        self.assertEqual(comprobar(paquete(self.d, BUENOS)), [])

    def test_sha_distinto(self):
        man = json.loads(json.dumps({"version": 1, "total_archivos": 3,
                                     "total_bytes": sum(len(v) for v in BUENOS.values()),
                                     "entradas": [entrada(r, d, r.split("/")[0]) for r, d in BUENOS.items()]}))
        man["entradas"][1]["sha256"] = "0" * 64
        self.assertIn("sha256 distinto: maildir/correo/new/1", comprobar(paquete(self.d, BUENOS, man)))

    def test_falta_y_sobra(self):
        man = {"version": 1, "total_archivos": 2, "total_bytes": len(LLAVE) + len(CORREO),
               "entradas": [entrada("dkim/s1.private", LLAVE, "dkim"),
                            entrada("maildir/otro", CORREO, "maildir")]}
        p = comprobar(paquete(self.d, {"dkim/s1.private": LLAVE, "maildir/correo/new/1": CORREO}, man))
        self.assertIn("falta en el tar: maildir/otro", p)
        self.assertIn("sobra en el tar: maildir/correo/new/1", p)

    def test_sin_manifiesto(self):
        self.assertIn("falta MANIFIESTO.json", comprobar(paquete(self.d, BUENOS, manifiesto=False)))

    def test_sin_llave_dkim_0600(self):
        man = {"version": 1, "total_archivos": 1, "total_bytes": len(LLAVE),
               "entradas": [entrada("dkim/s1.private", LLAVE, "dkim", modo="0644")]}
        self.assertIn("no hay ninguna llave dkim/*.private con modo 0600",
                      comprobar(paquete(self.d, {"dkim/s1.private": LLAVE}, man)))

    def test_enlace_y_ruta_hostil(self):
        def extra(tar):
            enlace = tarfile.TarInfo("maildir/enlace")
            enlace.type = tarfile.SYMTYPE
            enlace.linkname = "/etc/shadow"
            tar.addfile(enlace)
            hostil = tarfile.TarInfo("../fuera")
            hostil.size = 1
            tar.addfile(hostil, io.BytesIO(b"x"))
        p = comprobar(paquete(self.d, BUENOS, extra=extra))
        self.assertIn("no es un archivo regular: maildir/enlace", p)
        self.assertIn("ruta no segura: '../fuera'", p)

    def test_paquete_truncado(self):
        ruta = paquete(self.d, BUENOS)
        with open(ruta, "r+b") as f:
            f.truncate(os.path.getsize(ruta) // 2)
        self.assertTrue(comprobar(ruta)[0].startswith("el paquete no se lee entero"))


if __name__ == "__main__":
    unittest.main()
