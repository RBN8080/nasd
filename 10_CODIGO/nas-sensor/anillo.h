#ifndef ANILLO_H
#define ANILLO_H

#include "analisis.h"

#define CAPACIDAD 2000u  // toques que caben EN CADA ANILLO, el tope de los de Go

struct anillo {
  struct toque t[CAPACIDAD];
  unsigned siguiente;
  unsigned poblados;
};

// El i-esimo toque de un anillo, del mas antiguo (0) al mas reciente.
const struct toque *antiguo(const struct anillo *a, unsigned i);

// anotar_en guarda un toque. Si su red (misma_red) ya ocupa «cuota» sitios, el
// que sale es el mas antiguo de ESA red; si no, y el anillo esta lleno, el mas
// antiguo de todos. Con cuota = CAPACIDAD no hay reparto (ADR-0124).
void anotar_en(struct anillo *a, const struct toque *t, unsigned cuota);

#endif
