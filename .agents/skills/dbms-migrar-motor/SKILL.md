---
name: dbms-migrar-motor
description: Adaptar el motor Android y el puente Flutter de DBMS conservando contratos, secretos y controles de escritura. Usar al portar operaciones, controladores, almacenamiento o transportes.
---

# Migrar el motor de DBMS

Lee `AGENTS.md`, `docs/ARQUITECTURA.md` y la fila afectada de `docs/PARIDAD.md`. Consulta el original en la ruta registrada en `docs/ESTADO.md`; no lo modifiques.

Identifica entrada, salida, errores, ciclo de vida, secretos y controles de escritura de cada operación. Mantén el puente fino y la red fuera del hilo de interfaz. Comprueba serialización de nulos, binarios y números que puedan perder precisión.

Conserva Keystore/AES-GCM y devuelve indicadores de credenciales, nunca secretos persistidos. Solo lectura y confirmación de producción se validan en Android para todas las escrituras. No permitir comandos Redis arbitrarios ni rutas etcd libres.

Para transacciones comprueba metadatos, claves primarias, parámetros y reversión completa. Para transportes conserva TLS, huellas SSH y liberación de recursos. Los controladores heredados tienen ajustes Android: revisarlos antes de sustituir dependencias.

Ejecuta pruebas de contrato/seguridad, pruebas nativas disponibles y compilación APK. Sin servidor/dispositivo, registra integración pendiente. Actualiza paridad según lo accesible en Flutter, no según clases copiadas.
