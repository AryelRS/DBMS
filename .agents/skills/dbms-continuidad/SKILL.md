---
name: dbms-continuidad
description: Retomar o cerrar una sesión de desarrollo de DBMS manteniendo fases, pendientes, evidencia y commits locales coherentes entre sesiones.
---

# Mantener continuidad

Lee `AGENTS.md`, `docs/ESTADO.md` y `docs/PARIDAD.md`; revisa Git y commits recientes. Contrasta documentos con código y pruebas antes de repetir trabajo.

Elige una tarea pendiente con cierre observable. Si delegas, asigna archivos sin solapamiento y un responsable de integración/commits. Conserva cambios ajenos; revisa todo archivo antes de incluirlo en un commit.

Actualiza estado con alcance real, pruebas/resultados, límites y siguiente acción reproducible. Distingue implementado, compilado, probado con simulación y validado en dispositivo/servidor. Evita porcentajes sin tareas definidas.

Agrupa commits por unidad revisable y escribe mensajes en español. El usuario pidió repositorio local; publicar, crear remoto o desplegar requiere una solicitud posterior.

Documenta bloqueos y entradas externas necesarias sin credenciales ni datos de producción. Registra decisiones y continuidad; Git conserva el detalle de líneas.
