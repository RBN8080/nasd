package web

import (
	"context"
	"net"
	"path/filepath"
	"sync"
	"sync/atomic"
	"testing"
	"time"
)

func TestLectorSMBNilSafe(t *testing.T) {
	var l *lectorSMB
	if n, ok := l.reciente(); ok || n != 0 {
		t.Fatalf("receptor nil dio (%d, %v); se esperaba (0, false)", n, ok)
	}
}

func TestLectorSMBCacheaYNoBloquea(t *testing.T) {
	var llamadas atomic.Int32
	l := &lectorSMB{
		leer: func(context.Context) (int, bool) {
			llamadas.Add(1)
			return 4, true
		},
	}

	// Primera llamada dispara refresco asíncrono y vuelve al instante.
	l.reciente()

	plazo := time.Now().Add(2 * time.Second)
	for time.Now().Before(plazo) {
		if n, ok := l.reciente(); ok && n == 4 {
			break
		}
		time.Sleep(10 * time.Millisecond)
	}
	if n, ok := l.reciente(); !ok || n != 4 {
		t.Fatalf("tras refresco dio (%d, %v); se esperaba (4, true)", n, ok)
	}

	// Llamadas concurrentes dentro del TTL no relanzan consultas.
	var wg sync.WaitGroup
	for range 8 {
		wg.Add(1)
		go func() {
			defer wg.Done()
			l.reciente()
		}()
	}
	wg.Wait()
	if got := llamadas.Load(); got != 1 {
		t.Fatalf("se lanzaron %d consultas dentro del TTL; se esperaba 1", got)
	}
}

func TestLectorSMBConsultaSocketUnix(t *testing.T) {
	ruta := filepath.Join(t.TempDir(), "smb.sock")
	ln, err := net.Listen("unix", ruta)
	if err != nil {
		t.Skipf("socket Unix no disponible en este entorno: %v", err)
	}
	defer ln.Close()

	go func() {
		conn, err := ln.Accept()
		if err != nil {
			return
		}
		defer conn.Close()
		_, _ = conn.Write([]byte(`{"escrituras":2}` + "\n"))
	}()

	l := nuevoLectorSMB(ruta)
	n, ok := l.consultarSocket(context.Background())
	if !ok || n != 2 {
		t.Fatalf("consultarSocket dio (%d, %v); se esperaba (2, true)", n, ok)
	}
}
