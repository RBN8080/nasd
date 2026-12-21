package web

import (
	"context"
	"time"

	"nasd/internal/adaptadores/sistema"
	"nasd/internal/almacen"
	"nasd/internal/aviso"
)

// Ciclo de vida de las subidas abandonadas — cierra los hallazgos 1, 2 y 3
// del análisis del 2026-07-31, que eran el mismo problema visto desde tres
// ángulos: NADA LIMPIABA LO QUE SE ABANDONA.
//
// Medido antes de esto: 20 subidas creadas y abandonadas dejaban 20
// descriptores abiertos que no se liberaban nunca, 20 entradas en memoria y
// 20 archivos en disco que sobrevivían incluso a un reinicio.
//
// Son tres controles distintos y hay que no confundirlos:
//
//  1. DESALOJO de memoria — libera el descriptor, CONSERVA el parcial.
//     Es barato y frecuente. Una subida desalojada sigue siendo reanudable.
//
//  2. EXPIRACIÓN en disco — BORRA el parcial. Es destructivo, poco frecuente
//     y siempre queda registrado (ADR-0029: nunca en silencio).
//
//  3. LÍMITE de subidas simultáneas — impide que se llegue a acumular.
//     Sin autenticación en la Fase 2, cualquiera en la LAN podía crear
//     subidas en bucle hasta agotar descriptores (04_SEGURIDAD.md §7, fila
//     Denegación, que estaba sin implementar).

const (
	// Tras este tiempo sin recibir bytes, la subida se saca de memoria y se
	// cierra su descriptor. El parcial SIGUE EN DISCO y es reanudable: el
	// siguiente HEAD o PATCH lo reabre. [R]
	inactividadParaDesalojar = 10 * time.Minute

	// Tras este tiempo sin recibir bytes, el parcial se BORRA del disco.
	//
	// ADR-0029: se expira por INACTIVIDAD, no por antigüedad. Una subida
	// legítima de 5 GB puede durar días con pausas, y la antigüedad
	// castigaría justo el caso que RF-12 existe para servir. [R]
	inactividadParaExpirar = 7 * 24 * time.Hour

	// Techo de subidas simultáneas en memoria. Con ~1 descriptor cada una y
	// 592 MB de RAM (RES-01), es holgado para el uso real —un usuario— y
	// acota el abuso. [R]
	maxSubidasEnCurso = 64

	intervaloMantenimiento = 5 * time.Minute
)

// Mantener arranca el ciclo de limpieza. Devuelve la función de parada.
//
// Se ejecuta FUERA del camino de las peticiones (RNF-04, RNF-11): ni bloquea
// un listado ni calienta la CPU en medio de una subida.
func (s *Servidor) Mantener(ctx context.Context) func() {
	ctxM, parar := context.WithCancel(ctx)
	go func() {
		// Una pasada al arrancar: si el proceso anterior murió a lo bruto,
		// puede haber quedado bastante que expirar.
		s.mantener(ctxM)
		t := time.NewTicker(intervaloMantenimiento)
		defer t.Stop()
		for {
			select {
			case <-ctxM.Done():
				return
			case <-t.C:
				s.mantener(ctxM)
			}
		}
	}()
	return parar
}

// almacenDeParciales es lo ÚNICO que la expiración necesita del almacén.
//
// Se declara aquí, estrecho a propósito: el mantenimiento no debe poder
// borrar archivos del usuario ni listar directorios, solo tratar con
// parciales. Y hace la lógica comprobable sin tocar disco.
type almacenDeParciales interface {
	Reanudables(context.Context) ([]almacen.Parcial, error)
	BorrarParcial(context.Context, string) error
}

func (s *Servidor) mantener(ctx context.Context) {
	if n := s.subidas.desalojarInactivas(inactividadParaDesalojar); n > 0 {
		// No es un aviso: desalojar es lo normal y no destruye nada.
		s.reg.Info("subidas desalojadas de memoria",
			"cuantas", n, "siguen_reanudables", true)
	}
	if n := s.sesiones.Purgar(); n > 0 {
		s.reg.Info("sesiones caducadas purgadas", "cuantas", n)
	}
	s.limitador.purgar()
	s.resumirPeticiones()
	s.miniaturaFallidas.purgar()
	s.expirarParciales(ctx, s.almacenRaiz)
	s.vigilar(ctx)
}

// vigilar evalúa la salud del nodo y anuncia los cambios.
//
// # ESTE COMENTARIO DECÍA OTRA COSA HASTA EL 2026-08-25, Y CONVIENE SABER CUÁL
//
// Decía: «es el ÚNICO canal de alerta que tiene este producto… aquí no hay nada
// a lo que empujar una notificación —ni correo, ni Telegram, ni un sistema de
// monitorización—, así que el canal es el diario». Era verdad y dejó de serlo
// con ADR-0073: ahora un cambio de veredicto también SALE del nodo.
//
// Se reescribe en vez de dejarlo envejecer, porque un comentario que afirma una
// carencia que ya no existe es exactamente la clase de mentira silenciosa que
// este proyecto persigue en su propio código.
//
// El charter §8 sigue pidiendo alertas «sobre síntomas observables por el
// usuario» y «accionables», y eso no cambia: el diario y /estado siguen siendo
// la constancia local, y ahora además hay un aviso que llega al responsable sin
// que tenga que ir a mirar.
//
// Se apoya en la MISMA función evaluar() que la pantalla. Si algún día la
// alerta y la pantalla discreparan, sería un defecto de este proyecto, no una
// diferencia de criterio: no hay dos criterios.
func (s *Servidor) vigilar(ctx context.Context) {
	s.anunciar(evaluar(sistema.Leer(ctx, s.volumen), s.instantaneaCompleta()))
}

