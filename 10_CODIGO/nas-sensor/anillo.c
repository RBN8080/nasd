// anillo -- el historial en memoria de nas-sensor. Va aparte de sensor.c para
// que el corpus lo pruebe con desinfectantes: aqui no hay nada de Linux.

#include "anillo.h"

static unsigned lugar(const struct anillo *a, unsigned i) {
  return (a->siguiente + CAPACIDAD - a->poblados + i) % CAPACIDAD;
}

const struct toque *antiguo(const struct anillo *a, unsigned i) {
  return &a->t[lugar(a, i)];
}

static void quitar(struct anillo *a, unsigned i) {
  for (; i + 1u < a->poblados; i++) {
    a->t[lugar(a, i)] = a->t[lugar(a, i + 1u)];
  }
  a->siguiente = lugar(a, a->poblados - 1u);
  a->poblados--;
}

void anotar_en(struct anillo *a, const struct toque *t, unsigned cuota) {
  // Del mas reciente al mas antiguo: en una inundacion los ultimos son todos
  // del mismo origen, asi que se para a los «cuota» pasos y mueve otros tantos.
  unsigned propios = 0;
  for (unsigned i = a->poblados; i-- > 0u;) {
    if (misma_red(antiguo(a, i)->origen, t->origen) && ++propios == cuota) {
      quitar(a, i);
      break;
    }
  }
  a->t[a->siguiente] = *t;
  a->siguiente = (a->siguiente + 1u) % CAPACIDAD;
  if (a->poblados < CAPACIDAD) {
    a->poblados++;
  }
}
