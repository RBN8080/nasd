(() => {
  'use strict';

  const clave = 'nas.archivos.vista';
  const raiz = document.documentElement;

  // El atributo se aplica antes de pintar el listado para conservar la vista
  // al entrar en otra carpeta sin mostrar primero el otro formato.
  function vistaGuardada() {
    try {
      const vista = localStorage.getItem(clave);
      return vista === 'lista' || vista === 'mosaico' ? vista : 'mosaico';
    } catch {
      return raiz.dataset.vistaArchivos;
    }
  }

  raiz.dataset.vistaArchivos = vistaGuardada();

  window.addEventListener('DOMContentLoaded', () => {
    const selector = document.getElementById('vistas-archivos');
    const opciones = selector.querySelectorAll('button');

    function mostrar(vista) {
      raiz.dataset.vistaArchivos = vista;
      for (const opcion of opciones) {
        opcion.setAttribute('aria-pressed', String(opcion.dataset.vista === vista));
      }
    }

    for (const opcion of opciones) {
      opcion.addEventListener('click', () => {
        const vista = opcion.dataset.vista;
        mostrar(vista);
        try { localStorage.setItem(clave, vista); } catch { /* Disponible en la página actual. */ }
      });
    }

    mostrar(raiz.dataset.vistaArchivos);
    selector.hidden = false;
    window.addEventListener('pageshow', () => mostrar(vistaGuardada()));
  });
})();
