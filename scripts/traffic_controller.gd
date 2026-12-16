class_name FTITrafficController
extends RefCounted
## Port of the simulator's deterministic controller. No rendering, serial or camera dependency.
## Approach order: C1=N, C2=E, C3=S, C4=W. Speeds/times use metres and seconds.

const APPROACHES := ["N", "E", "S", "W"]
const GROUPS := {"NS": ["N", "S"], "EW": ["E", "W"]}
const PRIORITY_TARGETS := {
	"NS": ["N", "S"],
	"EW": ["E", "W"],
	"N": ["N"],
	"E": ["E"],
	"S": ["S"],
	"W": ["W"],
}
const WAIT_PRIORITY_SELECTION_SECONDS: float = 25.0
const FAIRNESS_WAIT_LIMIT_SECONDS: float = 65.0

var mode: String = "fti"
var running_mode: String = "fti"
var stage: String = "ALL_RED"
var active: Array = []
var elapsed: float = 0.0
var counts: Array = [0.0, 0.0, 0.0, 0.0]
var queues: Array = [0.0, 0.0, 0.0, 0.0]
var bus_counts: Array = [0.0, 0.0, 0.0, 0.0]
var left_turn_counts: Array = [0.0, 0.0, 0.0, 0.0]
var emergency_counts: Array = [0.0, 0.0, 0.0, 0.0]
var sensor_age: float = 0.0
var cursor: int = 3
var last_axis: String = "EW"
var wait: Array = [0.0, 0.0, 0.0, 0.0]
## Empty string means no priority. Otherwise use NS or EW.
var priority: String = ""
## Access or axis that must receive the next phase after the fairness limit is reached.
var fairness_target: String = ""
var pedestrian_pending: bool = false
var night_mode: bool = false
var arrival_clock: float = 0.0
var first_seen: Array = [-1.0, -1.0, -1.0, -1.0]
var clearance: float = 1.0
var fallback: bool = false
var reason: String = "Esperando demanda"
## Motivo del último corte de verde, con los códigos del contrato de ingesta (RF3):
## sin_demanda, verde_maximo, balance_colas, prioridad, tiempo_fijo o cambio_modo.
## Se fija al pasar a amarillo. No entra en snapshot() para conservar la paridad
## con el controlador JavaScript original.
var cut_reason: String = ""

func _init(selected_mode: String = "fti") -> void:
	mode = selected_mode
	running_mode = selected_mode

## Pide prioridad para un eje ("NS", "EW") o acceso puntual ("N", "E", "S", "W")
## desde V2I o el coordinador Python. No toca las luces directamente: step() aplica
## la transición segura por amarillo y todo rojo.
func set_priority(axis: String) -> bool:
	if not PRIORITY_TARGETS.has(axis) and axis != "": return false
	priority = axis
	return true

func sense(new_counts: Array, new_queues: Variant = null, new_bus_counts: Variant = null, new_left_turn_counts: Variant = null, new_emergency_counts: Variant = null) -> void:
	counts = _sanitize_readings(new_counts)
	queues = _sanitize_readings(new_counts if new_queues == null else new_queues)
	bus_counts = _sanitize_readings([0, 0, 0, 0] if new_bus_counts == null else new_bus_counts)
	left_turn_counts = _sanitize_readings([0, 0, 0, 0] if new_left_turn_counts == null else new_left_turn_counts)
	emergency_counts = _sanitize_readings([0, 0, 0, 0] if new_emergency_counts == null else new_emergency_counts)
	sensor_age = 0.0

func _emergency_approach() -> int:
	var best_idx: int = -1
	var best_wait: float = -1.0
	for i in range(4):
		if float(emergency_counts[i]) > 0.0 and float(counts[i]) > 0.0:
			if float(wait[i]) > best_wait:
				best_wait = float(wait[i])
				best_idx = i
	return best_idx

