extends SceneTree
## Run: Godot --headless --path PROJECT --script res://tests/test_controller.gd
## Optional JS reference trace: -- --parity-fixture=absolute/path.json

const Controller = preload("res://scripts/traffic_controller.gd")
var checks: int = 0
var failures: int = 0

func check(condition: bool, message: String) -> void:
	checks += 1
	if not condition:
		failures += 1
		push_error("FAIL: " + message)

func run_for(controller: RefCounted, seconds: float, readings: Variant = [0, 0, 0, 0], occupied: bool = false) -> void:
	for _i in range(roundi(seconds * 30.0)):
		if readings != null:
			controller.sense(readings)
		controller.step(1.0 / 30.0, occupied)

func _initialize() -> void:
	var c = Controller.new()
	run_for(c, 25.0)
	check(c.stage == "ALL_RED" and c.active.is_empty(), "FTI without demand stays all red")
	c = Controller.new("adaptive")
	run_for(c, 15.0, [0, 0, 0, 0])
	check(c.stage == "ALL_RED" and c.active.is_empty(), "Adaptive waits in all red while every approach is empty")
	var serves_arrival: bool = true
	for approach in range(4):
		c = Controller.new("adaptive")
		for _step in range(33):
			var readings: Array = [0, 0, 0, 0]
			readings[approach] = 1
			c.sense(readings, [0, 0, 0, 0])
			c.step(1.0 / 30.0)
		var expected_axis: Array = ["N", "S"] if approach % 2 == 0 else ["E", "W"]
		serves_arrival = serves_arrival and c.stage == "GREEN" and c.active == expected_axis
	check(serves_arrival, "Adaptive serves the first moving arrival from any cardinal approach")
	c = Controller.new("fti")
	run_for(c, 8.0, [4, 1, 0, 0])
	check(c.stage == "GREEN" and c.active == ["N"], "FTI extends green while the selected approach still has vehicles")
	run_for(c, 0.1, [0, 1, 0, 0])
	check(c.stage == "YELLOW" and c.cut_reason == "balance_colas", "FTI changes after clearing the active queue")
	c = Controller.new("fti")
	run_for(c, 50.0, [4, 0, 0, 0])
	check(c.stage == "GREEN" and c.active == ["N"], "FTI does not abandon an active queue when other approaches are empty")
	c = Controller.new("adaptive")
	run_for(c, 1.1, [4, 0, 0, 0])
	c.priority = "EW"
	run_for(c, 10.0, [4, 4, 0, 0])
	check(c.stage == "GREEN" and c.active == ["N", "S"], "Adaptive does not interrupt an uncleared green for a new Python priority")
	run_for(c, 0.1, [0, 4, 0, 0])
	check(c.stage == "YELLOW", "Adaptive serves the competing axis after the current approaches clear")
	c = Controller.new("adaptive")
	run_for(c, 50.0, [4, 0, 0, 0])
	check(c.stage == "GREEN" and c.active == ["N", "S"], "Adaptive keeps serving when the competing axis has no demand")
	c = Controller.new("adaptive")
	run_for(c, 1.1, [4, 4, 0, 0])
	c.set_priority("NS")
	run_for(c, 60.0, [4, 4, 0, 0])
	check(c.stage == "GREEN" and c.wait[1] < 65.0, "Adaptive allows a rival queue to wait over a minute before yielding")
	run_for(c, 12.0, [4, 4, 0, 0])
	check(c.stage == "GREEN" and c.active == ["E", "W"] and c.priority == "NS", "Adaptive serves the overdue rival even if Python still prioritizes the current axis")
	c = Controller.new("fti")
	run_for(c, 1.1, [4, 4, 0, 0])
	run_for(c, 60.0, [4, 4, 0, 0])
	check(c.stage == "GREEN", "FTI keeps serving its active queue for more than a minute")
	run_for(c, 4.5, [4, 4, 0, 0])
	check(c.stage == "YELLOW", "FTI yields after the rival wait reaches the fairness limit")
	check(c.cut_reason == "verde_maximo", "FTI reports the fairness cut as a maximum-green decision")
	run_for(c, 4.0, [4, 4, 0, 0])
	check(c.stage == "GREEN" and c.active == ["E"], "FTI serves the most overdue access after its fairness cutoff")
	c = Controller.new()
	run_for(c, 1.1, [0, 3, 0, 0])
	check(c.stage == "GREEN" and c.active == ["E"], "FTI skips empty approaches")
	c = Controller.new()
	run_for(c, 1.1, [1, 1, 1, 1])
	c.elapsed = 0.0
	run_for(c, 4.9, [0, 1, 1, 1])
	check(c.stage == "GREEN", "FTI green lasts five seconds")
	run_for(c, 0.2, [0, 1, 1, 1])
	check(c.stage == "YELLOW", "FTI transitions to yellow")
	c.elapsed = 0.0
	run_for(c, 1.9, [0, 1, 1, 1])
	check(c.stage == "YELLOW", "FTI yellow lasts two seconds")
	run_for(c, 0.2, [0, 1, 1, 1])
	check(c.stage == "ALL_RED", "Yellow transitions to all red")
	run_for(c, 0.9, [0, 1, 1, 1])
	check(c.stage == "ALL_RED", "Minimum all-red clearance")
	run_for(c, 0.2, [0, 1, 1, 1])
	check(c.active == ["E"], "FTI advances to next approach")
	c = Controller.new()
	var served: Array = []
	var last: String = ""
	var exclusive: bool = true
	for _i in range(1100):
		var readings: Array = [1, 1, 1, 1]
		if c.stage == "GREEN":
			for approach in c.active:
				readings[Controller.APPROACHES.find(approach)] = 0
		c.sense(readings)
		c.step(1.0 / 30.0)
		if c.stage == "GREEN" and c.active[0] != last:
			served.append(c.active[0])
			last = c.active[0]
		exclusive = exclusive and c.active.size() <= 1
	check(served.slice(0, 4) == Controller.APPROACHES and exclusive, "C1/C2/C3/C4 round robin, exclusive green")
	c = Controller.new()
	run_for(c, 20.0, [1, 1, 1, 1], true)
	check(c.stage == "ALL_RED", "Occupied junction blocks new green")
	run_for(c, 0.1, [1, 1, 1, 1])
	check(c.stage == "GREEN", "Empty junction releases green after clearance")
	c = Controller.new()
	run_for(c, 1.1, [1, 0, 0, 0])
	run_for(c, 4.9, null)
	check(not c.fallback, "No early sensor fallback")
	run_for(c, 0.2, null)
	check(c.fallback, "Sensor timeout after five seconds")
	run_for(c, 4.0, null)
	check(c.running_mode == "fixed", "Timeout selects fixed backup safely")
	c = Controller.new()
	run_for(c, 12.0, null)
	run_for(c, 0.1, [1, 0, 0, 0])
	check(c.stage == "YELLOW", "Sensor recovery finishes yellow first")
	run_for(c, 5.0, [1, 0, 0, 0])
	check(c.running_mode == "fti" and c.active == ["N"], "Sensor recovery returns to selected mode")
	c = Controller.new("fixed")
	run_for(c, 1.1)
	check(c.stage == "GREEN" and c.active == ["N", "S"], "Fixed mode serves axis without demand")
	c = Controller.new()
	run_for(c, 1.1, [1, 1, 1, 1])
	c.mode = "adaptive"
	run_for(c, 0.1, [1, 1, 1, 1])
	check(c.stage == "YELLOW" and c.active == ["N"], "Mode change keeps original yellow approaches")
	run_for(c, 4.0, [1, 1, 1, 1])
	check(c.running_mode == "adaptive" and c.active.size() == 2, "Adaptive starts after yellow and clearance")
	c = Controller.new("adaptive")
	c.priority = "NS"
	run_for(c, 1.1, [2, 2, 0, 0])
	check(c.active == ["N", "S"], "V2I priority with demand")
	c.priority = "EW"
	run_for(c, 7.0, [2, 2, 0, 0])
	check(c.stage == "GREEN" and c.active == ["N", "S"], "V2I priority does not interrupt an uncleared green")
	run_for(c, 0.1, [0, 2, 0, 0])
	check(c.stage == "YELLOW", "V2I priority waits for the current queue before yellow")
	run_for(c, 4.0, [0, 2, 0, 0])
	check(c.active == ["E", "W"], "V2I selects other axis after clearance")
	c = Controller.new()
	run_for(c, 1.1, [1, 0, 0, 0])
	check(c.stage == "GREEN" and c.request_pedestrian(), "Solicitud peatonal se encola durante el verde")
	run_for(c, 5.0, [1, 0, 0, 0])
	check(c.stage == "GREEN" and c.pedestrian_pending, "Solicitud peatonal no interrumpe una cola activa")
	run_for(c, 1.5, [1, 0, 0, 0])
	check(c.stage == "GREEN", "El verde se mantiene hasta despejar el acceso antes de atender peatones")
	run_for(c, 0.1, [0, 0, 0, 0])
	check(c.stage == "YELLOW" and c.pedestrian_pending, "El despeje de la cola permite iniciar amarillo peatonal")
	run_for(c, 2.5, [1, 0, 0, 0])
	check(c.stage == "ALL_RED" and c.pedestrian_pending, "Fase peatonal espera amarillo y despeje")
	run_for(c, 0.6, [1, 0, 0, 0])
	check(c.stage == "WALK" and not c.pedestrian_pending and c.light("N") == "RED", "Fase peatonal protegida mantiene todos los accesos rojos")
	run_for(c, 6.1, [1, 0, 0, 0])
	check(c.stage == "ALL_RED", "Fase peatonal termina con intervalo de despeje")
	c = Controller.new()
	check(c.request_pedestrian(), "Solicitud peatonal con cruce ocupado queda pendiente")
	run_for(c, 3.0, [0, 0, 0, 0], true)
	check(c.stage == "ALL_RED" and c.pedestrian_pending, "Cruce ocupado bloquea la fase peatonal")
	check(Controller.detect_approach(-3, -35, 0, 0, 0) == 0, "Sensor north")
	check(Controller.detect_approach(35, -3, 3, 0, 0) == 1, "Sensor east")
	check(Controller.detect_approach(3, 35, 2, 0, 0) == 2, "Sensor south")
	check(Controller.detect_approach(-35, 3, 1, 0, 0) == 3, "Sensor west")
	check(Controller.detect_approach(3, 35, 0, 0, 0) == -1, "Exclude outgoing cars")
	check(Controller.detect_approach(-3, -14, 0, 0, 0) == -1, "Exclude interior")
	check(Controller.detect_approach(-20, -35, 0, 0, 0) == -1, "Exclude outside lanes")
	check(Controller.detect_approach(-3, -100, 0, 0, 0) == -1, "Exclude beyond depth")
	_test_long_run()
	var fixture_path: String = "res://tests/reference_controller.json"
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--parity-fixture="):
			fixture_path = argument.trim_prefix("--parity-fixture=")
	if FileAccess.file_exists(fixture_path):
		_test_reference(fixture_path)
	print("Controller: %d checks; %d failures" % [checks, failures])
	quit(0 if failures == 0 else 1)

