# Actualización 2026-12-16 — Dos carriles, flujo continuo y coordinador Python por escenarios

## Motivación

En la revisión del comportamiento de la maqueta virtual se detectaron tres limitaciones:

1. **Paso en bloques durante luz verde:** cuando en una cola había vehículos que querían doblar, la reserva exclusiva global obligaba a vaciar todo el cruce (`36 × 36 m`) y bloqueaba al resto de la fila y al sentido contrario hasta 30 m después del centro.
2. **Solo un carril activo por sentido:** aunque el asfalto ya tenía dos carriles de 3,5 m demarcados, toda la circulación usaba únicamente el carril interior (`1,75 m`).
3. **Coordinador Python limitado a ejes y rango corto de sensores:** el sensor cubría 55 m (dejando invisibles los vehículos al fondo de una cola larga) y Python solo sugería prioridad por eje (`NS`/`EW`), sin contemplar escenarios por acceso individual ni despacho rápido de vehículos aislados frente a un taco grande.

---

## Cambios implementados

### 1. Dos carriles activos por sentido y disciplina de giros
- **`scripts/road_profile.gd` y `scripts/traffic_math.gd`:**
  - Se habilitaron los dos carriles de `3,5 m` por sentido (`LANE_COUNT = 2`):
    - **Carril izquierdo (`lane = 0`, offset `1,75 m`):** para vehículos que siguen **recto** o **viran a la izquierda**.
    - **Carril derecho (`lane = 1`, offset `5,25 m`):** para vehículos que siguen **recto** o **doblan a la derecha**.
  - Se ajustó la curvatura del giro a la derecha desde el carril exterior para que incluso el bus de `9,4 × 2,5 m` libre el bordillo sin invadir la acera.
- **`scripts/traffic_world.gd` y `scripts/network_world.gd`:**
  - Asignación automática de carril según giro y balanceo de vehículos rectos hacia el carril con menos carga.
  - Al transferir vehículos entre sectores, cada vehículo conserva su carril y solo selecciona giros compatibles con él.
  - La inserción manual de demanda desde el panel Demo reparte los vehículos en ambos carriles.
  - Los sensores amplían su alcance por defecto a `85 m` (`20 m` a `105 m` desde el centro), detectan **ambos carriles** y cuentan también los vehículos esperando giro a la izquierda (`left_turn_counts`).

### 2. Eliminación del paso en bloques (flujo en pelotón continuo)
- **`scripts/traffic_world.gd`:**
  - Se reemplazó la reserva global única por detección de conflicto real:
    - Los vehículos que van **recto** (ambos carriles) y los que **doblan a la derecha** (carril derecho) avanzan **todos juntos en pelotón** durante el verde, sin esperar a que el cruce quede vacío.
    - Los **giros a la izquierda** (carril izquierdo) ceden el paso únicamente al tráfico opuesto que se aproxima o cruza y a otro giro izquierdo activo, sin bloquear al carril derecho.
  - `_exit_blocked()` verifica únicamente el carril de salida correspondiente y solo detiene el ingreso si hay cola lenta/detenida (`speed < 3,5 m/s`), evitando frenazos innecesarios detrás de vehículos que ya están saliendo en movimiento.

### 3. Coordinador Python consciente de escenarios y accesos individuales
- **`scripts/traffic_controller.gd`:**
  - `set_priority()` ahora admite tanto ejes (`"NS"`, `"EW"`) como accesos individuales (`"N"`, `"E"`, `"S"`, `"W"`).
  - En modo adaptativo, las fases dirigidas de un solo acceso usan un verde mínimo corto (`2,5 s`) para liberar el cruce apenas pasa la cola mínima y ceder de inmediato el verde al taco principal.
- **`tools/traffic_coordinator.py`:**
  - Recibe `left_turn_counts` además de `counts`, `queues`, `wait`, `bus_counts` y `downstream_queues`.
  - **Despacho rápido de acceso aislado:** cuando un acceso tiene `1–2` vehículos y otro concentra un taco grande (`>= 5` vehículos y al menos `3×` la cola corta, sin espera crítica en el taco), Python prioriza primero el acceso corto (`N`, `E`, `S` o `W`) para despacharlo en pocos segundos y luego dar verde sostenido al taco.
  - **Fase protegida de giro a la izquierda:** cuando ambos sentidos opuestos tienen demanda fuerte (`>= 3`) y un acceso acumula `>= 2` giros a la izquierda, Python otorga fase dirigida a ese acceso para despejar los giros sin bloqueo.
  - Conserva el balance por eje (`NS`/`EW`), prevención de hambre por espera máxima y prioridad de buses con límite de equidad.
- **`scripts/demo_view.gd`:**
  - Envía `left_turn_counts` a Python, acepta prioridades por acceso individual (`N`, `E`, `S`, `W`), consulta cada `1,5 s` simulados y dispara una evaluación inmediata al aplicar demanda manual.

