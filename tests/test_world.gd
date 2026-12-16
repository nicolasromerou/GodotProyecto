extends SceneTree
const World = preload("res://scripts/traffic_world.gd")
const Math = preload("res://scripts/traffic_math.gd")
var passed: int = 0
var failed: int = 0

func _initialize() -> void:
	call_deferred("_run")

func check(condition: bool, label: String) -> void:
	if condition:
		passed += 1
		print("PASS ", label)
	else:
		failed += 1
		push_error("FAIL " + label)

func advance(world: RefCounted, seconds: float) -> void:
	for i in range(roundi(seconds * 60.0)):
		world.tick(1.0 / 60.0)

func no_overlaps(world: RefCounted) -> bool:
	for i in range(world.vehicles.size()):
		for j in range(i + 1, world.vehicles.size()):
			if Math.overlap(world.vehicles[i], world.vehicles[j]):
				return false
	return true

func _run() -> void:
	var motion: Dictionary = Math.follow_speed(20.0, 25.0, 0.1, 0.0, 1.0 / 60.0)
	check(float(motion.distance) == 0.0 and float(motion.speed) == 0.0, "Límite de avance evita invadir un obstáculo inmediato")
	var path_ok: bool = true
	for heading in range(4):
		for turn in [-1, 0, 1]:
			var path: Dictionary = Math.make_turn_path(heading, turn)
			var start: Dictionary = Math.path_pose(path, 0.0)
			var finish: Dictionary = Math.path_pose(path, float(path.length))
			var f: Vector2 = Math.forward(heading)
			var g: Vector2 = Math.forward(int(path.next_heading))
			var expected_start: Vector2 = -f * 16.5 + Vector2(-f.y, f.x) * 3.5
			var expected_finish: Vector2 = g * 16.5 + Vector2(-g.y, g.x) * 3.5
			path_ok = path_ok and expected_start.distance_to(Vector2(float(start.x), float(start.z))) < 0.0001
			path_ok = path_ok and expected_finish.distance_to(Vector2(float(finish.x), float(finish.z))) < 0.0001
			path_ok = path_ok and absf(wrapf(float(start.yaw) - Math.yaw_for(heading), -PI, PI)) < 0.0001
			path_ok = path_ok and absf(wrapf(float(finish.yaw) - Math.yaw_for(int(path.next_heading)), -PI, PI)) < 0.0001
	check(path_ok, "Doce rutas conservan posición y tangente al entrar y salir")
	var world = World.new()
	check(world.vehicles.size() == 12 and no_overlaps(world), "Doce vehículos iniciales separados en cuatro accesos")
	world.reset(false)
	world.controller.clearance = 10000.0
	var waiting: Dictionary = world.create_vehicle(0, 30.0)
	advance(world, 20.0)
	check(float(waiting.z) <= -(15.4 + 2.4) and float(waiting.speed) < 0.001 and not bool(waiting.committed), "Rojo mantiene el parachoques antes de la línea sin compromiso")
	check(not world.is_occupied(), "Un auto detenido ante la línea no bloquea el despeje")
	world.reset(false)
	world.set_mode("adaptive")
	var northbound: Dictionary = world.create_vehicle(0, 40.0, 0)
	var southbound: Dictionary = world.create_vehicle(2, 40.0, 0)
	var shared_green: bool = false
	var no_conflict: bool = true
	for _step in range(1800):
		world.tick(1.0 / 60.0)
		shared_green = shared_green or (bool(northbound.turning) and bool(southbound.turning))
		no_conflict = no_conflict and no_overlaps(world)
	check(shared_green and no_conflict and int(world.statistics.crossings) >= 2, "Dos flujos rectos opuestos comparten el verde adaptativo sin colisiones")
	var turn_world = World.new(false)
	turn_world.configure_profile(true)
	turn_world.set_mode("fti")
	var straight_leader: Dictionary = turn_world.create_vehicle(3, 35.0, 0)
	var turning_follower: Dictionary = turn_world.create_vehicle(3, 47.0, 1)
	advance(turn_world, 60.0)
	check(int(turn_world.statistics.crossings) == 2 and int(turn_world.statistics.turns) == 1 and bool(straight_leader.cleared) and bool(turning_follower.cleared), "Un giro en cola no reserva el cruce antes de que avance el auto recto que va delante")
	world.reset(false)
	world.set_mode("fti")
	for distance in [59.0, 47.0, 35.0, 23.0]:
		world.create_vehicle(0, distance, 0)
	var premature_yellow: bool = false
	for _step in range(2400):
		world.tick(1.0 / 60.0)
		premature_yellow = premature_yellow or (world.controller.stage == "YELLOW" and world.controller.counts[0] > 0.0)
	check(not premature_yellow and int(world.statistics.crossings) == 4, "FTI mantiene el verde hasta que los cuatro vehículos del mismo acceso cruzan (crossings=%d, premature_yellow=%s)" % [int(world.statistics.crossings), str(premature_yellow)])
	# reset() conserva el modo elegido; la prueba anterior dejó el adaptativo.
	world.set_mode("fti")
	world.reset(false)
	advance(world, 30.0)
	check(world.controller.stage == "ALL_RED" and world.vehicles.is_empty(), "FTI sin vehículos permanece todo rojo")
	for mode: String in ["fti", "adaptive", "fixed"]:
		world.reset()
		world.set_mode(mode)
		var safe: bool = true
		for i in range(14400):
			world.tick(1.0 / 60.0)
			if i % 30 == 0 and not no_overlaps(world):
				safe = false
				break
		check(safe, mode + ": 240 segundos sin solapamientos SAT")
		check(int(world.statistics.turns) >= 5 and int(world.statistics.crossings) >= 5 and int(world.statistics.departures) >= 5, mode + ": giros, cruces y reposición progresan")
		check(float(world.statistics.max_step) < 0.3, mode + ": avance continuo menor de 30 cm por paso")
		print("METRICS ", mode, " ", JSON.stringify(world.statistics))
	world.reset()
	world.set_mode("fti")
	world.sensor_enabled = false
	advance(world, 20.0)
	check(world.controller.fallback and world.controller.running_mode == "fixed", "Pérdida de sensores activa respaldo fijo")
	world.sensor_enabled = true
	advance(world, 20.0)
	check(not world.controller.fallback and world.controller.running_mode == world.controller.mode, "Recuperación de sensores restaura el modo solicitado")
	var snapshot: Dictionary = world.snapshot()
	var text: String = JSON.stringify(snapshot)
	check(JSON.parse_string(text) is Dictionary and not text.contains("Vector2"), "Instantánea JSON contiene poses simples y ningún recurso visual")
	var other = World.new()
	world.reset()
	world.set_mode("fti")
	advance(world, 30.0)
	advance(other, 30.0)
	check(JSON.stringify(world.snapshot()) == JSON.stringify(other.snapshot()), "Mismos pasos y entradas producen el mismo estado")
	var before: float = world.simulation_time
	var mode_before: String = world.controller.mode
	world.tick(1.0)
	check(not world.set_mode("inexistente") and world.controller.mode == mode_before and world.simulation_time == before, "Rechaza modo desconocido y pasos excesivos")
	var lane_world = World.new(false)
	lane_world.configure_profile(true)
	lane_world.set_mode("adaptive")
	var v_right: Dictionary = lane_world.create_vehicle(1, 35.0, 1)
	var v_left: Dictionary = lane_world.create_vehicle(1, 35.0, -1)
	var v_straight_a: Dictionary = lane_world.create_vehicle(1, 50.0, 0)
	var v_straight_b: Dictionary = lane_world.create_vehicle(1, 50.0, 0)
	var v_straight_c: Dictionary = lane_world.create_vehicle(1, 65.0, 0)
	var v_right_b: Dictionary = lane_world.create_vehicle(1, 65.0, 1)
	check(int(v_right.lane) == 1 and int(v_left.lane) == 0 and int(v_right_b.lane) == 1, "Disciplina de carriles: derecha en carril 1, izquierda en carril 0")
	lane_world._sense()
	check(lane_world.controller.counts[3] == 6.0 and lane_world.controller.left_turn_counts[3] == 1.0, "Sensores detectan ambos carriles y giros a la izquierda en toda la cola")
	var platoon_safe: bool = true
	for _step in range(1800):
		lane_world.tick(1.0 / 60.0)
		if not no_overlaps(lane_world):
			platoon_safe = false
			break
	check(platoon_safe and int(lane_world.statistics.crossings) == 6, "Pelotón mixto en dos carriles cruza completo en verde sin colisiones ni bloques")
	print("WORLD_TESTS ", passed, " passed, ", failed, " failed")
	quit(0 if failed == 0 else 1)
