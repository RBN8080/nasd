// El alto sigue la última fila visible, incluso cuando cambia la tipografía.
(() => {
  'use strict';

  const movil = window.matchMedia('(max-width: 879px)');
  const pareja = [];
  let cuadro = 0;

  function altoHasta(contenido, fila) {
    return fila.getBoundingClientRect().bottom - contenido.getBoundingClientRect().top;
  }

  function alinear() {
    cuadro = 0;
    const propiedad = '--espacio-entre-registros';
    if (getComputedStyle(pareja[0].lista).getPropertyValue('--listas-en-paralelo').trim() !== '1') {
      for (const { lista } of pareja) lista.style.removeProperty(propiedad);
      return;
    }

    // Se descuenta el espacio ya aplicado para medir el alto natural. Se
    // reparte la diferencia entre registros reales y se conserva el tope.
    const medidas = pareja.map(({ lista, contenido, visibles, uniones }) => {
      const espacio = parseFloat(getComputedStyle(uniones[0].parentElement).rowGap) || 0;
      const alto = altoHasta(contenido, visibles.at(-1)) - espacio * uniones.length;
      return { lista, alto, huecos: uniones.length };
    });
    const mayor = Math.max(...medidas.map(medida => medida.alto));
    for (const { lista, alto, huecos } of medidas) {
      const espacio = `${Math.round((mayor - alto) / huecos * 4) / 4}px`;
      if (lista.style.getPropertyValue(propiedad) !== espacio) lista.style.setProperty(propiedad, espacio);
    }
  }

  function programarAlineacion() {
    if (pareja.length === 2 && !cuadro) cuadro = requestAnimationFrame(alinear);
  }

  for (const lista of document.querySelectorAll('[data-limite-lista]')) {
    const contenido = lista.firstElementChild;
    const maximo = Number(lista.dataset.limiteLista);
    const filas = Array.from(contenido.querySelectorAll('.it, .fl')).slice(0, maximo + 1);
    const esControl = lista.parentElement.classList.contains('control-registros');
    if (esControl) {
      const visibles = filas.slice(0, maximo);
      const uniones = visibles.filter(fila => fila.previousElementSibling?.classList.contains('it'));
      if (uniones.length) pareja.push({ lista, contenido, visibles, uniones });
    }
    const ajustar = () => {
      if (esControl) programarAlineacion();
      const limite = movil.matches ? 3 : maximo;
      lista.tabIndex = filas.length > limite ? 0 : -1;
      if (filas.length <= limite) {
        lista.style.setProperty('--alto-lista', 'none');
        return;
      }
      const alto = altoHasta(contenido, filas[limite - 1]);
      lista.style.setProperty('--alto-lista', `${alto}px`);
    };
    ajustar();
    movil.addEventListener('change', ajustar);
    if (typeof ResizeObserver !== 'function') continue;
    const cambios = new ResizeObserver(ajustar);
    cambios.observe(contenido);
    for (const fila of filas) cambios.observe(fila);
  }
})();

(() => {
  'use strict';

  const valores = document.getElementById('valores-actividad');
  const boton = document.querySelector('[data-valores-actividad]');
  if (!boton || typeof valores?.showModal !== 'function') return;
  boton.hidden = false;
  boton.addEventListener('click', () => valores.showModal());
})();