// anunciar emite SOLO LOS CAMBIOS de veredicto.
//
// Repetir la misma alerta cada cinco minutos tiene dos costes, y ninguno es
// teórico:
//
//  1. 288 líneas idénticas al día no informan de nada; el aviso deja de leerse
//     justo cuando aparece uno nuevo. Es la ceguera al banner que D-16 ya
//     razonó en otro contexto.
//  2. Cada línea se escribe en el medio de arranque, que por P9 es CONSUMIBLE.
//     Este proyecto ya gastó ciclos de escritura una vez por dejar la traza de
//     Samba subida (rector v1.6.0). No se repite.
//
// El mapa lo toca únicamente la goroutine de Mantener, que es una sola: NO es
// estado compartido y por eso no lleva cerrojo. Si alguna vez se llama a esto
// desde otro sitio, hará falta uno.
func (s *Servidor) anunciar(indicadores []indicador) {
	for _, ind := range indicadores {
		anterior, visto := s.veredictosPrevios[ind.Nombre]
		if visto && anterior == ind.Veredicto {
			continue
		}
		s.veredictosPrevios[ind.Nombre] = ind.Veredicto

		switch ind.Veredicto {
		case vFallo:
			// Nivel Error incluso en la primera pasada: un fallo al arrancar es
			// exactamente lo que hay que ver.
			s.reg.Error("ALERTA", "indicador", ind.Nombre,
				"valor", ind.Valor, "accion", ind.Accion)
			s.AvisarAveria(aviso.Averia{
				Clave: ind.Clave, Nombre: ind.Nombre, Valor: ind.Valor,
				Accion: ind.Accion, Grave: true,
			}, time.Now())
		case vAtencion:
			s.reg.Warn("atención", "indicador", ind.Nombre,
				"valor", ind.Valor, "accion", ind.Accion)
			s.AvisarAveria(aviso.Averia{
				Clave: ind.Clave, Nombre: ind.Nombre, Valor: ind.Valor,
				Accion: ind.Accion,
			}, time.Now())
		case vDesconocido:
			// En la primera pasada casi todo está sin medir —los SLI no tienen
			// muestras y el nodo puede no publicar la limitación—. Eso no es
			// una novedad que anunciar; degradarse a «no se sabe» después, sí.
			if visto {
				s.reg.Warn("indicador sin medida", "indicador", ind.Nombre, "valor", ind.Valor)
			}
		default:
			// Tampoco se anuncia que todo va bien al arrancar: solo la
			// recuperación, que es la que cierra una alerta previa.
			if visto {
				s.reg.Info("indicador recuperado", "indicador", ind.Nombre, "valor", ind.Valor)
			}
		}
	}
}

// expirarParciales borra del disco lo que lleva demasiado tiempo parado.
//
// ADR-0029, y sus reglas se cumplen al pie de la letra:
//   - por inactividad, nunca por antigüedad
//   - NUNCA en silencio: cada borrado deja su registro con qué era y cuánto
//   - jamás toca una subida que esté viva en memoria
func (s *Servidor) expirarParciales(ctx context.Context, a almacenDeParciales) {
	ps, err := a.Reanudables(ctx)
	if err != nil {
		s.reg.Warn("no se pudieron revisar los parciales", "error", err)
		return
	}

	var vivos, bytesVivos int64
	limite := time.Now().Add(-inactividadParaExpirar)

	for _, p := range ps {
		// existe() y NO buscar(): buscar refresca el uso, y al inspeccionar
		// cada parcial rejuvenecía las entradas, impidiendo el desalojo para
		// siempre. El propio control que protege lo vivo mataba la limpieza.
		if s.subidas.existe(p.ID) {
			vivos++
			bytesVivos += p.Escrito
			continue
		}
		if p.Modificado.After(limite) {
			vivos++
			bytesVivos += p.Escrito
			continue
		}
		// Se registra ANTES de borrar: si el borrado falla, al menos consta
		// la intención. Y si algún día se borró algo que hacía falta,
		// constará qué era (ADR-0029).
		s.reg.Warn("parcial expirado por inactividad",
			"id", p.ID,
			"ruta", p.Ruta.Rel(),
			"bytes", p.Escrito,
			"inactivo_horas", int(time.Since(p.Modificado).Hours()),
		)
		if err := a.BorrarParcial(ctx, p.ID); err != nil {
			s.reg.Error("no se pudo borrar el parcial expirado", "id", p.ID, "error", err)
			continue
		}
		s.contadores.subidasExpiradas.Add(1)
	}

	// Métrica que pedía ADR-0029: el tamaño acumulado es el síntoma
	// observable de que algo se está amontonando (charter §8, P7).
	if vivos > 0 {
		s.reg.Info("parciales en espera", "cuantos", vivos, "bytes", bytesVivos)
	}
}
