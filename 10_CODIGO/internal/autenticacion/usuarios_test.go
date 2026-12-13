package autenticacion

import (
	"errors"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
)

// Iteraciones bajas: aquí se prueba la LÓGICA del registro, no el coste.
const iteracionesDePrueba = 1000

const claveDePrueba = "una-clave-de-catorce-o-mas"

func registroVacio(t *testing.T) *Registro {
	t.Helper()
	r, err := CargarRegistro(filepath.Join(t.TempDir(), "usuarios"), iteracionesDePrueba)
	if err != nil {
		t.Fatalf("CargarRegistro: %v", err)
	}
	return r
}

// LA PRUEBA MÁS IMPORTANTE DE ESTE ARCHIVO. El nombre se convierte en el
// nombre de una carpeta dentro del volumen, así que todo lo que aquí se cuele
// se cuela en el sistema de archivos.
func TestElNombreDeUsuarioNoPuedeSerUnaRuta(t *testing.T) {
	prohibidos := []string{
		".", "..", "../otro", "a/b", `a\b`, "/juan", "juan/",
		"", "a", strings.Repeat("x", 33),
		"Juan",     // mayúsculas: ext4 las distingue y «Juan» ≠ «juan»
		"1juan",    // empieza por dígito
		"-juan",    // empieza por guion: parecería una opción de línea de órdenes
		"juan.",    // el punto abre la puerta a «.» y «..»
		"ju an",    // espacio
		"juan\x00", // nulo: trunca la ruta en las llamadas al sistema
		"juan\n",   // salto: partiría el archivo del registro en dos líneas
		"juan:x",   // dos puntos: es el separador del archivo
		"juán",     // no ASCII: dos formas Unicode distintas se ven igual
		"ｊｕａｎ",     // ancho completo: se lee «juan» y no lo es
	}
	for _, n := range prohibidos {
		if err := NombreValido(n); err == nil {
			t.Errorf("se aceptó el nombre %q, que acabaría siendo una carpeta", n)
		}
	}

	for _, n := range []string{"juan", "ana-maria", "usuario_1", "ab", "x9"} {
		if err := NombreValido(n); err != nil {
			t.Errorf("se rechazó el nombre válido %q: %v", n, err)
		}
	}
}

func TestAltaBajaYVerificacion(t *testing.T) {
	r := registroVacio(t)

	if err := r.Alta("juan", claveDePrueba); err != nil {
		t.Fatalf("Alta: %v", err)
	}
	if !r.Verifica("juan", claveDePrueba) {
		t.Error("no verifica la contraseña que se acaba de fijar")
	}
	if r.Verifica("juan", "otra-cosa-larga-igual") {
		t.Error("verificó una contraseña incorrecta")
	}
	if r.Verifica("nadie", claveDePrueba) {
		t.Error("verificó a un usuario que no existe")
	}

	if err := r.Alta("juan", claveDePrueba); err == nil {
		t.Error("aceptó dos cuentas con el mismo nombre: serían dos personas en una carpeta")
	}
	if err := r.Baja("juan"); err != nil {
		t.Fatalf("Baja: %v", err)
	}
	if _, hay := r.Buscar("juan"); hay {
		t.Error("sigue existiendo tras la baja")
	}
}

// La contraseña NUNCA se guarda; solo su derivación. Si esto falla, el
// registro se convierte en una lista de contraseñas en claro.
func TestElArchivoNoContieneLaContrasena(t *testing.T) {
	ruta := filepath.Join(t.TempDir(), "usuarios")
	r, err := CargarRegistro(ruta, iteracionesDePrueba)
	if err != nil {
		t.Fatalf("CargarRegistro: %v", err)
	}
	if err := r.Alta("juan", claveDePrueba); err != nil {
		t.Fatalf("Alta: %v", err)
	}

	b, err := os.ReadFile(ruta)
	if err != nil {
		t.Fatalf("leer el registro: %v", err)
	}
	if strings.Contains(string(b), claveDePrueba) {
		t.Fatal("LA CONTRASEÑA ESTÁ EN CLARO EN EL ARCHIVO")
	}
	if !strings.Contains(string(b), "juan:pbkdf2-sha256$") {
		t.Errorf("no se guardó la línea derivada:\n%s", b)
	}
}

