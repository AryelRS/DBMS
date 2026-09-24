---
name: dbms-validar-interfaz
description: Implementar o revisar pantallas Flutter de DBMS en español para móvil y tableta, validando navegación, teclado, resultados extensos y accesibilidad.
---

# Validar interfaz de DBMS

Consulta `docs/PARIDAD.md` para no presentar funciones pendientes como disponibles. Decide composición por ancho disponible, no por modelo del dispositivo.

Comprueba ancho compacto (por ejemplo 360 píxeles lógicos), intermedio y amplio (por ejemplo 1024), incluyendo orientación horizontal. En formularios, abre teclado y verifica acceso a errores, guardar y cancelar. En resultados, prueba nombres largos, celdas vacías y muchas columnas; contiene desplazamiento en el área de datos.

Verifica español en etiquetas, errores, carga y estados vacíos. Prueba retorno, foco, semántica y texto ampliado. Identifica claramente las acciones pendientes; evita botones que aparenten ejecutarlas.

Añade pruebas de widgets si comprueban comportamiento relevante, como navegación o desbordamiento a distintos tamaños. Los dobles del puente no validan conectividad real. Ejecuta análisis y pruebas afectadas; registra tamaño, escenario y resultado en `docs/ESTADO.md`.
