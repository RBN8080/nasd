"""Prueba el guion real en Linux, sin red, root ni escrituras en el sistema.

Ejecutar: python3 20_APROVISIONAMIENTO/pruebas/geoip_cadencia_test.py
"""

import os
from pathlib import Path
import subprocess
import tempfile
import unittest


class Cadencia(unittest.TestCase):
    def test_actualizacion_y_reintentos(self):
        original = Path(__file__).resolve().parents[1] / "18_geoip.sh"
        with tempfile.TemporaryDirectory() as temporal:
            raiz = Path(temporal)
            binarios = raiz / "bin"
            binarios.mkdir()
            volumen = raiz / "volumen"
            (volumen / "estado").mkdir(parents=True)
            base = volumen / "estado/geoip"
            marca = volumen / "estado/geoip-ultimo-exito"
            llamadas = raiz / "llamadas"
            for nombre, cuerpo in {
                "id": "echo 0",
                "mountpoint": "exit 0",
                "date": "echo 2000000000",
                "curl": f'echo descarga >> "{llamadas}"; exit 1',
                "systemctl": f'echo reinicio >> "{llamadas}"; exit 99',
            }.items():
                destino = binarios / nombre
                destino.write_text("#!/bin/sh\n" + cuerpo + "\n")
                destino.chmod(0o755)
            guion = raiz / "actualizar.sh"
            texto = original.read_text().replace("VOLUMEN=/srv/nas", f'VOLUMEN="{volumen}"')
            texto = texto.replace("NASD=/usr/local/bin/nasd", "NASD=/bin/true")
            texto = texto.replace("/run/lock/nas-geoip.lock", str(raiz / "bloqueo"))
            guion.write_text(texto)
            entorno = dict(os.environ, PATH=f"{binarios}:{os.environ['PATH']}")

            def correr(*args):
                return subprocess.run(["bash", str(guion), *args], env=entorno,
                                      capture_output=True, text=True)

            def fechar(edad):
                base.write_text("base de prueba")
                os.utime(base, (2000000000 - edad,) * 2)
                marca.unlink(missing_ok=True)
                llamadas.unlink(missing_ok=True)

            for edad in (0, 15 * 86400 - 1):
                fechar(edad)
                resultado = correr("--automatico")
                self.assertEqual(resultado.returncode, 0, resultado.stdout + resultado.stderr)
                self.assertFalse(llamadas.exists(), "una base reciente provocó E/S o reinicio")
                self.assertEqual(marca.stat().st_mtime, base.stat().st_mtime)

            for edad in (15 * 86400, 16 * 86400, 40 * 86400):
                fechar(edad)
                for _ in range(2):
                    self.assertNotEqual(correr("--automatico").returncode, 0)
                self.assertEqual(llamadas.read_text().splitlines(), ["descarga", "descarga"])
                self.assertEqual(marca.stat().st_mtime, base.stat().st_mtime)

            fechar(-3600)
            self.assertNotEqual(correr("--automatico").returncode, 0)
            self.assertFalse(llamadas.exists(), "fecha futura tratada como actualizable")

            # Una base publicada antes de fallar la carga no oculta el fallo:
            # el reintento usa la última carga verificada, no la base nueva.
            fechar(0)
            marca.touch()
            os.utime(marca, (2000000000 - 16 * 86400,) * 2)
            self.assertNotEqual(correr("--automatico").returncode, 0)
            self.assertEqual(llamadas.read_text().strip(), "descarga")

            fechar(0)
            self.assertNotEqual(correr().returncode, 0)
            self.assertEqual(llamadas.read_text().strip(), "descarga", "manual omitió la descarga")
            llamadas.unlink()
            self.assertNotEqual(correr("--desconocido").returncode, 0)
            self.assertFalse(llamadas.exists())


if __name__ == "__main__":
    unittest.main()
