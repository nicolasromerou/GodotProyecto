extends RefCounted
## Núcleo sin nodos visuales: un cruce, dos carriles por sentido y flujo en pelotón.
## Carril 0 (izquierdo): recto o giro izquierda. Carril 1 (derecho): recto o giro derecha.
## Los movimientos compatibles avanzan juntos; los giros a la izquierda ceden al flujo opuesto.
const Controller = preload("res://scripts/traffic_controller.gd")
const Math = preload("res://scripts/traffic_math.gd")
const Fleet = preload("res://scripts/fleet_catalog.gd")
const RoadProfile = preload("res://scripts/road_profile.gd")
const APPROACH_FOR_HEADING := ["N", "W", "S", "E"]
const SENSOR_INDEX_FOR_HEADING := [0, 3, 2, 1]
const STOP_LINE: float = 15.4
const LANE_OFFSET: float = 3.5
const WORLD_LIMIT: float = 155.0

var controller = Controller.new()
var vehicles: Array = []
var simulation_time: float = 0.0
var sensor_enabled: bool = true
var auto_spawn: bool = true
var reservation: int = -1
var next_id: int = 1
var pending_spawns: Array = []
var statistics: Dictionary = {}
var external_vehicles: Array = []
var departed_vehicles: Array = []
var detector_depth: float = 85.0
var transfer_limit: float = WORLD_LIMIT
var road_profile: RefCounted = null
var stop_line: float = STOP_LINE
var turn_entry: float = 16.5
var conflict_size: float = 28.0
var release_distance: float = 24.0
## Vehículos que cruzaron la línea de detención, acumulados por "acceso|tipo"
## (por ejemplo "N|auto"). Es el conteo de RF1: quien lo consume resta el valor
## anterior, así que no hay que vaciarlo en cada paso.
var stop_line_counts: Dictionary = {}

func configure_profile(is_central: bool = false) -> void:
	road_profile = RoadProfile.new(is_central)
	stop_line = RoadProfile.STOP_LINE
	turn_entry = RoadProfile.TURN_ENTRY
	conflict_size = RoadProfile.CONFLICT_SIZE
	release_distance = RoadProfile.RELEASE_DISTANCE

func straight_pose(heading: int, longitudinal: float, lane: int = 0) -> Dictionary:
	if road_profile != null: return road_profile.pose_for_straight(heading, longitudinal, lane)
	var f: Vector2 = Math.forward(heading)
	var offset: float = LANE_OFFSET + float(clampi(lane, 0, 1)) * 3.5
	var point: Vector2 = f * longitudinal + Vector2(-f.y, f.x) * offset
	return {"x": point.x, "z": point.y, "yaw": Math.yaw_for(heading)}

func approach_offset(heading: int, lane: int = 0) -> float:
	if road_profile != null:
		return road_profile.approach_offset(heading, lane)
	return LANE_OFFSET + float(clampi(lane, 0, 1)) * 3.5

func _lane_load(heading: int, lane: int) -> int:
	var count: int = 0
	for vehicle: Dictionary in vehicles:
		if not bool(vehicle.cleared) and int(vehicle.heading) == heading and int(vehicle.get("lane", 0)) == lane:
			count += 1
	return count

func _preferred_lane(heading: int, planned_turn: int, requested_lane: int = -1) -> int:
	if planned_turn == 1:
		return 1
	if planned_turn == -1:
		return 0
	if requested_lane == 0 or requested_lane == 1:
		return requested_lane
	return 1 if _lane_load(heading, 1) < _lane_load(heading, 0) else 0

func _init(populate: bool = true) -> void:
	reset(populate)

func reset(populate: bool = true) -> void:
	var selected_mode: String = controller.mode
	controller = Controller.new(selected_mode)
	vehicles.clear()
	pending_spawns.clear()
	external_vehicles.clear()
	departed_vehicles.clear()
	simulation_time = 0.0
	sensor_enabled = true
	auto_spawn = populate
	reservation = -1
	next_id = 1
	stop_line_counts = {}
	statistics = {"turns": 0, "crossings": 0, "departures": 0, "spawned": 0, "blocked_moves": 0, "max_step": 0.0, "stop_line_crossings": 0}
	if populate:
		for distance: float in [35.0, 53.0, 71.0]:
			for heading in range(4):
				var turn: int = [0, 1, -1, 0, 1][next_id % 5]
				create_vehicle(heading, distance, turn)

