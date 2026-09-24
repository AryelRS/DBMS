# Agentes y skills del proyecto

Estos roles permiten delegar tareas concretas. No son procesos residentes ni una configuración global instalada.

| Rol | Responsabilidad | Entrega |
| --- | --- | --- |
| Coordinador | Priorizar fases, asignar archivos, integrar y hacer commits | Estado actualizado y entrega reproducible |
| Motor Android | Puente, controladores, transporte y almacenes | Contratos, seguridad y pruebas |
| Interfaz Flutter | Navegación, formularios, resultados y accesibilidad | Pantallas españolas móvil/tableta |
| Compatibilidad y notificaciones | Dependencias sin GMS y Pushwoosh/HMS | Configuración opcional y límites comprobados |
| Documentación y continuidad | Paridad, decisiones, procedencia y próximos pasos | Documentación fiel al código y evidencia |

Con agentes disponibles, delegar tareas independientes y reservar integración/commits para el coordinador. Cada tarea indica archivos, contrato y validación. Evitar ediciones simultáneas de configuración, puente o estado sin coordinación.

## Skills locales

Las skills viajan con el repositorio. Si una sesión no las descubre automáticamente, leer el `SKILL.md` correspondiente.

- [dbms-migrar-motor](../.agents/skills/dbms-migrar-motor/SKILL.md): adaptar motor/puente conservando secretos, controles de escritura y contratos.
- [dbms-validar-interfaz](../.agents/skills/dbms-validar-interfaz/SKILL.md): validar móvil/tableta, español, teclado y estados de interfaz.
- [dbms-continuidad](../.agents/skills/dbms-continuidad/SKILL.md): retomar y cerrar con evidencia y commits por etapas.

Cada agente informa cambios, pruebas y pendientes. No declarar completa una migración solo por archivos existentes o por pruebas que simulan el motor.