// El registro tiene que sobrevivir a un reinicio: se guarda y se relee.
func TestElRegistroSobreviveAUnaRecarga(t *testing.T) {
	ruta := filepath.Join(t.TempDir(), "usuarios")
	uno, err := CargarRegistro(ruta, iteracionesDePrueba)
	if err != nil {
		t.Fatalf("CargarRegistro: %v", err)
	}
	if err := uno.Alta("ana", claveDePrueba); err != nil {
		t.Fatalf("Alta: %v", err)
	}

	dos, err := CargarRegistro(ruta, iteracionesDePrueba)
	if err != nil {
		t.Fatalf("recargar: %v", err)
	}
	if !dos.Verifica("ana", claveDePrueba) {
		t.Error("la cuenta no sobrevivió a la recarga")
	}
}

// Un archivo editado a mano es como se arregla esto cuando algo va mal, así
// que un nombre inválido metido ahí NO puede colarse hasta el sistema de
// archivos: se rechaza al cargar, ruidosamente (P5).
func TestUnRegistroConUnNombreInvalidoNoSeCarga(t *testing.T) {
	ruta := filepath.Join(t.TempDir(), "usuarios")
	linea, err := Derivar(claveDePrueba, iteracionesDePrueba)
	if err != nil {
		t.Fatalf("Derivar: %v", err)
	}
	if err := os.WriteFile(ruta, []byte("../fuera:"+linea+"\n"), 0o600); err != nil {
		t.Fatalf("escribir: %v", err)
	}

	if _, err := CargarRegistro(ruta, iteracionesDePrueba); err == nil {
		t.Fatal("cargó un registro con «../fuera» como nombre de usuario")
	}
}

// Que el archivo no exista es lo normal en un nodo recién instalado: no puede
// impedir arrancar, o no habría forma de crear al primer usuario.
func TestUnRegistroQueNoExisteNoEsUnError(t *testing.T) {
	r, err := CargarRegistro(filepath.Join(t.TempDir(), "no-existe"), iteracionesDePrueba)
	if err != nil {
		t.Fatalf("CargarRegistro sobre un archivo ausente: %v", err)
	}
	if r.Cuantos() != 0 {
		t.Errorf("registro ausente con %d cuentas", r.Cuantos())
	}
}

// Una cuenta no privilegiada exige al menos diez runas (ADR-0117):
// 9 fallan con ErrClaveCorta; 10 (incluyendo runas multibyte) pasan y verifican.
func TestUnaCuentaNuevaExigeDiezCaracteres(t *testing.T) {
	r := registroVacio(t)
	if err := r.Alta("juan", "nueve-car"); !errors.Is(err, ErrClaveCorta) {
		t.Errorf("con 9 runas: err = %v; se esperaba ErrClaveCorta", err)
	}
	if err := r.Alta("juan", "diez-cara!"); err != nil {
		t.Fatalf("con 10 runas falló Alta: %v", err)
	}
	if !r.Verifica("juan", "diez-cara!") {
		t.Error("no verifica la contraseña de 10 runas recién dada de alta")
	}
	if err := r.Alta("ana", "nueve-cañ"); !errors.Is(err, ErrClaveCorta) {
		t.Errorf("con 9 runas (10 bytes UTF-8): err = %v; se esperaba ErrClaveCorta", err)
	}
}

// El registro se guarda solo con permisos 0600: legible por el servicio y por
// nadie más. Un registro legible por todo el sistema es una lista de objetivos.
func TestElRegistroNoEsLegiblePorTerceros(t *testing.T) {
	// Se omite fuera de Unix, y no por comodidad: Windows no aplica los bits
	// POSIX —devuelve 0666 pase lo que pase— así que aquí la prueba no
	// mediría nada. El objetivo de despliegue es linux/arm64 (D-06), y ahí
	// sí corre. Es el mismo criterio que sincronizar_otros.go.
	if runtime.GOOS == "windows" {
		t.Skip("los permisos POSIX no se aplican en Windows; esta garantía se mide en el nodo")
	}
	ruta := filepath.Join(t.TempDir(), "usuarios")
	r, err := CargarRegistro(ruta, iteracionesDePrueba)
	if err != nil {
		t.Fatalf("CargarRegistro: %v", err)
	}
	if err := r.Alta("juan", claveDePrueba); err != nil {
		t.Fatalf("Alta: %v", err)
	}
	fi, err := os.Stat(ruta)
	if err != nil {
		t.Fatalf("stat: %v", err)
	}
	if modo := fi.Mode().Perm(); modo&0o077 != 0 {
		t.Errorf("el registro tiene permisos %o: lo pueden leer otros", modo)
	}
}