func set_mode(mode: String) -> bool:
	if mode not in ["fti", "adaptive", "fixed"]:
		return false
	controller.mode = mode
	return true

## `model_key` elige el modelo del catálogo; vacío conserva el reparto por id.
## `lane`: 0 = izquierdo (recto/izq), 1 = derecho (recto/der), -1 = automático según giro y carga.
func create_vehicle(heading: int, distance: float, planned_turn: int = 0, model_key: String = "", lane: int = -1) -> Dictionary:
	heading = posmod(heading, 4)
	var turn: int = clampi(planned_turn, -1, 1)
	var chosen_lane: int = _preferred_lane(heading, turn, lane)
	var pose: Dictionary = straight_pose(heading, -distance, chosen_lane)
	var vehicle: Dictionary = {"id": next_id, "x": pose.x, "z": pose.z, "yaw": pose.yaw, "heading": heading, "origin_heading": heading, "lane": chosen_lane, "length": 4.8, "width": 2.0, "speed": 0.0, "acceleration": 0.0, "desired_speed": 12.0 + float(next_id % 3), "planned_turn": turn, "turning": false, "turn_path": {}, "turn_distance": 0.0, "committed": false, "cleared": false, "braking": true, "wheel_distance": 0.0, "steering_angle": 0.0}
	var spec: Dictionary = Fleet.for_id(next_id) if model_key.is_empty() else Fleet.for_key(model_key)
	vehicle.length = spec.length
	vehicle.width = spec.width
	vehicle.model = spec.key
	vehicle.tipo = spec.tipo
	vehicle.emergency = bool(spec.get("emergency", false))
	if bool(vehicle.emergency):
		vehicle.desired_speed = 15.0
	for other: Dictionary in vehicles + external_vehicles:
		if Math.overlap(vehicle, other, 0.5):
			return {}
	vehicles.append(vehicle)
	next_id += 1
	statistics.spawned += 1
	return vehicle

func _distance_to_center(vehicle: Dictionary) -> float:
	return -Vector2(float(vehicle.x), float(vehicle.z)).dot(Math.forward(int(vehicle.heading)))

func is_occupied() -> bool:
	var center: Dictionary = {"x": 0.0, "z": 0.0, "yaw": 0.0, "length": conflict_size, "width": conflict_size}
	for vehicle: Dictionary in vehicles:
		if Math.overlap(vehicle, center):
			return true
	return false

func _sense() -> void:
	var counts: Array = [0, 0, 0, 0]
	var queues: Array = [0, 0, 0, 0]
	var bus_counts: Array = [0, 0, 0, 0]
	var left_turn_counts: Array = [0, 0, 0, 0]
	var emergency_counts: Array = [0, 0, 0, 0]
	for vehicle: Dictionary in vehicles:
		if vehicle.cleared or vehicle.turning:
			continue
		var distance: float = _distance_to_center(vehicle)
		if distance >= stop_line and distance <= stop_line + detector_depth:
			if road_profile != null:
				var lane: int = int(vehicle.get("lane", 0))
				var expected: Vector2 = road_profile.point_for_straight(int(vehicle.heading), -distance, lane)
				var f: Vector2 = Math.forward(int(vehicle.heading))
				var lateral: float = absf((Vector2(float(vehicle.x), float(vehicle.z)) - expected).dot(Vector2(-f.y, f.x)))
				if lateral > RoadProfile.LANE_WIDTH * 0.5: continue
			var index: int = SENSOR_INDEX_FOR_HEADING[int(vehicle.heading)]
			counts[index] += 1
			if String(vehicle.get("tipo", "")) == "bus":
				bus_counts[index] += 1
			if bool(vehicle.get("emergency", false)):
				emergency_counts[index] += 1
			if int(vehicle.planned_turn) == -1:
				left_turn_counts[index] += 1
			if float(vehicle.speed) < 14.0 / 3.6:
				queues[index] += 1
	controller.sense(counts, queues, bus_counts, left_turn_counts, emergency_counts)

