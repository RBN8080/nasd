#include "../anillo.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define PAQUETE_MAX 256u
#define LINEA_MAX 128u

static void escribir(const struct toque *t) {
  printf("toque momento=%lld origen=%s puerto=%u tipo=%s\n",
         (long long)t->momento, t->origen, (unsigned)t->puerto,
         t->tipo == TIPO_PING ? "ping" : "syn");
}

// Con cuota, las lineas pasan antes por un anillo y se escribe lo que queda.
static int historial(const char *ruta, unsigned cuota) {
  static struct anillo a;
  FILE *f = fopen(ruta, "r");
  if (f == NULL) {
    fprintf(stderr, "arnes: no se pudo abrir %s\n", ruta);
    return 2;
  }
  char linea[LINEA_MAX];
  unsigned long long total = 0;
  unsigned leidos = 0;
  while (fgets(linea, sizeof(linea), f) != NULL) {
    if (linea[0] == '#') {
      leer_total(linea, &total);
      continue;
    }
    struct toque t;
    if (leer_toque(linea, &t)) {
      if (cuota > 0u) {
        anotar_en(&a, &t, cuota);
      } else {
        escribir(&t);
      }
      leidos++;
    }
  }
  fclose(f);
  for (unsigned i = 0; i < a.poblados; i++) {
    escribir(antiguo(&a, i));
  }
  printf("total=%llu leidos=%u\n", total, leidos);
  return 0;
}

int main(int argc, char **argv) {
  if (argc == 3 && strcmp(argv[1], "--historial") == 0) {
    return historial(argv[2], 0u);
  }
  if (argc == 4 && strcmp(argv[1], "--anillo") == 0) {
    return historial(argv[3], (unsigned)strtoul(argv[2], NULL, 10));
  }
  if (argc == 4 && strcmp(argv[1], "--red") == 0) {
    printf("%s\n", misma_red(argv[2], argv[3]) ? "misma" : "distinta");
    return 0;
  }
  if (argc == 4 && strcmp(argv[1], "--misma") == 0) {
    printf("%s\n", misma_direccion(argv[2], argv[3]) ? "misma" : "distinta");
    return 0;
  }
  if (argc == 3 && strcmp(argv[1], "--privada") == 0) {
    printf("%s\n", direccion_privada(argv[2]) ? "privada" : "de-fuera");
    return 0;
  }
  if (argc != 3) {
    fprintf(stderr, "uso: arnes <archivo-con-un-paquete> <4|6>\n");
    fprintf(stderr, "     arnes --historial <archivo-de-historial>\n");
    fprintf(stderr, "     arnes --anillo <cuota> <archivo-de-historial>\n");
    return 2;
  }
  uint16_t familia;
  if (strcmp(argv[2], "4") == 0) {
    familia = FAMILIA_IPV4;
  } else if (strcmp(argv[2], "6") == 0) {
    familia = FAMILIA_IPV6;
  } else {
    fprintf(stderr, "arnes: la familia debe ser 4 o 6\n");
    return 2;
  }

  FILE *f = fopen(argv[1], "rb");
  if (f == NULL) {
    fprintf(stderr, "arnes: no se pudo abrir %s\n", argv[1]);
    return 2;
  }
  unsigned char buf[PAQUETE_MAX];
  size_t n = fread(buf, 1, sizeof(buf), f);
  fclose(f);

  struct toque t;
  if (!analizar_paquete(buf, n, familia, &t)) {
    printf("no-es-un-toque\n");
    return 1;
  }
  printf("origen=%s puerto=%u tipo=%s\n", t.origen, (unsigned)t.puerto,
         t.tipo == TIPO_PING ? "ping" : "syn");
  return 0;
}