### 4. Corrección del bandejón central norte y salto de carril (I-2 → I-5)
- **`scripts/traffic_world.gd` y `scripts/network_world.gd`:**
  - Anteriormente los vehículos del cruce norte (`I-2`, en `z = -210 m`) se transferían a `I-5` recién a `155 m` (`z = -55 m`), es decir, ya dentro del bandejón verde (`z = -105` a `-20 m`). Eso hacía que los autos del carril izquierdo cruzaran sobre el bandejón/árboles y que los del carril derecho se pasaran al izquierdo y luego pegaran un salto lateral de `3,5 m` al entrar al dominio de `I-5`.
  - Se agregó `transfer_limit` en `traffic_world.gd` y se configuró en `network_world.gd` a la frontera geométrica real entre cruces (`SPACING * 0.5 = 105 m`), punto exacto donde comienza y termina la transición suave del bulevar norte (`z = -105 m`). Así cada vehículo mantiene su carril sin invadir el bandejón ni saltar lateralmente.

### 5. Botones de modo horario: Hora punta, Modo normal y Modo nocturno
- **`scripts/network_world.gd`, `scripts/traffic_controller.gd`, `tools/traffic_coordinator.py` y `scripts/demo_view.gd`:**
  - **Hora punta (`rush_hour`):** carga congestión alta en los 4 accesos aprovechando ambos carriles (`16` vehículos inmediatos en I-5 y `80` en la red) y activa la coordinación adaptativa con Python.
  - **Modo normal (`normal`):** restablece la circulación equilibrada de día (`36` vehículos).
  - **Modo nocturno (`night`):** cambia el ambiente visual a iluminación nocturna, mantiene **todos los semáforos en rojo** mientras no hay vehículos y, conforme llegan 1 o 2 autos por acceso, otorga verde en estricto **orden de llegada (FIFO)** mediante registro de tiempo de llegada (`first_seen` / `wait`), volviendo a todo rojo apenas despejan el cruce.

### 6. Flota ampliada (civiles + emergencias con balizas) y prioridad ante incidentes
- **`scripts/fleet_catalog.gd` y `scripts/stl_fleet.gd`:**
  - Se amplió la flota de `3` a **`11` vehículos** con dimensiones reales y mallas 3D multicapa (visibles también en **Inspeccionar modelos**), con **ruedas cilíndricas redondas con llantas metálicas**, **parabrisas inclinados**, **espejos laterales** y **normales nítidas por cara** para igualar la definición de los modelos STL:
    - **Civiles adicionales:** Sedán / Taxi (`taxi`), Furgón (`van`), Camión con tolva (`truck`), Microbús / Van (`microbus`) y Moto de reparto con **conductor (chaqueta, brazos al manubrio, casco con visera)** y caja trasera (`moto`).
    - **Emergencias y rescate:** Ambulancia (`ambulance`), Carro de Bomberos con escalera (`firetruck`) y Patrulla de Policía (`police`), todos equipados con **balizas rojas/azules destellantes** animadas.
- **`scripts/traffic_world.gd`, `scripts/traffic_controller.gd`, `scripts/network_world.gd`, `tools/traffic_coordinator.py` y `scripts/demo_view.gd`:**
  - Los sensores detectan vehículos de emergencia (`emergency_counts`) y tanto el controlador de semáforos como el coordinador Python les dan **prioridad inmediata**: si otro acceso está en verde, corta de forma segura (amarillo + despeje) y entrega fase verde exclusiva al acceso de la unidad de rescate.
  - El botón **Incidente · detención de 12 s + rescate** ahora detiene un vehículo 12 s y despacha automáticamente una unidad de emergencia (Ambulancia / Policía / Bomberos) hacia el cruce con prioridad semafórica; además se añadieron botones directos **Despachar Ambulancia**, **Despachar Bomberos** y **Despachar Policía** en la pestaña **Demo**.

---

## Validación (2026-12-16)

- **Coordinador Python (`tests/test_traffic_coordinator.py`):** 13/13 pruebas aprobadas, incluyendo despacho rápido de auto aislado frente a taco opuesto (8 Oeste vs. 1 Este), frente a taco perpendicular (8 Oeste vs. 1 Norte) y fase protegida de giros a la izquierda.
- **Controlador (`tests/test_controller.gd`):** 60/60 comprobaciones aprobadas (incluye paridad con referencia JavaScript).
- **Tráfico unitario (`tests/test_world.gd`):** 26/26 pruebas aprobadas, incluyendo disciplina de dos carriles, detección multicarril y cruce completo de pelotón mixto sin solapamientos SAT en los tres modos (`fti`, `adaptive`, `fixed`).
- **Interfaz y coordinador en vivo (`tests/test_demo.gd`):** 30/30 pruebas aprobadas.
- **Red de 9 cruces (`tests/test_network.gd`):** 42/42 pruebas aprobadas en Godot 4.7.2 headless sin solapamientos ni verdes conflictivos.