func _leader(vehicle: Dictionary) -> Dictionary:
	var f := Vector2(sin(float(vehicle.yaw)), cos(float(vehicle.yaw)))
	var r := Vector2(f.y, -f.x)
	var gap: float = INF
	var leader_speed: float = float(vehicle.desired_speed)
	for other: Dictionary in vehicles + external_vehicles:
		if other.id == vehicle.id:
			continue
		# Un acceso contrario o transversal no es un líder del carril. En una
		# curva, su proyección sobre la tangente puede caer delante del coche,
		# aunque ocupe el carril opuesto. La reserva y SAT siguen evitando
		# conflictos físicos; esta condición evita detener un giro seguro.
		if cos(float(other.yaw) - float(vehicle.yaw)) <= 0.2:
			continue
		var delta := Vector2(float(other.x) - float(vehicle.x), float(other.z) - float(vehicle.z))
		var longitudinal: float = delta.dot(f)
		if longitudinal > 0.0 and longitudinal < 85.0 and absf(delta.dot(r)) < float(vehicle.width) * 0.5 + Math.projected_half(other, r) + 0.35:
			var candidate: float = longitudinal - float(vehicle.length) * 0.5 - Math.projected_half(other, f)
			if candidate < gap:
				gap = candidate
				leader_speed = maxf(0.0, float(other.speed) * cos(float(other.yaw) - float(vehicle.yaw)))
	return {"gap": gap, "speed": leader_speed}

func _exit_blocked(vehicle: Dictionary) -> bool:
	var next_heading: int = posmod(int(vehicle.heading) - int(vehicle.planned_turn), 4)
	var lane: int = int(vehicle.get("lane", 0))
	var pose: Dictionary = straight_pose(next_heading, turn_entry + 7.5, lane)
	var target: Dictionary = {"x": pose.x, "z": pose.z, "yaw": pose.yaw, "length": 11.0, "width": 2.4}
	for other: Dictionary in vehicles + external_vehicles:
		if other.id == vehicle.id:
			continue
		# Solo bloquea si la salida tiene un vehículo detenido o muy lento (cola real),
		# para que los autos en movimiento salgan en pelotón continuo sin frenar en verde.
		if float(other.speed) < 3.5 and Math.overlap(target, other):
			return true
	return false

func _cross_traffic_in_junction(vehicle: Dictionary) -> bool:
	var my_axis: int = int(vehicle.heading) % 2
	for other: Dictionary in vehicles:
		if other.id == vehicle.id:
			continue
		if (int(other.heading) % 2) != my_axis and (bool(other.turning) or (bool(other.committed) and not bool(other.cleared))):
			return true
	return false

func _opposing_left_turn_active(vehicle: Dictionary) -> bool:
	var opposing_heading: int = posmod(int(vehicle.heading) + 2, 4)
	for other: Dictionary in vehicles:
		if other.id == vehicle.id:
			continue
		if int(other.heading) == opposing_heading and int(other.planned_turn) == -1 and (bool(other.turning) or (bool(other.committed) and not bool(other.cleared))):
			return true
	return false

func _left_turn_blocked(vehicle: Dictionary) -> bool:
	var my_heading: int = int(vehicle.heading)
	var opposing_heading: int = posmod(my_heading + 2, 4)
	var opposing_light: String = controller.light(APPROACH_FOR_HEADING[opposing_heading])
	for other: Dictionary in vehicles:
		if other.id == vehicle.id:
			continue
		# Otro giro a la izquierda desde un acceso diferente ya está usando el centro.
		if int(other.planned_turn) == -1 and int(other.heading) != my_heading and (bool(other.turning) or (bool(other.committed) and not bool(other.cleared))):
			return true
		if int(other.heading) == opposing_heading and not bool(other.cleared):
			# Cualquier vehículo opuesto ya dentro del cruce o comprometido bloquea el giro izquierda.
			if bool(other.turning) or bool(other.committed):
				return true
			# Si el sentido contrario también tiene verde, cede el paso a vehículos opuestos que
			# van recto o a la derecha y se acercan a la línea de detención.
			if opposing_light == "GREEN" and int(other.planned_turn) != -1:
				var opp_front: float = _distance_to_center(other) - stop_line - float(other.length) * 0.5
				if opp_front < 22.0 and (float(other.speed) > 1.5 or opp_front < 8.0):
					return true
	return false