(() => {
  'use strict';

  const ficha = document.getElementById('ficha-seguridad');
  if (!ficha || typeof ficha.showModal !== 'function') return;

  const esEscritorioFicha = window.matchMedia('(min-width: 960px) and (hover: hover) and (pointer: fine)');
  let solicitud;
  let retorno;
  let esperaInteligencia;

  function sincronizarDetallesFicha(raiz) {
    if (!raiz || !esEscritorioFicha.matches) return;
    for (const detalle of raiz.querySelectorAll('[data-detalle-fuente]')) detalle.open = true;
  }

  async function actualizarInteligencia(bloque, destino, opciones, focoAlEnviar) {
    const respuesta = await fetch(destino, opciones);
    if (!respuesta.ok || respuesta.redirected) throw new Error('Inteligencia no disponible');
    const contenido = document.createElement('template');
    contenido.innerHTML = await respuesta.text();
    const nueva = contenido.content.querySelector('[data-inteligencia]');
    if (!ficha.open || !ficha.contains(bloque)) return;
    if (!nueva) throw new Error('Respuesta de inteligencia inválida');
    const posicion = ficha.scrollTop;
    const activo = document.activeElement;
    const enfocado = bloque.contains(activo) || (activo === document.body && focoAlEnviar);
    const claveFoco = enfocado ? (activo.dataset.focoInteligencia || focoAlEnviar) : null;
    const abrirTodo = esEscritorioFicha.matches;
    const abiertos = new Set(Array.from(bloque.querySelectorAll('[data-detalle-fuente][open]'), detalle => detalle.dataset.detalleFuente));
    for (const detalle of nueva.querySelectorAll('[data-detalle-fuente]')) {
      detalle.open = abrirTodo || abiertos.has(detalle.dataset.detalleFuente);
    }
    bloque.replaceWith(nueva);
    ficha.scrollTop = posicion;
    if (enfocado) {
      const destinoFoco = claveFoco && nueva.querySelector(`[data-foco-inteligencia="${CSS.escape(claveFoco)}"]:not(:disabled)`);
      (destinoFoco || nueva.querySelector('[data-foco-inteligencia="consulta"]'))?.focus({ preventScroll: true });
    }
    observarInteligencia();
  }

  function observarInteligencia() {
    clearTimeout(esperaInteligencia);
    const bloque = ficha.querySelector('[data-inteligencia-pendiente]');
    if (!ficha.open || !bloque) return;
    esperaInteligencia = setTimeout(async () => {
      try {
        await actualizarInteligencia(bloque, bloque.dataset.inteligencia);
      } catch {
        const aviso = bloque.querySelector('[data-aviso-inteligencia]');
        if (aviso) aviso.textContent = 'No se pudo actualizar el resultado. Vuelve a abrir la ficha.';
      }
    }, 2500);
  }

  function cerrar() {
    const enlace = ficha.querySelector('[data-cerrar-ficha]');
    if (!enlace) return;
    if (history.state?.fichaSeguridad) {
      history.back();
    } else {
      history.replaceState(history.state, '', enlace.href);
      ocultar();
    }
  }

  function ocultar() {
    solicitud?.abort();
    clearTimeout(esperaInteligencia);
    if (!ficha.open) return;
    ficha.close();
    retorno?.focus({ preventScroll: true });
  }

  async function abrir(destino, activador) {
    solicitud?.abort();
    const actual = new AbortController();
    solicitud = actual;
    try {
      const respuesta = await fetch(destino, { signal: actual.signal, headers: { 'X-NAS-Ficha': '1' } });
      if (!respuesta.ok || respuesta.redirected) throw new Error('Ficha no disponible');
      const contenido = document.createElement('template');
      contenido.innerHTML = await respuesta.text();
      if (actual.signal.aborted) return;
      if (!contenido.content.querySelector('[data-cerrar-ficha]')) {
        if (activador) location.assign(destino);
        return;
      }
      if (activador) {
        const menu = activador.closest('.menu-fila');
        retorno = menu?.querySelector('summary') || activador;
        if (menu) menu.open = false;
        // La lista sigue montada. Atrás debe conservar sus barras actuales.
        history.scrollRestoration = 'manual';
        history.pushState({ fichaSeguridad: true }, '', destino);
      }
      sincronizarDetallesFicha(contenido.content);
      ficha.replaceChildren(contenido.content);
      ficha.showModal();
      ficha.scrollTop = 0;
      observarInteligencia();
    } catch (error) {
      if (error.name !== 'AbortError') location.assign(destino);
    }
  }

  if (ficha.open) {
    ficha.removeAttribute('open');
    sincronizarDetallesFicha(ficha);
    ficha.showModal();
    observarInteligencia();
  }
  esEscritorioFicha.addEventListener('change', () => {
    if (ficha.open) sincronizarDetallesFicha(ficha);
  });

  document.addEventListener('click', (e) => {
    if (e.defaultPrevented || e.button !== 0 || e.metaKey || e.ctrlKey || e.shiftKey || e.altKey) return;
    const enlace = e.target.closest('a');
    if (enlace?.hasAttribute('data-abrir-ficha')) {
      e.preventDefault();
      abrir(enlace.href, enlace);
    } else if (enlace?.hasAttribute('data-cerrar-ficha')) {
      e.preventDefault();
      cerrar();
    }
  }, true);
  ficha.addEventListener('click', (e) => {
    if (esEscritorioFicha.matches && e.target.closest('[data-detalle-fuente] > summary')) {
      e.preventDefault();
      return;
    }
    if (e.target === ficha) {
      const caja = ficha.getBoundingClientRect();
      if (e.clientX < caja.left || e.clientX > caja.right || e.clientY < caja.top || e.clientY > caja.bottom) cerrar();
    }
  });
  ficha.addEventListener('cancel', (e) => {
    e.preventDefault();
    cerrar();
  });
  ficha.addEventListener('submit', async (e) => {
    const form = e.target.closest('[data-consultar-inteligencia], [data-importar-anyrun]');
    const bloque = form?.closest('[data-inteligencia]');
    if (!bloque) return;
    e.preventDefault();
    clearTimeout(esperaInteligencia);
    const importar = form.hasAttribute('data-importar-anyrun');
    const datos = new FormData(form);
    const boton = form.querySelector('button');
    const foco = boton === document.activeElement ? boton.dataset.focoInteligencia : null;
    boton.disabled = true;
    try {
      await actualizarInteligencia(bloque, form.action, {
        method: 'POST',
        headers: { 'X-NAS-Inteligencia': '1' },
        body: importar ? datos : new URLSearchParams(datos)
      }, foco);
    } catch {
      boton.disabled = false;
      const aviso = bloque.querySelector(importar ? '[data-aviso-anyrun]' : '[data-aviso-inteligencia]');
      if (aviso) aviso.textContent = importar ? 'No se pudo importar el archivo. Inténtalo de nuevo.' : 'No se pudo solicitar la consulta. Inténtalo de nuevo.';
      observarInteligencia();
    }
  });
  window.addEventListener('popstate', (e) => {
    if (e.state?.fichaSeguridad) abrir(location.href);
    else ocultar();
  });
})();

