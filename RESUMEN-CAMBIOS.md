# Resumen de cambios

## Calle de referencia y demo del semáforo inteligente

La actualización reconstruye el cruce central tomando como base `calle/Cruce_Calles.png` y ajusta la circulación a esa geometría. La implementación está en el commit [`40c8239`](https://github.com/nicolasromerou/GodotProyecto/commit/40c8239c21df24e95687f50a76d98408089f864d).

### Diseño y entorno

- Avenida norte dividida, mediana ajardinada con sendero y árboles.
- Aceras elevadas, bordillos curvos, pasos de cebra, doble amarilla y separación de carriles.
- Edificios bajos con fachadas y cubiertas, jardines, estacionamientos, bancos y farolas.
- Nueva cámara inicial sobre I-5, edificios sólidos y diagnóstico oculto al arrancar.
- F1 alterna el panel; F2 permite presentar el diseño sin interfaz.

### Circulación y semáforos

- Rutas, giros, sensores y líneas de detención alineados con la nueva calle.
- Comprobación del bus de 9,4 × 2,5 m contra el asfalto, la mediana y los bordillos.
- Corrección de un bloqueo al confundir vehículos del sentido contrario con líderes del carril. Se conservan las reservas y las comprobaciones de separación.
- Se mantienen nueve cruces conectados, los modos FTI/adaptativo/fijo, respaldo por pérdida de sensores y prioridad V2I temporal.
- La vista compacta conserva I-5 y extiende sus cuatro brazos para mostrar la salida de los vehículos; el resto de la red sigue simulándose sin geometría 3D.
- El modo adaptativo espera en rojo cuando no hay demanda y selecciona el eje con colas, espera y vehículos detectados al llegar tráfico.
- El coordinador Python da prioridad temporal a los accesos con buses y permite que una espera prolongada atienda otra cola para evitar hambre.
- El verde adaptativo no se interrumpe por el cambio de prioridad mientras haya vehículos en el eje activo; cambia cuando ese flujo se despeja, o si la espera rival alcanza 65 s. Sin demanda rival, no abandona el eje activo por un máximo de tiempo.
- Los cuatro accesos visibles indican Norte, Este, Sur y Oeste.
- Continúan los escenarios de demanda, incidentes con recuperación, comparación de algoritmos, telemetría y exportación CSV/JSON.
- La flota circulante mantiene SUV, pickup y bus; sus dimensiones visuales coinciden con las del tráfico.

### Validación

La validación descrita a continuación corresponde al commit base enlazado arriba. Para la actualización actual, las 10 pruebas unitarias del coordinador Python pasan; la suite GDScript no se pudo ejecutar porque no hay un ejecutable Godot disponible en el entorno. La prueba de referencia excluye intencionalmente la antigua traza adaptativa que daba verde sin demanda.

- 36 comprobaciones del controlador, incluidos 14.400 estados comparados con JavaScript.
- 20 pruebas de tráfico unitario y 31 de red, incluidas continuidad, hora punta y progreso sostenido.
- 21 pruebas de interfaz, 13 de perfil vial y 14 de la escena de referencia.
- Pruebas de flota y 11 pruebas del ejecutor/protocolo MCP, con integración de las siete suites en Godot real.
- Capturas del renderizador revisadas visualmente.

### Ejecutar y alcance

Importa `project.godot` en **Godot 4.7.2** y pulsa **F5**. La reconstrucción adapta las dimensiones del plano a la demo; los edificios y las parcelas no son un levantamiento exacto. Hay dos carriles activos por sentido (izquierdo: recto o giro izquierda; derecho: recto o giro derecha), flujo continuo en pelotón y coordinación Python por escenarios y accesos individuales. La conducción manual, la animación de peatones, los cambios de carril dinámicos y las ruedas independientes siguen pendientes.

Detalles, capturas e historial: [actualización 2026-12-16](ACTUALIZACION-2026-12-16.md), [calle reconstruida](CALLE-DESDE-REFERENCIA.md) y [guía de la demo](DEMO-INTELIGENTE.md).