func tick(dt: float) -> void:
	if dt <= 0.0 or dt > 0.1:
		return # El llamante entrega pasos fijos; rechaza saltos que invalidan el frenado.
	simulation_time += dt
	departed_vehicles.clear()
	if sensor_enabled:
		_sense()
	controller.step(dt, is_occupied())
	for vehicle: Dictionary in vehicles:
		if int(vehicle.id) == reservation and bool(vehicle.cleared) and _distance_to_center(vehicle) < -release_distance:
			reservation = -1
	for vehicle: Dictionary in vehicles:
		_update_vehicle(vehicle, dt)
	var departed: Array = []
	for vehicle: Dictionary in vehicles:
		if bool(vehicle.cleared) and _distance_to_center(vehicle) < -transfer_limit:
			departed.append(vehicle)
	for vehicle: Dictionary in departed:
		departed_vehicles.append(vehicle)
		vehicles.erase(vehicle)
		statistics.departures += 1
		if reservation == int(vehicle.id):
			reservation = -1
		if auto_spawn:
			pending_spawns.append(int(vehicle.origin_heading))
	if auto_spawn:
		var remaining: Array = []
		for heading: int in pending_spawns:
			var turn: int = [0, 1, -1, 0, 1][next_id % 5]
			if create_vehicle(heading, 100.0, turn).is_empty():
				remaining.append(heading)
		pending_spawns = remaining

