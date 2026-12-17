module nasd

// Mínimo para compilar: con GOTOOLCHAIN=auto, un Go más viejo se cambia solo
// a este. 1.27.5 incorpora los parches de seguridad hasta diciembre de 2026
// (net/http, encoding/json, mime/multipart, crypto/tls, crypto/x509) y activa
// los valores seguros por omisión de GODEBUG de Go 1.26 y 1.27.
go 1.27.5

// Sin dependencias externas — ADR-0013 (P8) y ADR-0017.
// Si algún día aparece una, exige justificación en un ADR.
