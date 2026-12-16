extends SceneTree
var passed: int = 0
var failed: int = 0

func check(condition: bool, message: String) -> void:
	if condition: passed += 1
	else:
		failed += 1
		push_error("FAIL " + message)
	print("PASS " if condition else "FAIL ", message)

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var scene = load("res://scenes/main.tscn").instantiate()
	root.add_child(scene)
	scene.paused = true
	check(scene.world.junctions.size() == 9 and scene.car_nodes.size() == 4 and scene.lamps.size() == 4, "Vista compacta I-5 conserva la red de tráfico y muestra solo sus vehículos y semáforos")
	var signal_fronts := [Vector3(0, 0, -1), Vector3(1, 0, 0), Vector3(0, 0, 1), Vector3(-1, 0, 0)]
	var signals_face_approaches: bool = true
	for approach in range(4):
		var signal_root: Node3D = scene.lamps[16 + approach][0].get_parent()
		var front: Vector3 = signal_root.global_transform.basis * Vector3(0, 0, 1)
		signals_face_approaches = signals_face_approaches and front.dot(signal_fronts[approach]) > 0.999
	check(signals_face_approaches, "Los cuatro semáforos miran hacia el acceso que regulan")
	check(scene._should_render_vehicle({"junction": 5, "x": 0.0, "z": 120.0}), "La vista mantiene vehículos que continúan por el brazo de una calle después de transferirse")
	check(scene.cross_select.item_count == 1 and scene.cross_select.get_item_text(0) == "I-5 · Centro", "El selector solo ofrece el cruce conservado")
	scene._select_cross(0)
	check(scene.world.selected == 4 and scene.cross_select.selected == 0, "La vista permanece enfocada en el cruce central I-5")
	scene._set_camera_mode(2)
	check(scene.camera_distance > 200, "Vista general del cruce compacto")
	var zoom := InputEventMouseButton.new()
	zoom.button_index = MOUSE_BUTTON_WHEEL_DOWN
	zoom.pressed = true
	scene._unhandled_input(zoom)
	check(scene.camera_distance > 250, "Zoom general conserva su rango sin saltar a una cámara cercana")
	scene._set_buildings(false)
	check(scene.building_material.albedo_color.a == 1.0, "Edificios sólidos")
	scene._set_buildings(true)
	check(scene.building_material.albedo_color.a < 0.3, "Visibilidad a través de edificios")
	scene.collider_enabled = true
	scene._sync_cars()
	check(scene.car_nodes.values()[0].get_node("CollisionVolume").visible, "Diagnóstico muestra los volúmenes reales")
	scene.paused = false
	scene._open_inspector()
	var before: float = scene.world.simulation_time
	scene._physics_process(1.0 / 60.0)
	for index in range(3): scene._show_model(index)
	check(scene.paused and not scene.city_root.visible and not scene.top_panel.visible and scene.world.simulation_time == before, "Inspección de tres modelos pausa la red y oculta controles de reproducción")
	scene._close_inspector()
	check(not scene.paused and scene.city_root.visible and scene.camera.current, "Inspección restaura el estado de reproducción")
	scene.paused = true
	scene._open_inspector()
	scene._close_inspector()
	check(scene.paused, "Inspección preserva una pausa previa")
	scene._choose_scenario(1)
	check(scene.world.vehicles.size() == 54 and scene.car_nodes.size() == 8, "Hora punta conserva la flota de red y muestra también el tránsito visible en los brazos de I-5")
	scene._choose_scenario(3)
	check(scene.car_nodes.size() == 0, "Sin demanda elimina los vehículos de la escena")
	scene._choose_scenario(0)
	scene._select_cross(4)
	for input in scene.demand_inputs: input.value = 0
	scene.demand_inputs[0].value = 2
	scene.demand_inputs[2].value = 1
	scene._apply_vehicle_demand()
	check(scene.world.vehicles.size() == 39 and scene.car_nodes.size() == 7, "La interfaz aplica cantidades por calle y sincroniza los vehículos visibles de I-5")
	check(scene.world.mode == "adaptive" and scene.coordinator_active, "Aplicar demanda activa el modo adaptativo y el coordinador Python")
	scene._request_pedestrian()
	check(scene.world.controller.pedestrian_pending, "La interfaz solicita una fase peatonal protegida")
	for _step in range(125): scene.world.tick(1.0 / 60.0)
	scene._update_hud()
	check(scene.world.controller.stage == "WALK" and scene.status_label.text.begins_with("CRUCE PEATONAL"), "El HUD representa la fase peatonal protegida")
	var csv_path := "res://.godot/demo-test.csv"
	var config_path := "res://.godot/demo-test.json"
	scene.export_kind = "csv"
	scene._save_export(csv_path)
	scene.export_kind = "json"
	scene._save_export(config_path)
	var csv: String = FileAccess.get_file_as_string(csv_path)
	var config: Variant = JSON.parse_string(FileAccess.get_file_as_string(config_path))
	check(csv.split("\n", false).size() == 19, "Exporta cabecera y 18 muestras de nueve cruces")
	check(csv.split("\n")[1].begins_with("1,1,"), "Las muestras CSV se fechan en segundos exactos")
	check(config is Dictionary and config.junctions == 9, "Exporta configuración JSON real")
	var before_comparison: String = JSON.stringify(scene.world.snapshot())
	await scene._run_comparison(0.5)
	check(scene.comparison_results.size() == 3, "Comparador ejecuta los tres modos con la misma flota")
	check(JSON.stringify(scene.world.snapshot()) == before_comparison and scene.paused, "Comparador conserva la red y su pausa")
	check(scene.comparison_csv().split("\n", false).size() == 4, "Comparación exportable con tres resultados")
	scene.set_deferred("comparison_cancel", true)
	await scene._run_comparison(2.0)
	check(not scene.comparing and scene.comparison_results.is_empty(), "Comparación cancelable")
	check(JSON.stringify(scene.world.snapshot()) == before_comparison and scene.paused, "Cancelar ensayo también conserva la simulación")
	scene.reference_panel.show()
	check(scene.reference_panel.visible, "Plano de referencia disponible")
	# Ejecuta el coordinador Python de verdad, como lo hace la demo. Antes ninguna prueba
	# lo llamaba y en Windows fallaba siempre por las comillas del JSON.
	check(scene.coordinator_active, "El coordinador sigue activo antes de consultarlo")
	scene.paused = false
	scene.coordinator_next_request_time = 0.0
	scene._update_python_coordinator()
	var started: bool = scene.coordinator_request_in_flight
	var waited: int = 0
	while scene.coordinator_request_in_flight and waited < 600:
		await process_frame
		waited += 1
	scene.paused = true
	check(started and scene.coordinator_active and scene.coordinator_status.text.begins_with("Python activo"), "El coordinador Python responde y su plan se aplica")
	scene._stop_python_coordinator("Prueba finalizada.")
	scene.queue_free()
	await process_frame
	print("DEMO_TESTS ", passed, " passed, ", failed, " failed")
	quit(0 if failed == 0 else 1)