(() => {
  'use strict';

  // A los diez fallos seguidos se deja de intentar y se dice. Sin este tope,
  // una sesión caducada dejaría la pestaña reintentando en silencio para
  // siempre y el rótulo diría «reconectando…» sin que nunca vaya a reconectar.
  const FALLOS_PARA_RENDIRSE = 10;

  // El marco llega cada 2 s (intervaloSeguridadVivo). Cinco segundos son dos
  // marcos y medio perdidos: lo bastante para no encender el ámbar por un hipo
  // de la red, y lo bastante poco para que un flujo muerto se note mientras se
  // mira la pantalla.
  const PLAZO_SIN_DATOS = 5000;

  // EL FORMATO DE LA HORA LO FIJA GO, no este archivo (ADR-0017). Esto solo
  // reconoce el reloj que Go ya escribió para poder hacerlo AVANZAR entre
  // marcos; si algún día allí se cambiara el formato, este patrón dejaría de
  // reconocerlo y el piloto se limitaría a enseñar lo que llegue, quieto. Es
  // la forma segura de equivocarse: pierde el segundero, nunca inventa una
  // hora.
  const RELOJ = /^(\d{2}):(\d{2}):(\d{2})$/;

  let fallos = 0;
  let vivo = false;
  let ultimoMarco = 0;
  let reloj = null;   // [h, m, s] del último marco, o null si no se pudo leer
  let horaCruda = ''; // lo que mandó Go, tal cual, por si no se pudo leer

  function dd(n) {
    return String(n).padStart(2, '0');
  }

  function horaTexto() {
    if (!reloj) return horaCruda;
    return dd(reloj[0]) + ':' + dd(reloj[1]) + ':' + dd(reloj[2]);
  }

  // Avanzar un segundo es aritmética, no formato: los campos y el separador
  // siguen siendo los que Go eligió.
  function avanzarReloj() {
    if (!reloj) return;
    reloj[2]++;
    if (reloj[2] > 59) { reloj[2] = 0; reloj[1]++; }
    if (reloj[1] > 59) { reloj[1] = 0; reloj[0]++; }
    if (reloj[0] > 23) { reloj[0] = 0; }
  }

  function sincronizarReloj(hora) {
    horaCruda = hora || '';
    const m = RELOJ.exec(horaCruda);
    reloj = m ? [Number(m[1]), Number(m[2]), Number(m[3])] : null;
  }

  // El índice se construye UNA vez y no por marco: los nodos no cambian, solo
  // su texto. Recorrer el DOM cada dos segundos para encontrar lo mismo sería
  // trabajo tirado. Cada clave guarda VARIOS destinos porque la cinta lleva su
  // texto dos veces —el original y la copia que cierra el bucle sin hueco— y
  // las dos tienen que decir lo mismo o se vería un salto a mitad del ciclo.
  function indexar(atributo, dentro) {
    const m = new Map();
    for (const caja of document.querySelectorAll('[' + atributo + ']')) {
      const n = caja.querySelector(dentro);
      if (!n) continue;
      const clave = caja.getAttribute(atributo);
      if (!m.has(clave)) m.set(clave, []);
      m.get(clave).push({ caja: caja, valor: n });
    }
    return m;
  }

  // Escribir solo si cambió. El navegador no repinta lo que no se toca, y así
  // una selección de texto sobre una cifra quieta no se pierde en cada marco.
  function ponerTexto(el, texto) {
    if (el && el.textContent !== texto) el.textContent = texto;
  }

  function aplicarCifras(indice, cifras) {
    for (const c of cifras) {
      // Una clave que no está en la página se ignora sin ruido: es lo que pasa
      // durante un despliegue, con el navegador enseñando la página vieja y el
      // servidor mandando marcos nuevos.
      const donde = indice.get(c.clave);
      if (!donde) continue;
      for (const d of donde) ponerTexto(d.valor, c.valor);
    }
  }

  // LOS SEGMENTOS SE ESCRIBEN, NO SE CONSTRUYEN. Llega el texto ya compuesto
  // por Go y esto solo lo copia a su ancla: ni una decisión de redacción vive
  // en este archivo (ADR-0017). La clase sí cambia —la contención se pinta en
  // ámbar solo cuando hay algo que contener— y por eso viaja con el valor.
  // Devuelve si cambió algún texto: solo entonces puede cambiar el ancho de
  // la cinta, y solo entonces hace falta volver a medirla.
  function aplicarCinta(indice, segmentos) {
    let cambio = false;
    for (const sg of segmentos) {
      const donde = indice.get(sg.clave);
      if (!donde) continue;
      const clase = ('sg ' + (sg.clase || '')).trim();
      for (const d of donde) {
        if (d.valor && d.valor.textContent !== sg.valor) cambio = true;
        ponerTexto(d.valor, sg.valor);
        if (d.caja.className !== clase) d.caja.className = clase;
      }
    }
    return cambio;
  }

  // La duración de la animación también viaja como clase, nunca como estilo:
  // con «style-src 'self'» un estilo en línea se descarta en silencio.
  function ponerVelocidad(clase) {
    if (!clase) return;
    for (const pista of document.querySelectorAll('.marq-pista')) {
      if (pista.classList.contains(clase)) continue;
      pista.classList.remove('v1', 'v2', 'v3', 'v4', 'v5', 'v6');
      pista.classList.add(clase);
    }
  }

  // CUÁNTAS COPIAS DEL TEXTO HACEN FALTA PARA QUE LA CINTA NO SE VACÍE NUNCA.
  //
  // Aquí hubo una regla que PARABA la cinta cuando el texto ya cabía. El
  // responsable lo reportó el 2026-09-14 —en el escritorio no avanzaba— y
  // tenía razón: se pidió una marquesina, no un cartel que a veces se mueve.
  //
  // El problema que aquella regla tapaba es real: Go manda el texto DOS veces,
  // que es lo que hace falta cuando el texto desborda la ventana —el caso del
  // teléfono—, pero en un monitor ancho el texto es más estrecho que la
  // ventana y al desplazar una copia entera detrás queda hueco. La salida es
  // repetirlo hasta que, desplazado el ancho de UNA copia, siga quedando
  // contenido cubriendo la ventana:  (copias − 1) × ancho ≥ ancho de la caja.
  //
  // La clase «n<copias>» le dice al CSS que desplace 100/n, es decir UNA copia
  // exacta: así la distancia en píxeles no depende del ancho de la pantalla y
  // la duración que Go eligió por longitud sigue siendo la velocidad real.
  const COPIAS = [2, 3, 4, 5, 6, 8, 10, 12];

  function ajustarCopias() {
    let cambio = false;
    for (const caja of document.querySelectorAll('.marq-caja')) {
      const pista = caja.querySelector('.marq-pista');
      if (!pista) continue;
      const tiras = pista.querySelectorAll('.tira');
      if (!tiras.length) continue;
      const base = tiras[0];
      const ancho = base.scrollWidth;
      // Sin ancho medible no se decide nada. Pasa mientras las tipografías
      // propias siguen cargando, y decidir ahí dejaría copias de más —o de
      // menos— congeladas para toda la sesión. Por eso se vuelve a llamar
      // cuando las fuentes están listas.
      if (!ancho) continue;
      const hacenFalta = Math.ceil(caja.clientWidth / ancho) + 1;
      let n = COPIAS[COPIAS.length - 1];
      for (const c of COPIAS) {
        if (c >= hacenFalta) { n = c; break; }
      }
      if (tiras.length !== n) {
        // Se reconstruye desde la PRIMERA, que es la que lleva el texto que
        // se lee; las demás son decorado y van «aria-hidden» para que un
        // lector de pantalla no repita la misma frase doce veces.
        for (let i = tiras.length - 1; i > 0; i--) tiras[i].remove();
        for (let i = 1; i < n; i++) {
          const copia = base.cloneNode(true);
          copia.classList.add('marq-copia');
          copia.setAttribute('aria-hidden', 'true');
          pista.appendChild(copia);
        }
        cambio = true;
      }
      const clase = 'n' + n;
      if (!pista.classList.contains(clase)) {
        for (const c of COPIAS) pista.classList.remove('n' + c);
        pista.classList.add(clase);
      }
    }
    return cambio;
  }

  function marcarPiloto(estado, texto) {
    const p = document.getElementById('piloto');
    if (!p) return;
    const clase = 'pil pil-' + estado;
    if (p.className !== clase) p.className = clase;
    ponerTexto(p.querySelector('.pil-txt'), texto);
    ponerTexto(p.querySelector('.pil-hr'), horaTexto());
  }

  // El aviso solo aparece, nunca desaparece: si la contención cambió y volvió a
  // su sitio mientras se miraba, lo que se está viendo sigue sin ser lo que hay.
  function vigilarContencion(caja, aviso, cuantas) {
    if (!caja || !aviso || aviso.hidden === false) return;
    if (Number(caja.dataset.contencion) !== cuantas) aviso.hidden = false;
  }

  function arrancar() {
    const cifras = indexar('data-cifra', '.cifra');
    // EL ÍNDICE DE LA CINTA NO PUEDE SER CONSTANTE, al revés que el de las
    // cifras: ajustarCopias crea y destruye nodos según el ancho, y un índice
    // viejo apuntaría a copias que ya no están en la página mientras las
    // nuevas se quedan con el texto del momento en que se clonaron. Se rehace
    // cada vez que el número de copias cambia, y solo entonces.
    let cinta = indexar('data-seg', '.vl');
    // Sin nada que refrescar no se abre el flujo: poner al nodo a muestrear
    // para nadie es gasto puro. Mismo cortocircuito que cuentas.js.
    if (cifras.size === 0 && cinta.size === 0) return;

    const caja = document.querySelector('.marq');
    const aviso = document.getElementById('contencion-nueva');
    function recolocar() {
      if (ajustarCopias()) cinta = indexar('data-seg', '.vl');
    }
    recolocar();
    window.addEventListener('resize', recolocar);
    // LAS TIPOGRAFÍAS PROPIAS LLEGAN DESPUÉS Y CAMBIAN EL ANCHO DEL TEXTO
    // (estilo.css las sirve desde el binario con font-display:swap). Medir
    // solo al arrancar dejaría las copias calculadas sobre la fuente del
    // sistema, que no es la que se acaba viendo.
    if (document.fonts && document.fonts.ready) {
      document.fonts.ready.then(recolocar).catch(() => {});
    }

    // EL FLUJO LLEVA LA MISMA CONSULTA QUE LA PÁGINA, y esa es la pieza que lo
    // hace honesto: las cifras de este panel dependen del filtro —origen,
    // ventana y motivo—, así que un flujo sin filtro estaría refrescando las
    // cifras de otra vista encima de las que se están leyendo.
    // EL MAPA SE ENCIENDE EN VIVO (consola 2): cada rechazo de Internet que
    // trae el marco ilumina su país un instante y deja un anillo donde está.
    // El país se colorea solo si ya tiene forma en la capa; el anillo sale
    // siempre, porque el servidor manda el punto (llegadasDesde). Con
    // «reducir movimiento» el país se ilumina y no hay anillo que crezca.
    const NS = 'http://www.w3.org/2000/svg';
    function encender(llegadas) {
      const capa = document.querySelector('.mcapa');
      if (!capa || !llegadas.length) return;
      for (const l of llegadas) {
        const forma = capa.querySelector('[data-iso="' + l.iso + '"]');
        if (forma) {
          forma.classList.remove('pulso');
          void forma.getBoundingClientRect(); // reinicia la animación si ya corría
          forma.classList.add('pulso');
          setTimeout(() => forma.classList.remove('pulso'), 1700);
        }
        const anillo = document.createElementNS(NS, 'circle');
        anillo.setAttribute('class', 'anillo');
        anillo.setAttribute('cx', String(l.x));
        anillo.setAttribute('cy', String(l.y));
        anillo.setAttribute('r', '24');
        capa.appendChild(anillo);
        setTimeout(() => anillo.remove(), 1700);
      }
      const lector = document.getElementById('lector-mapa');
      const ultima = llegadas[llegadas.length - 1];
      if (lector && ultima.nombre && !document.querySelector('#procedencia:hover, #paises:hover')) {
        lector.textContent = 'Ahora · ' + ultima.nombre;
      }
    }

    // NADA SE ESCRIBE MIENTRAS ALGO SE MUEVE (quieto.js, la misma pausa que
    // Estado): el marco se guarda —solo el último— y se pinta al parar. La
    // cinta se vuelve a medir solo si cambió su texto: medirla obliga al
    // navegador a recalcular la página, y hacerlo en cada marco era gratis en
    // el ordenador y caro en el teléfono.
    const quieto = window.nasQuieto;
    const pintar = (quieto ? quieto.pintor : function (f) { return f; })(function (marco) {
      marcarPiloto('vivo', 'en vivo');
      aplicarCifras(cifras, marco.cifras || []);
      const cambio = aplicarCinta(cinta, marco.cinta || []);
      ponerVelocidad(marco.velocidad);
      if (cambio) recolocar();
      vigilarContencion(caja, aviso, marco.contencion || 0);
      encender(marco.llegadas || []);
    });

    const flujo = new EventSource('/seguridad/flujo' + location.search);

    flujo.onmessage = (e) => {
      let marco;
      try {
        marco = JSON.parse(e.data);
      } catch {
        // Un marco ilegible se ignora: el siguiente llega en dos segundos y
        // trae el estado entero, así que no hay nada que reconstruir.
        return;
      }
      fallos = 0;
      vivo = true;
      ultimoMarco = Date.now();
      sincronizarReloj(marco.hora);
      pintar(marco);
    };

    flujo.onerror = () => {
      fallos++;
      vivo = false;
      if (fallos >= FALLOS_PARA_RENDIRSE) {
        flujo.close();
        marcarPiloto('corte', 'sin conexión — recargue');
        return;
      }
      marcarPiloto('aviso', 'reconectando…');
    };

    // EL RELOJ CORRE AL SEGUNDO AUNQUE EL DATO LLEGUE CADA DOS.
    //
    // La cadencia del flujo NO se toca: está razonada en vivo_seguridad.go
    // —relee dos anillos y el archivo del sensor, 100 KB de disco, en un A53—.
    // Lo que corre al segundo es el reloj, y solo MIENTRAS el flujo lo
    // confirme: cada marco lo resincroniza con la hora del nodo, y en cuanto
    // se pasa el plazo sin noticias el reloj se queda quieto y el piloto vira
    // a ámbar. Un reloj detenido es lo que delata un panel congelado, y a un
    // segundo de resolución se nota al instante.
    setInterval(() => {
      if (!vivo) return;
      if (Date.now() - ultimoMarco > PLAZO_SIN_DATOS) {
        vivo = false;
        marcarPiloto('aviso', 'sin datos desde');
        return;
      }
      avanzarReloj();
      // El reloj avanza siempre; se escribe cuando la página está quieta.
      if (quieto && quieto.seMueve()) return;
      marcarPiloto('vivo', 'en vivo');
    }, 1000);
  }

  arrancar();
})();

