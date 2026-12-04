// La muestra viene del nodo. El reloj local solo cubre el tiempo entre lecturas.
'use strict';

(function () {
  const reloj = document.querySelector('[data-uptime-ms]');
  if (!reloj) return;

  const escritorio = matchMedia('(min-width: 880px)');
  const INTERVALO_MUESTRA_MS = 60000;
  let base = Number(reloj.dataset.uptimeMs);
  let momento = performance.now();
  let intento = momento;
  let vigente = true;
  let consultando = false;
  let intervalo = 0;

  function pintar() {
    if (!vigente || !intervalo) return;
    const total = Math.floor((base + performance.now() - momento) / 1000);
    const dias = Math.floor(total / 86400);
    const horas = String(Math.floor(total / 3600) % 24).padStart(2, '0');
    const minutos = String(Math.floor(total / 60) % 60).padStart(2, '0');
    const segundos = String(total % 60).padStart(2, '0');
    const texto = `${Math.floor(dias / 365)} a ${dias % 365} d ${horas} h ${minutos} min ${segundos} s`;
    if (reloj.textContent !== texto) reloj.textContent = texto;
  }

  async function consultar() {
    if (consultando) return;
    consultando = true;
    intento = performance.now();
    try {
      const respuesta = await fetch('/estado/uptime', { redirect: 'error', signal: AbortSignal.timeout(5000) });
      if (!respuesta.ok) throw new Error();
      const muestra = await respuesta.json();
      if (!Number.isSafeInteger(muestra) || muestra < 0) throw new Error();
      base = muestra;
      momento = performance.now();
      vigente = true;
      pintar();
    } catch {
      // Si el nodo no responde, conserva la última lectura hasta reconectar.
      vigente = false;
    } finally {
      consultando = false;
    }
  }

  function actualizar() {
    if (document.hidden || !escritorio.matches) {
      clearInterval(intervalo);
      intervalo = 0;
      return;
    }
    if (!intervalo) {
      intervalo = setInterval(function () {
        if (performance.now() - intento >= INTERVALO_MUESTRA_MS) consultar();
        pintar();
      }, 1000);
    }
    consultar();
  }

  document.addEventListener('visibilitychange', actualizar);
  escritorio.addEventListener('change', actualizar);
  window.addEventListener('pageshow', function (e) {
    if (e.persisted) actualizar();
  });
  actualizar();
})();
