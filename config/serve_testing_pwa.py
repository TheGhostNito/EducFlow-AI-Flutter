"""Sirve la compilación local de EducFlow AI Testing en el puerto 8765."""

import re
from argparse import ArgumentParser
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path


class TestingHandler(SimpleHTTPRequestHandler):
    # Windows puede registrar .js como text/plain. PDFium carga su cliente
    # como módulo y el navegador exige un tipo JavaScript explícito.
    extensions_map = {
        **SimpleHTTPRequestHandler.extensions_map,
        ".js": "text/javascript",
        ".mjs": "text/javascript",
        ".wasm": "application/wasm",
    }

    def end_headers(self):
        self.send_header("Cache-Control", "no-store")
        super().end_headers()


def main():
    parser = ArgumentParser(description=__doc__)
    parser.add_argument(
        "--salida",
        default="testing-pwa",
        help="Nombre de la carpeta de Testing dentro de build",
    )
    opciones = parser.parse_args()
    if not re.fullmatch(r"testing-pwa(?:-[a-z0-9]+)*", opciones.salida):
        parser.error("Indica una carpeta de Testing dentro de build.")
    build = (Path(__file__).resolve().parents[1] / "build").resolve()
    root = (build / opciones.salida).resolve()
    if root.parent != build:
        parser.error("La carpeta de Testing debe permanecer dentro de build.")
    if not (root / "version.json").is_file():
        raise SystemExit("Genera la PWA con config/build_testing_pwa.ps1 antes de servirla.")
    handler = partial(TestingHandler, directory=str(root))
    with ThreadingHTTPServer(("127.0.0.1", 8765), handler) as server:
        server.serve_forever()


if __name__ == "__main__":
    main()