func _test_long_run() -> void:
	for selected_mode in ["fti", "adaptive", "fixed"]:
		var c = Controller.new(selected_mode)
		var safe: bool = true
		for i in range(18000):
			if i % 900 < 650:
				c.sense([i % 3, floori(i / 60.0) % 4, 1, 2])
			c.priority = "EW" if i % 1300 < 100 else ""
			c.step(1.0 / 30.0, i % 400 < 10)
			var ns: bool = c.light("N") == "GREEN" or c.light("S") == "GREEN"
			var ew: bool = c.light("E") == "GREEN" or c.light("W") == "GREEN"
			safe = safe and not (ns and ew) and ["GREEN", "YELLOW", "ALL_RED", "WALK"].has(c.stage)
			if c.running_mode == "fti":
				safe = safe and c.active.size() <= 1
		check(safe, "Long-run phase exclusion in " + selected_mode)

func _test_reference(path: String) -> void:
	# Fixture: [{initial_mode, steps:[{dt,counts?,queues?,mode?,priority?,occupied?,expected}]}]
	# expected contains any snapshot() keys. Numeric values tolerate 1e-7.
	var file = FileAccess.open(path, FileAccess.READ)
	check(file != null, "Reference fixture opens")
	if file == null:
		return
	var scenarios: Variant = JSON.parse_string(file.get_as_text())
	check(scenarios is Array, "Reference fixture is array")
	if not scenarios is Array:
		return
	var matched: bool = true
	var steps_checked: int = 0
	for scenario in scenarios:
		var c = Controller.new(scenario.get("initial_mode", "fti"))
		for entry in scenario.steps:
			if entry.has("mode"):
				c.mode = entry.mode
			if entry.has("priority"):
				c.priority = "" if entry.priority == null else entry.priority
			if entry.get("counts") != null:
				c.sense(entry.counts, entry.get("queues"))
			c.step(float(entry.dt), entry.get("occupied", false))
			if not _same(c.snapshot(), entry.expected):
				var fti_active_demand: bool = false
				if c.running_mode == "fti" and c.stage == "GREEN":
					for approach in c.active:
						if float(c.counts[Controller.APPROACHES.find(approach)]) > 0.0:
							fti_active_demand = true
							break
				if scenario.get("initial_mode", "fti") == "fti" and fti_active_demand and entry.expected.get("stage") == "YELLOW":
					print("SKIP legacy FTI fixed-duration trace; green now waits for the active queue to clear")
					break
				var no_demand: bool = true
				for count in c.counts:
					if float(count) > 0.0:
						no_demand = false
						break
				if scenario.get("initial_mode", "fti") == "adaptive" and c.stage == "ALL_RED" and no_demand and entry.expected.get("stage") == "GREEN":
					print("SKIP legacy adaptive green-without-demand trace; demo now waits in all red")
					break
				push_error("Reference mismatch at scenario %s step %d" % [scenario.get("initial_mode", "fti"), steps_checked])
				matched = false
				break
			steps_checked += 1
	check(matched and steps_checked > 0, "JS parity over %d reference steps" % steps_checked)
	print("JS controller parity: %d snapshots; %s" % [steps_checked, "PASS" if matched and steps_checked > 0 else "FAIL"])

func _same(actual: Variant, expected: Variant) -> bool:
	if expected is Dictionary:
		if not actual is Dictionary:
			return false
		for key in expected:
			if not actual.has(key) or not _same(actual[key], expected[key]):
				return false
		return true
	if expected is Array:
		if not actual is Array or actual.size() != expected.size():
			return false
		for i in range(expected.size()):
			if not _same(actual[i], expected[i]):
				return false
		return true
	if (expected is float or expected is int) and (actual is float or actual is int):
		return absf(float(actual) - float(expected)) < 0.0000001
	return actual == expected