// El nombre del superusuario no puede ser también el de una cuenta.
//
// Si lo fuera, esa cuenta sería un fantasma: existiría en el registro, tendría
// carpeta creada, y NO PODRÍA ENTRAR NUNCA, porque el acceso resuelve ese
// nombre contra la credencial del superusuario antes de mirar aquí. Se rechaza
// al darla de alta Y al leer el archivo, porque el archivo se edita a mano
// cuando algo va mal.
func TestNingunaCuentaPuedeLlamarseComoElSuperusuario(t *testing.T) {
	r := registroVacio(t)
	if err := r.Alta(NombreSuperusuario, claveDePrueba); err == nil {
		t.Fatalf("se dio de alta una cuenta llamada %q", NombreSuperusuario)
	}

	// Y colado a mano en el archivo, tampoco: el registro no carga.
	ruta := filepath.Join(t.TempDir(), "usuarios")
	linea, err := Derivar(claveDePrueba, iteracionesDePrueba)
	if err != nil {
		t.Fatalf("Derivar: %v", err)
	}
	if err := os.WriteFile(ruta, []byte(NombreSuperusuario+":"+linea+"\n"), 0o600); err != nil {
		t.Fatalf("escribir el registro a mano: %v", err)
	}
	if _, err := CargarRegistro(ruta, iteracionesDePrueba); err == nil {
		t.Errorf("se cargó un registro con una cuenta llamada %q", NombreSuperusuario)
	}
}

// REGRESIÓN DEL DEFECTO ENCONTRADO EN USO REAL EL 2026-08-06.
//
// El responsable dio de alta a un usuario con «nasd --crear-usuario», la orden
// dijo «Cuenta creada», y al intentar entrar el servicio respondió que ese
// usuario no existía. Los dos tenían razón: el alta la hace OTRO PROCESO, y el
// servicio conservaba en memoria la copia que leyó al arrancar.
//
// Se simula exactamente eso: dos Registro sobre el MISMO archivo. Uno es la
// orden de terminal; el otro, el servicio que lleva rato en marcha.
func TestElServicioSeEnteraDeUnAltaHechaPorLaTerminal(t *testing.T) {
	ruta := filepath.Join(t.TempDir(), "usuarios")

	servicio, err := CargarRegistro(ruta, iteracionesDePrueba)
	if err != nil {
		t.Fatalf("CargarRegistro (servicio): %v", err)
	}
	terminal, err := CargarRegistro(ruta, iteracionesDePrueba)
	if err != nil {
		t.Fatalf("CargarRegistro (terminal): %v", err)
	}

	if err := terminal.Alta("juan", claveDePrueba); err != nil {
		t.Fatalf("Alta: %v", err)
	}

	// ASÍ ERA EL DEFECTO: sin releer, el servicio no lo ve.
	if servicio.Verifica("juan", claveDePrueba) {
		t.Fatal("la prueba no vale: el servicio ya lo veía sin releer")
	}

	if err := servicio.Refrescar(); err != nil {
		t.Fatalf("Refrescar: %v", err)
	}
	if !servicio.Verifica("juan", claveDePrueba) {
		t.Error("tras releer, el servicio SIGUE sin ver la cuenta recién creada")
	}

	// Y la baja también viaja en el mismo sentido.
	if err := terminal.Baja("juan"); err != nil {
		t.Fatalf("Baja: %v", err)
	}
	if err := servicio.Refrescar(); err != nil {
		t.Fatalf("Refrescar tras la baja: %v", err)
	}
	if servicio.Verifica("juan", claveDePrueba) {
		t.Error("tras releer, el servicio sigue dejando entrar a una cuenta dada de baja")
	}
}

// Un archivo roto NO puede dejar fuera a quien ya estaba dado de alta: se
// devuelve el error —para que quien llame lo registre— y se conserva en
// memoria lo último que sí se pudo leer.
func TestUnRegistroRotoNoBorraLoQueYaFuncionaba(t *testing.T) {
	ruta := filepath.Join(t.TempDir(), "usuarios")
	r, err := CargarRegistro(ruta, iteracionesDePrueba)
	if err != nil {
		t.Fatalf("CargarRegistro: %v", err)
	}
	if err := r.Alta("juan", claveDePrueba); err != nil {
		t.Fatalf("Alta: %v", err)
	}
	if err := os.WriteFile(ruta, []byte("esto no lleva separador\n"), 0o600); err != nil {
		t.Fatalf("estropear el registro: %v", err)
	}
	if err := r.Refrescar(); err == nil {
		t.Error("un registro roto se leyó como si nada")
	}
	if !r.Verifica("juan", claveDePrueba) {
		t.Error("un archivo roto dejó fuera a una cuenta que ya funcionaba")
	}
}