func _sanitize_readings(values: Array) -> Array:
	var result: Array = [0.0, 0.0, 0.0, 0.0]
	for i in range(mini(4, values.size())):
		var number: float = float(values[i]) if values[i] != null else 0.0
		result[i] = maxf(0.0, number) if is_finite(number) else 0.0
	return result

func light(approach: String) -> String:
	return stage if active.has(approach) else "RED"

func yellow_duration() -> float:
	return 2.0 if running_mode == "fti" else 2.5

func green_duration() -> float:
	return 5.0 if running_mode == "fti" else (11.0 if running_mode == "fixed" else FAIRNESS_WAIT_LIMIT_SECONDS)

func pedestrian_duration() -> float:
	return 6.0

func request_pedestrian() -> bool:
	if pedestrian_pending or stage == "WALK":
		return false
	pedestrian_pending = true
	reason = "Solicitud peatonal en espera de despeje seguro"
	return true

func step(dt: float, occupied: bool = false) -> void:
	sensor_age += dt
	elapsed += dt
	arrival_clock += dt
	fallback = sensor_age >= 5.0
	var requested: String = "fixed" if fallback else mode
	for i in range(4):
		var has_waiting: bool = counts[i] > 0.0 and light(APPROACHES[i]) != "GREEN"
		wait[i] = wait[i] + dt if has_waiting else 0.0
		if has_waiting:
			if float(first_seen[i]) < 0.0:
				first_seen[i] = arrival_clock
		else:
			first_seen[i] = -1.0
	if stage == "WALK":
		if elapsed >= pedestrian_duration():
			stage = "ALL_RED"
			elapsed = 0.0
			reason = "Fin de cruce peatonal: intervalo de despeje"
		return
	# Algorithm changes and sensor loss must finish yellow and clearance first.
	if requested != running_mode and stage == "GREEN":
		stage = "YELLOW"
		elapsed = 0.0
		reason = "Transición de modo"
		cut_reason = "cambio_modo"
	if stage == "YELLOW":
		if elapsed >= yellow_duration():
			stage = "ALL_RED"
			elapsed = 0.0
			active = []
		return
	if stage == "ALL_RED":
		if elapsed < clearance or occupied:
			reason = "Despejando vehículos dentro del cruce" if occupied else "Intervalo de despeje"
			return
		if requested != running_mode:
			fairness_target = ""
		running_mode = requested
		if pedestrian_pending:
			pedestrian_pending = false
			active = []
			stage = "WALK"
			elapsed = 0.0
			reason = "Cruce peatonal protegido"
			return
		var emergency_idx: int = _emergency_approach() if requested != "fixed" else -1
		if emergency_idx >= 0:
			var emergency_approach: String = APPROACHES[emergency_idx]
			cursor = emergency_idx
			active = [emergency_approach]
			last_axis = "NS" if emergency_idx % 2 == 0 else "EW"
			stage = "GREEN"
			elapsed = 0.0
			reason = "Prioridad de emergencia (%s)" % emergency_approach
			return
		if requested == "fti":
			var fairness_index: int = APPROACHES.find(fairness_target)
			if fairness_index >= 0 and counts[fairness_index] > 0.0:
				cursor = fairness_index
				active = [fairness_target]
				fairness_target = ""
				stage = "GREEN"
				elapsed = 0.0
				reason = "Equidad: atendiendo el acceso con mayor espera"
				return
			fairness_target = ""
			for offset in range(1, 5):
				var idx: int = (cursor + offset) % 4
				if counts[idx] > 0.0:
					cursor = idx
					active = [APPROACHES[idx]]
					stage = "GREEN"
					elapsed = 0.0
					reason = "Demanda C%d: turno de 5 s" % (idx + 1)
					return
			reason = "Sin demanda: los cuatro accesos en rojo"
			return
		if requested == "adaptive":
			var no_demand: bool = true
			for count in counts:
				if float(count) > 0.0:
					no_demand = false
					break
			if no_demand:
				reason = "Modo nocturno: todo rojo esperando vehículos" if night_mode else "Sin demanda: los cuatro accesos en rojo"
				return
			if night_mode:
				var earliest_idx: int = -1
				var earliest_time: float = INF
				for i in range(4):
					if float(counts[i]) > 0.0:
						var seen_at: float = float(first_seen[i]) if float(first_seen[i]) >= 0.0 else arrival_clock
						if seen_at < earliest_time:
							earliest_time = seen_at
							earliest_idx = i
				if earliest_idx >= 0:
					var night_approach: String = APPROACHES[earliest_idx]
					active = [night_approach]
					last_axis = "NS" if earliest_idx % 2 == 0 else "EW"
					stage = "GREEN"
					elapsed = 0.0
					reason = "Modo nocturno: prioridad por llegada (%s)" % night_approach
					return
		var axis: String = "EW" if last_axis == "NS" else "NS"
		var selected_target: String = axis
		var fairness_turn: bool = false
		if requested == "adaptive":
			var ns: float = queues[0] + queues[2]
			var ew: float = queues[1] + queues[3]
			var ns_wait: float = wait[0] + wait[2]
			var ew_wait: float = wait[1] + wait[3]
			var ns_counts: float = counts[0] + counts[2]
			var ew_counts: float = counts[1] + counts[3]
			if GROUPS.has(fairness_target) and _axis_has_demand(fairness_target):
				axis = fairness_target
				selected_target = fairness_target
				fairness_turn = true
				fairness_target = ""
			else:
				fairness_target = ""
			if not fairness_turn:
				if _priority_has_demand():
					selected_target = priority
					axis = "NS" if priority in ["NS", "N", "S"] else "EW"
				elif ns_wait > WAIT_PRIORITY_SELECTION_SECONDS or ew_wait > WAIT_PRIORITY_SELECTION_SECONDS:
					axis = "NS" if ns_wait > ew_wait else "EW"
					selected_target = axis
				elif ns > ew:
					axis = "NS"
					selected_target = axis
				elif ew > ns:
					axis = "EW"
					selected_target = axis
				elif ns_counts > ew_counts:
					axis = "NS"
					selected_target = axis
				elif ew_counts > ns_counts:
					axis = "EW"
					selected_target = axis
				else:
					selected_target = axis
		active = PRIORITY_TARGETS[selected_target].duplicate()
		last_axis = axis
		stage = "GREEN"
		elapsed = 0.0
		if fairness_turn:
			reason = "Equidad: atendiendo el eje con mayor espera"
		elif fallback:
			reason = "Respaldo fijo por pérdida de sensores"
		elif requested == "fixed":
			reason = "Alternancia fija de 11 s"
		elif priority == selected_target and active.size() == 1:
			reason = "Fase dirigida para acceso %s" % selected_target
		elif priority == selected_target:
			reason = "Prioridad V2I con transición"
		else:
			reason = "Balance de colas y espera"
		return
	if stage == "GREEN":
		var end_turn: bool = elapsed >= green_duration()
		var why: String = "verde_maximo" if running_mode == "adaptive" else "tiempo_fijo"
		var pending_emergency: int = _emergency_approach() if running_mode != "fixed" else -1
		if pending_emergency >= 0 and not active.has(APPROACHES[pending_emergency]) and elapsed >= 2.0:
			stage = "YELLOW"
			elapsed = 0.0
			reason = "Prioridad de emergencia: despejando cruce"
			cut_reason = "prioridad"
			return
		if running_mode == "fti":
			var current_demand: float = counts[APPROACHES.find(active[0])] if not active.is_empty() else 0.0
			var other_demand: float = 0.0
			var other_wait: float = 0.0
			var longest_waiting_approach: String = ""
			for approach in APPROACHES:
				if not active.has(approach):
					var index: int = APPROACHES.find(approach)
					other_demand += counts[index]
					if wait[index] > other_wait:
						other_wait = wait[index]
						longest_waiting_approach = approach
			var minimum_green: bool = elapsed >= green_duration()
			var cleared_queue: bool = minimum_green and current_demand == 0.0
			var fairness_override: bool = minimum_green and other_demand > 0.0 and other_wait >= FAIRNESS_WAIT_LIMIT_SECONDS
			end_turn = cleared_queue or fairness_override
			if cleared_queue:
				why = "balance_colas" if other_demand > 0.0 else "sin_demanda"
			elif fairness_override:
				why = "verde_maximo"
				fairness_target = longest_waiting_approach
			else:
				why = ""
		elif running_mode == "adaptive":
			var current_demand: float = 0.0
			var other_demand: float = 0.0
			var other_wait: float = 0.0
			for approach in active:
				current_demand += counts[APPROACHES.find(approach)]
			for approach in APPROACHES:
				if not active.has(approach):
					var index: int = APPROACHES.find(approach)
					other_demand += counts[index]
					other_wait = maxf(other_wait, wait[index])
			var min_green_seconds: float = 2.0 if night_mode else (2.5 if active.size() == 1 else 6.5)
			var minimum_green: bool = elapsed >= min_green_seconds
			var cleared_for_competing_traffic: bool = minimum_green and current_demand == 0.0 and other_demand > 0.0
			var cleared_all_traffic: bool = minimum_green and current_demand == 0.0 and other_demand == 0.0
			var fairness_override: bool = minimum_green and other_demand > 0.0 and other_wait >= FAIRNESS_WAIT_LIMIT_SECONDS
			if not end_turn:
				why = "balance_colas" if cleared_for_competing_traffic else "sin_demanda" if cleared_all_traffic else "verde_maximo" if fairness_override else ""
			end_turn = cleared_for_competing_traffic or cleared_all_traffic or fairness_override
			if fairness_override:
				fairness_target = "EW" if (active.has("N") or active.has("S")) else "NS"
		if end_turn:
			stage = "YELLOW"
			elapsed = 0.0
			reason = "Fin de turno: amarillo"
			cut_reason = why