// El lector del mapa de «Procedencia» — ADR-0089.
//
// MEJORA PROGRESIVA ESTRICTA, como el flujo de arriba: sin este bloque no
// falta ni un dato. Cada trazo del mapa lleva su <title>, que es lo que el
// navegador enseña al posar el cursor, y la lista de al lado dice lo mismo
// escrito. Lo que añade esto es que la información aparezca SIN posar —con el
// dedo y con el tabulador—, que es justo lo que un <title> no sabe hacer: en
// un teléfono no se enseña nunca.
//
// NO RECALCULA NADA. La capa que se pinta la decide el servidor y viaja en la
// URL (?capa=), así que aquí no hay cifras que derivar: cada elemento trae ya
// escrita su línea en «data-lectura» y esto solo la copia al sitio donde se
// lee. Es la misma disciplina que ADR-0017 aplica al resto de la página —
// quien decide cómo se escribe un dato es Go, no el navegador.
(() => {
  'use strict';

  const lector = document.getElementById('lector-mapa');
  const seccion = document.getElementById('procedencia');
  // Sin mapa en la página no hay nada que enganchar. Pasa siempre que no hay
  // base de operadores instalada, que es un estado normal y no un fallo.
  if (!lector || !seccion) return;
  // DOS RAÍCES desde la consola 2: la lista de países vive en su propio panel
  // (#paises), y posar sobre una fila tiene que seguir marcando su país.
  const raices = [seccion, document.getElementById('paises')].filter(Boolean);

  const reposo = lector.dataset.reposo || '';

  // El realce se mueve de un elemento a otro, nunca se acumula: el país que
  // se está leyendo es uno.
  let marcado = null;
  function marcar(iso) {
    if (marcado === iso) return;
    marcado = iso;
    for (const raiz of raices) {
      for (const el of raiz.querySelectorAll('[data-iso]')) {
        el.classList.toggle('act', iso !== null && el.dataset.iso === iso);
      }
    }
  }

  function leer(el) {
    if (!el) return;
    const texto = el.dataset.lectura;
    if (!texto) return;
    lector.textContent = texto;
    marcar(el.dataset.iso);
  }

  function soltar() {
    lector.textContent = reposo;
    marcar(null);
  }

  // Delegación en la sección entera: el mapa y la lista comparten el mismo
  // «data-iso», así que posar sobre China o sobre su fila hacen lo mismo — y
  // se realzan las dos a la vez, que es lo que las relaciona sin una leyenda
  // que lo explique.
  for (const raiz of raices) {
    raiz.addEventListener('pointerover', (e) => {
      const el = e.target.closest('[data-lectura]');
      if (el) leer(el);
    });
    // focusin y no focus: focus no burbujea, y sin esto el tabulador movería
    // el realce sin escribir la línea.
    raiz.addEventListener('focusin', (e) => {
      const el = e.target.closest('[data-lectura]');
      if (el) leer(el);
    });
    raiz.addEventListener('pointerleave', soltar);
  }

  // En un teléfono no hay «salir» de un elemento: se toca otro o se toca
  // fuera. Sin esto, la línea se quedaría con el último país tocado para
  // siempre, diciendo algo que ya no se está mirando.
  document.addEventListener('pointerdown', (e) => {
    if (!raices.some((raiz) => raiz.contains(e.target))) soltar();
  });
})();
