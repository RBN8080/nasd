# Recuperación del equipo

Generado el **{{FECHA}}** para **{{EQUIPO}}**.

Esta semilla contiene inventarios y herramientas de recuperación; los datos
se recuperan desde los destinos declarados en `respaldo.jsonc`.

## Orden de restauración

1. Instalar Windows y los controladores del equipo.
2. Revisar y ejecutar `RESTAURAR.ps1`, incluido en la semilla.
3. Recuperar los datos desde el NAS o la copia fría y comprobar su integridad.
4. Restaurar las claves y credenciales desde su custodia separada.
5. Revisar las tareas de `tareas-programadas.csv` antes de registrarlas.

## Elementos excluidos

La configuración determina qué rutas no se copian. Reinstalar los programas
y regenerar las cachés desde sus fuentes. Las máquinas virtuales se recuperan
desde el destino configurado; pueden requerir credenciales guardadas aparte.

Revisar el inventario de rutas huérfanas: lo que no está declarado puede quedar
fuera del respaldo. Confirmar la recuperación mediante un ensayo completo.