func _priority_has_demand() -> bool:
	return _axis_has_demand(priority)

func _axis_has_demand(axis: String) -> bool:
	if not PRIORITY_TARGETS.has(axis):
		return false
	for approach in PRIORITY_TARGETS[axis]:
		if counts[APPROACHES.find(approach)] > 0.0:
			return true
	return false

func snapshot() -> Dictionary:
	return {
		"mode": mode, "running_mode": running_mode, "stage": stage,
		"active": active.duplicate(), "elapsed": elapsed,
		"counts": counts.duplicate(), "queues": queues.duplicate(),
		"sensor_age": sensor_age, "cursor": cursor, "last_axis": last_axis,
		"wait": wait.duplicate(), "priority": priority, "clearance": clearance,
		"fallback": fallback, "pedestrian_pending": pedestrian_pending,
		"reason": reason,
	}

static func detect_approach(x: float, z: float, heading: int, inter_x: float, inter_z: float, depth: float = 55.0) -> int:
	# Original HTML headings: 0=south(+Z), 1=east(+X), 2=north(-Z), 3=west(-X).
	var dx: float = x - inter_x
	var dz: float = z - inter_z
	var stop: float = 15.4
	var far: float = stop + depth
	if heading == 0 and dx <= 0.0 and dx >= -12.0 and -dz >= stop and -dz <= far:
		return 0
	if heading == 3 and dz <= 0.0 and dz >= -12.0 and dx >= stop and dx <= far:
		return 1
	if heading == 2 and dx >= 0.0 and dx <= 12.0 and dz >= stop and dz <= far:
		return 2
	if heading == 1 and dz >= 0.0 and dz <= 12.0 and -dx >= stop and -dx <= far:
		return 3
	return -1