func _update_vehicle(vehicle: Dictionary, dt: float) -> void:
	vehicle.waiting_time = float(vehicle.get("waiting_time", 0.0)) + (dt if float(vehicle.speed) < 0.5 else 0.0)
	if float(vehicle.get("incident_remaining", 0.0)) > 0.0:
		vehicle.incident_remaining = maxf(0.0, float(vehicle.incident_remaining) - dt)
		vehicle.speed = 0.0
		vehicle.braking = true
		return
	var previous := Vector2(float(vehicle.x), float(vehicle.z))
	var leader: Dictionary = _leader(vehicle)
	var gap: float = float(leader.gap)
	var leader_speed: float = float(leader.speed)
	var desired: float = float(vehicle.desired_speed)
	var distance: float = _distance_to_center(vehicle)
	if vehicle.turning:
		desired = 5.0 if int(vehicle.planned_turn) == 1 else 7.0 if int(vehicle.planned_turn) == -1 else desired
	elif not vehicle.cleared:
		var front_gap: float = distance - stop_line - float(vehicle.length) * 0.5
		var light: String = controller.light(APPROACH_FOR_HEADING[int(vehicle.heading)])
		var stop_for_light: bool = light == "RED" or (light == "YELLOW" and front_gap > maxf(1.0, float(vehicle.speed) * float(vehicle.speed) / 14.0))
		if not bool(vehicle.committed):
			if stop_for_light and reservation == int(vehicle.id):
				reservation = -1
			var left_turn: bool = int(vehicle.planned_turn) == -1
			var conflict_blocked: bool = _cross_traffic_in_junction(vehicle)
			if not conflict_blocked:
				if left_turn:
					conflict_blocked = _left_turn_blocked(vehicle)
				else:
					conflict_blocked = _opposing_left_turn_active(vehicle)
			var blocked: bool = stop_for_light or conflict_blocked or _exit_blocked(vehicle)
			if blocked and front_gap < gap:
				gap = front_gap
				leader_speed = 0.0
		if int(vehicle.planned_turn) != 0 and distance < 45.0:
			desired = minf(desired, 5.5 if int(vehicle.planned_turn) == 1 else 7.5)
	var motion: Dictionary = Math.follow_speed(float(vehicle.speed), desired, gap, leader_speed, dt)
	var candidate: Dictionary = vehicle.duplicate()
	var lane: int = int(vehicle.get("lane", 0))
	if vehicle.turning:
		candidate.turn_distance = minf(float(vehicle.turn_path.length), float(vehicle.turn_distance) + float(motion.distance))
		var pose: Dictionary = Math.path_pose(vehicle.turn_path, float(candidate.turn_distance))
		candidate.x = pose.x
		candidate.z = pose.z
		candidate.yaw = pose.yaw
	elif not vehicle.cleared and distance >= turn_entry and distance - float(motion.distance) < turn_entry and (bool(vehicle.committed) or _can_enter_junction(vehicle)):
		candidate.turning = true
		var fallback_offset: float = LANE_OFFSET + float(lane) * 3.5
		candidate.turn_path = road_profile.turn_path(int(vehicle.heading), int(vehicle.planned_turn), lane) if road_profile != null else Math.make_turn_path(int(vehicle.heading), int(vehicle.planned_turn), fallback_offset, turn_entry)
		candidate.turn_distance = maxf(0.0, float(motion.distance) - (distance - turn_entry))
		var pose: Dictionary = Math.path_pose(candidate.turn_path, float(candidate.turn_distance))
		candidate.x = pose.x
		candidate.z = pose.z
		candidate.yaw = pose.yaw
		candidate.committed = true
		if int(vehicle.planned_turn) != 0:
			statistics.turns += 1
	else:
		var pose: Dictionary = straight_pose(int(vehicle.heading), -distance + float(motion.distance), lane)
		candidate.x = pose.x
		candidate.z = pose.z
		candidate.yaw = pose.yaw
		if not bool(vehicle.cleared) and _can_enter_junction(vehicle) and distance - float(motion.distance) < stop_line + float(vehicle.length) * 0.5:
			candidate.committed = true
	# No sustituye el seguimiento: última barrera SAT contra un avance que invada otro auto.
	for other: Dictionary in vehicles + external_vehicles:
		if other.id != vehicle.id and Math.overlap(candidate, other, 0.1):
			vehicle.acceleration = -float(vehicle.speed) / dt
			vehicle.speed = 0.0
			vehicle.braking = true
			statistics.blocked_moves += 1
			return
	var old_yaw: float = float(vehicle.yaw)
	for key: String in ["x", "z", "yaw", "turning", "turn_path", "turn_distance", "committed"]:
		vehicle[key] = candidate[key]
	# RF1: se cuenta una vez, cuando el parachoques delantero pasa la línea de detención.
	if not bool(vehicle.cleared) and not bool(vehicle.get("counted", false)) and distance - float(motion.distance) - float(vehicle.length) * 0.5 < stop_line:
		vehicle.counted = true
		var counter: String = "%s|%s" % [APPROACH_FOR_HEADING[int(vehicle.heading)], String(vehicle.get("tipo", "auto"))]
		stop_line_counts[counter] = int(stop_line_counts.get(counter, 0)) + 1
		statistics.stop_line_crossings += 1
	vehicle.speed = motion.speed
	vehicle.acceleration = motion.acceleration
	vehicle.braking = float(motion.acceleration) < -1.0 or float(motion.speed) < 0.2
	vehicle.wheel_distance += float(motion.distance)
	vehicle.steering_angle = clampf(wrapf(float(vehicle.yaw) - old_yaw, -PI, PI) / maxf(0.01, float(motion.distance)) * float(vehicle.length) * 0.55, -0.48, 0.48)
	if bool(vehicle.turning) and float(vehicle.turn_distance) >= float(vehicle.turn_path.length) - 0.0000001:
		vehicle.heading = vehicle.turn_path.next_heading
		vehicle.yaw = Math.yaw_for(int(vehicle.heading))
		vehicle.turning = false
		vehicle.cleared = true
		vehicle.steering_angle = 0.0
		statistics.crossings += 1
	statistics.max_step = maxf(float(statistics.max_step), previous.distance_to(Vector2(float(vehicle.x), float(vehicle.z))))

## Un giro reserva el cruce para él solo. No puede hacerlo si un vehículo recto ya
## cruzó la línea de detención y todavía no sale: is_occupied() no lo ve hasta que
## entra en la zona de conflicto, y en ese intervalo ambos entraban a la vez.
func _someone_committed() -> bool:
	for vehicle: Dictionary in vehicles:
		if bool(vehicle.committed) and not bool(vehicle.cleared):
			return true
	return false

func _can_enter_junction(vehicle: Dictionary) -> bool:
	if _cross_traffic_in_junction(vehicle):
		return false
	if int(vehicle.planned_turn) == -1:
		return not _left_turn_blocked(vehicle)
	return not _opposing_left_turn_active(vehicle)

func snapshot() -> Dictionary:
	var cars: Array = []
	for vehicle: Dictionary in vehicles:
		var copy: Dictionary = vehicle.duplicate()
		copy.erase("turn_path")
		cars.append(copy)
	return {"simulation_time": simulation_time, "sensor_enabled": sensor_enabled, "reservation": reservation, "occupied": is_occupied(), "controller": controller.snapshot(), "vehicles": cars, "statistics": statistics.duplicate(), "road_profile": road_profile.metadata() if road_profile != null else {}}
