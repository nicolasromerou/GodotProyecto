extends RefCounted
## Lee los STL binarios originales sin herramientas externas ni modificar archivos,
## y construye mallas 3D multicapa con ruedas cilíndricas, llantas, parabrisas inclinados
## y caras nítidas para los vehículos adicionales (ambulancia, bomberos, policía, furgón,
## sedán/taxi, camión, microbús y moto de reparto con conductor).
## Origen STL: Z arriba, X longitudinal -> Godot Y arriba y frente -Z (rotado PI al instanciar).
const Catalog = preload("res://scripts/fleet_catalog.gd")
static var cache: Dictionary = {}

static func mesh_for(spec: Dictionary) -> ArrayMesh:
	if cache.has(spec.key):
		return cache[spec.key]
	var mesh: ArrayMesh = null
	var path: String = String(spec.get("path", ""))
	if not path.is_empty():
		mesh = _mesh_from_stl(spec)
	else:
		mesh = _procedural_mesh(spec)
	if mesh != null:
		cache[spec.key] = mesh
	return mesh

static func _mesh_from_stl(spec: Dictionary) -> ArrayMesh:
	var data: PackedByteArray = FileAccess.get_file_as_bytes(spec.path)
	if data.size() < 84:
		push_error("STL ausente o incompleto: " + spec.path)
		return null
	var count: int = data.decode_u32(80)
	if count < 1 or data.size() != 84 + count * 50:
		push_error("STL binario inválido: " + spec.path)
		return null
	var points := PackedVector3Array()
	var low := Vector3(INF, INF, INF)
	var high := Vector3(-INF, -INF, -INF)
	for triangle in range(count):
		for corner in range(3):
			var offset: int = 84 + triangle * 50 + 12 + corner * 12
			var point := Vector3(-data.decode_float(offset + 4), data.decode_float(offset + 8), -data.decode_float(offset))
			if not point.is_finite():
				push_error("STL contiene coordenadas no finitas")
				return null
			points.append(point)
			low = low.min(point)
			high = high.max(point)
	var extent: Vector3 = high - low
	if extent.x <= 0.0 or extent.y <= 0.0 or extent.z <= 0.0:
		return null
	var scale := Vector3(float(spec.width) / extent.x, float(spec.length) / extent.z, float(spec.length) / extent.z)
	var center := Vector3((low.x + high.x) * 0.5, low.y, (low.z + high.z) * 0.5)
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	for triangle in range(count):
		var a: Vector3 = (points[triangle * 3] - center) * scale
		var b: Vector3 = (points[triangle * 3 + 1] - center) * scale
		var c: Vector3 = (points[triangle * 3 + 2] - center) * scale
		var normal: Vector3 = (b - a).cross(c - a).normalized()
		# STL es antihorario, ArrayMesh usa caras horarias.
		vertices.append_array(PackedVector3Array([a, c, b]))
		normals.append_array(PackedVector3Array([normal, normal, normal]))
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var material := StandardMaterial3D.new()
	material.albedo_color = spec.color
	material.roughness = 0.7
	mesh.surface_set_material(0, material)
	return mesh

static func _add_box(groups: Dictionary, mat_key: String, center: Vector3, size: Vector3) -> void:
	if not groups.has(mat_key):
		groups[mat_key] = []
	groups[mat_key].append({"kind": "box", "center": center, "size": size})

## Cabina o sección con techo más angosto/inclinado hacia atrás o adelante (perfil automotriz).
static func _add_cabin(groups: Dictionary, mat_key: String, center: Vector3, bottom_size: Vector2, top_size: Vector2, height: float, top_z_shift: float = 0.0) -> void:
	if not groups.has(mat_key):
		groups[mat_key] = []
	groups[mat_key].append({
		"kind": "cabin",
		"center": center,
		"bottom": bottom_size,
		"top": top_size,
		"height": height,
		"top_z_shift": top_z_shift,
	})

## Cilindro con eje en X (para ruedas redondas, llantas y faros/casco).
static func _add_cylinder_x(groups: Dictionary, mat_key: String, center: Vector3, radius: float, width_x: float, segments: int = 20) -> void:
	if not groups.has(mat_key):
		groups[mat_key] = []
	groups[mat_key].append({
		"kind": "cyl_x",
		"center": center,
		"radius": radius,
		"width": width_x,
		"segments": segments,
	})

static func _add_wheels(groups: Dictionary, w: float, z_positions: Array, radius: float = 0.36, thickness: float = 0.24) -> void:
	var half_x: float = w * 0.5 - thickness * 0.5
	var rim_radius: float = radius * 0.58
	var rim_offset: float = thickness * 0.5 + 0.015
	for z_pos: float in z_positions:
		# Neumáticos cilíndricos redondos + llantas metálicas exteriores
		_add_cylinder_x(groups, "dark", Vector3(-half_x, radius, z_pos), radius, thickness, 20)
		_add_cylinder_x(groups, "dark", Vector3(half_x, radius, z_pos), radius, thickness, 20)
		_add_cylinder_x(groups, "accent_metal", Vector3(-half_x - rim_offset * 0.45, radius, z_pos), rim_radius, 0.05, 16)
		_add_cylinder_x(groups, "accent_metal", Vector3(half_x + rim_offset * 0.45, radius, z_pos), rim_radius, 0.05, 16)

static func _add_mirrors(groups: Dictionary, w: float, y: float, z: float) -> void:
	_add_box(groups, "dark", Vector3(-w * 0.50, y, z), Vector3(0.14, 0.14, 0.10))
	_add_box(groups, "dark", Vector3(w * 0.50, y, z), Vector3(0.14, 0.14, 0.10))

static func _procedural_mesh(spec: Dictionary) -> ArrayMesh:
	var w: float = float(spec.width)
	var l: float = float(spec.length)
	var key: String = String(spec.key)
	var body_color: Color = spec.color
	var groups: Dictionary = {}
	var materials: Dictionary = {
		"body": _make_material(body_color, 0.62),
		"glass": _make_material(Color("1e2c3a"), 0.22),
		"dark": _make_material(Color("23272d"), 0.85),
		"accent_red": _make_material(Color("d6332e"), 0.48),
		"accent_white": _make_material(Color("f2f4f7"), 0.55),
		"accent_metal": _make_material(Color("b6c0c8"), 0.35),
		"accent_yellow": _make_material(Color("f4d03f"), 0.42),
		"headlight": _make_material(Color("fff3c4"), 0.2, Color("fff0b0"), 0.7),
		"taillight": _make_material(Color("d92b2b"), 0.3, Color("cc2020"), 0.6),
		"rider_jacket": _make_material(Color("243447"), 0.75),
		"rider_helmet": _make_material(Color("e6eef5"), 0.35),
	}

	# Frente del vehículo en -Z (coincide con los STL antes de rotation.y = PI).
	if key == "taxi":
		_add_wheels(groups, w * 0.96, [-l * 0.30, l * 0.30], 0.34, 0.22)
		_add_box(groups, "body", Vector3(0, 0.66, 0), Vector3(w * 0.96, 0.58, l * 0.96))
		_add_cabin(groups, "body", Vector3(0, 1.22, 0.16), Vector2(w * 0.88, l * 0.54), Vector2(w * 0.76, l * 0.34), 0.54, 0.08)
		_add_cabin(groups, "glass", Vector3(0, 1.21, 0.16), Vector2(w * 0.90, l * 0.49), Vector2(w * 0.78, l * 0.31), 0.42, 0.07)
		_add_box(groups, "accent_yellow", Vector3(0, 1.56, 0.12), Vector3(0.56, 0.16, 0.28))
		_add_mirrors(groups, w * 0.96, 1.02, -l * 0.12)
		_add_box(groups, "dark", Vector3(0, 0.42, -l * 0.49), Vector3(w * 0.94, 0.18, 0.10))
		_add_box(groups, "dark", Vector3(0, 0.42, l * 0.49), Vector3(w * 0.94, 0.18, 0.10))
		_add_box(groups, "dark", Vector3(0, 0.68, -l * 0.485), Vector3(w * 0.44, 0.22, 0.06))
		_add_box(groups, "headlight", Vector3(-w * 0.34, 0.70, -l * 0.485), Vector3(0.32, 0.16, 0.06))
		_add_box(groups, "headlight", Vector3(w * 0.34, 0.70, -l * 0.485), Vector3(0.32, 0.16, 0.06))
		_add_box(groups, "taillight", Vector3(-w * 0.34, 0.72, l * 0.485), Vector3(0.34, 0.16, 0.06))
		_add_box(groups, "taillight", Vector3(w * 0.34, 0.72, l * 0.485), Vector3(0.34, 0.16, 0.06))
	elif key == "van":
		_add_wheels(groups, w * 0.96, [-l * 0.31, l * 0.30], 0.38, 0.24)
		_add_box(groups, "body", Vector3(0, 0.82, -l * 0.32), Vector3(w * 0.94, 0.84, l * 0.34))
		_add_cabin(groups, "body", Vector3(0, 1.62, -l * 0.24), Vector2(w * 0.94, l * 0.28), Vector2(w * 0.88, l * 0.16), 0.78, 0.18)
		_add_cabin(groups, "glass", Vector3(0, 1.58, -l * 0.26), Vector2(w * 0.96, l * 0.25), Vector2(w * 0.89, l * 0.15), 0.60, 0.16)
		_add_box(groups, "body", Vector3(0, 1.38, l * 0.14), Vector3(w * 0.96, 1.98, l * 0.70))
		_add_mirrors(groups, w * 0.98, 1.34, -l * 0.24)
		_add_box(groups, "dark", Vector3(0, 0.44, -l * 0.49), Vector3(w * 0.94, 0.22, 0.12))
		_add_box(groups, "dark", Vector3(0, 0.44, l * 0.49), Vector3(w * 0.94, 0.22, 0.12))
		_add_box(groups, "dark", Vector3(0, 0.78, -l * 0.49), Vector3(w * 0.48, 0.30, 0.06))
		_add_box(groups, "headlight", Vector3(-w * 0.35, 0.80, -l * 0.49), Vector3(0.34, 0.18, 0.06))
		_add_box(groups, "headlight", Vector3(w * 0.35, 0.80, -l * 0.49), Vector3(0.34, 0.18, 0.06))
		_add_box(groups, "taillight", Vector3(-w * 0.38, 0.94, l * 0.49), Vector3(0.24, 0.42, 0.06))
		_add_box(groups, "taillight", Vector3(w * 0.38, 0.94, l * 0.49), Vector3(0.24, 0.42, 0.06))
	elif key == "truck":
		_add_wheels(groups, w * 0.96, [-l * 0.33, l * 0.26], 0.46, 0.28)
		# Cabina delantera con frente ligeramente inclinado
		_add_box(groups, "body", Vector3(0, 1.05, -l * 0.31), Vector3(w * 0.92, 0.96, l * 0.36))
		_add_cabin(groups, "body", Vector3(0, 1.98, -l * 0.30), Vector2(w * 0.92, l * 0.34), Vector2(w * 0.86, l * 0.26), 0.92, 0.16)
		_add_cabin(groups, "glass", Vector3(0, 1.92, -l * 0.31), Vector2(w * 0.94, l * 0.31), Vector2(w * 0.88, l * 0.24), 0.62, 0.14)
		_add_mirrors(groups, w * 0.98, 1.72, -l * 0.36)
		# Chasis y tolva trasera abierta
		_add_box(groups, "dark", Vector3(0, 0.68, l * 0.16), Vector3(w * 0.80, 0.34, l * 0.64))
		_add_box(groups, "body", Vector3(0, 1.00, l * 0.17), Vector3(w * 0.96, 0.26, l * 0.62))
		_add_box(groups, "body", Vector3(-w * 0.44, 1.48, l * 0.17), Vector3(0.16, 0.82, l * 0.62))
		_add_box(groups, "body", Vector3(w * 0.44, 1.48, l * 0.17), Vector3(0.16, 0.82, l * 0.62))
		_add_box(groups, "body", Vector3(0, 1.48, l * 0.47), Vector3(w * 0.96, 0.82, 0.16))
		_add_box(groups, "body", Vector3(0, 1.70, -l * 0.13), Vector3(w * 0.96, 1.20, 0.16))
		_add_box(groups, "dark", Vector3(0, 0.56, -l * 0.49), Vector3(w * 0.92, 0.24, 0.12))
		_add_box(groups, "dark", Vector3(0, 0.98, -l * 0.49), Vector3(w * 0.54, 0.38, 0.06))
		_add_box(groups, "headlight", Vector3(-w * 0.34, 0.94, -l * 0.49), Vector3(0.34, 0.20, 0.06))
		_add_box(groups, "headlight", Vector3(w * 0.34, 0.94, -l * 0.49), Vector3(0.34, 0.20, 0.06))
		_add_box(groups, "taillight", Vector3(-w * 0.36, 0.82, l * 0.49), Vector3(0.34, 0.18, 0.06))
		_add_box(groups, "taillight", Vector3(w * 0.36, 0.82, l * 0.49), Vector3(0.34, 0.18, 0.06))
	elif key == "microbus":
		_add_wheels(groups, w * 0.96, [-l * 0.31, l * 0.30], 0.40, 0.26)
		_add_box(groups, "body", Vector3(0, 0.96, 0), Vector3(w * 0.96, 1.08, l * 0.97))
		_add_cabin(groups, "body", Vector3(0, 1.92, 0.04), Vector2(w * 0.96, l * 0.95), Vector2(w * 0.90, l * 0.86), 0.88, 0.16)
		_add_cabin(groups, "glass", Vector3(0, 1.88, 0.04), Vector2(w * 0.98, l * 0.89), Vector2(w * 0.92, l * 0.82), 0.62, 0.14)
		_add_mirrors(groups, w * 0.98, 1.48, -l * 0.40)
		_add_box(groups, "accent_metal", Vector3(0, 2.40, -l * 0.15), Vector3(w * 0.46, 0.10, 0.90))
		_add_box(groups, "accent_metal", Vector3(0, 2.40, l * 0.22), Vector3(w * 0.46, 0.10, 0.90))
		_add_box(groups, "dark", Vector3(0, 0.48, -l * 0.49), Vector3(w * 0.94, 0.22, 0.10))
		_add_box(groups, "dark", Vector3(0, 0.48, l * 0.49), Vector3(w * 0.94, 0.22, 0.10))
		_add_box(groups, "headlight", Vector3(-w * 0.35, 0.86, -l * 0.49), Vector3(0.34, 0.20, 0.06))
		_add_box(groups, "headlight", Vector3(w * 0.35, 0.86, -l * 0.49), Vector3(0.34, 0.20, 0.06))
		_add_box(groups, "taillight", Vector3(-w * 0.38, 0.96, l * 0.49), Vector3(0.24, 0.42, 0.06))
		_add_box(groups, "taillight", Vector3(w * 0.38, 0.96, l * 0.49), Vector3(0.24, 0.42, 0.06))
	elif key == "moto":
		# Moto de reparto con ruedas cilíndricas redondas, manubrio, caja de reparto y conductor con casco.
		_add_cylinder_x(groups, "dark", Vector3(0, 0.30, -l * 0.34), 0.30, 0.16, 20)
		_add_cylinder_x(groups, "accent_metal", Vector3(0, 0.30, -l * 0.34), 0.17, 0.18, 16)
		_add_cylinder_x(groups, "dark", Vector3(0, 0.30, l * 0.34), 0.30, 0.18, 20)
		_add_cylinder_x(groups, "accent_metal", Vector3(0, 0.30, l * 0.34), 0.17, 0.20, 16)
		_add_box(groups, "body", Vector3(0, 0.62, -0.04), Vector3(0.40, 0.40, l * 0.60))
		_add_cabin(groups, "body", Vector3(0, 0.92, -l * 0.26), Vector2(0.44, 0.38), Vector2(0.34, 0.24), 0.44, 0.06)
		# Manubrio que define el ancho real de la moto
		_add_box(groups, "dark", Vector3(0, 1.06, -l * 0.24), Vector3(w, 0.08, 0.10))
		_add_box(groups, "headlight", Vector3(0, 0.98, -l * 0.44), Vector3(0.22, 0.16, 0.08))
		# Caja trasera de reparto
		_add_box(groups, "body", Vector3(0, 1.06, l * 0.33), Vector3(0.54, 0.48, 0.54))
		_add_box(groups, "taillight", Vector3(0, 0.72, l * 0.48), Vector3(0.18, 0.10, 0.06))
		# Conductor sentado: piernas, torso, brazos hacia el manubrio y casco redondeado con visera
		_add_box(groups, "dark", Vector3(0, 0.68, -0.02), Vector3(0.44, 0.40, 0.42))
		_add_box(groups, "rider_jacket", Vector3(0, 1.14, 0.04), Vector3(0.50, 0.54, 0.32))
		_add_box(groups, "rider_jacket", Vector3(-0.25, 1.12, -0.22), Vector3(0.14, 0.15, 0.50))
		_add_box(groups, "rider_jacket", Vector3(0.25, 1.12, -0.22), Vector3(0.14, 0.15, 0.50))
		_add_cylinder_x(groups, "rider_helmet", Vector3(0, 1.56, -0.02), 0.18, 0.32, 16)
		_add_box(groups, "glass", Vector3(0, 1.56, -0.17), Vector3(0.26, 0.12, 0.08))
	elif key == "ambulance":
		_add_wheels(groups, w * 0.96, [-l * 0.32, l * 0.29], 0.40, 0.24)
		# Cabina frontal inclinada + módulo médico trasero alto
		_add_box(groups, "body", Vector3(0, 0.84, -l * 0.33), Vector3(w * 0.92, 0.86, l * 0.34))
		_add_cabin(groups, "body", Vector3(0, 1.58, -l * 0.26), Vector2(w * 0.92, l * 0.26), Vector2(w * 0.84, l * 0.16), 0.68, 0.16)
		_add_cabin(groups, "glass", Vector3(0, 1.56, -l * 0.27), Vector2(w * 0.94, l * 0.23), Vector2(w * 0.86, l * 0.14), 0.52, 0.14)
		_add_box(groups, "body", Vector3(0, 1.56, l * 0.16), Vector3(w * 0.96, 2.24, l * 0.66))
		_add_mirrors(groups, w * 0.98, 1.38, -l * 0.24)
		# Franja roja lateral y cruz médica
		_add_box(groups, "accent_red", Vector3(0, 1.12, l * 0.16), Vector3(w * 0.97, 0.20, l * 0.66))
		_add_box(groups, "accent_red", Vector3(0, 1.94, l * 0.16), Vector3(w * 0.975, 0.58, 0.22))
		_add_box(groups, "accent_red", Vector3(0, 1.94, l * 0.16), Vector3(w * 0.975, 0.22, 0.58))
		_add_box(groups, "dark", Vector3(0, 0.46, -l * 0.49), Vector3(w * 0.92, 0.22, 0.12))
		_add_box(groups, "dark", Vector3(0, 0.78, -l * 0.49), Vector3(w * 0.48, 0.28, 0.06))
		_add_box(groups, "headlight", Vector3(-w * 0.34, 0.80, -l * 0.49), Vector3(0.32, 0.18, 0.06))
		_add_box(groups, "headlight", Vector3(w * 0.34, 0.80, -l * 0.49), Vector3(0.32, 0.18, 0.06))
		_add_box(groups, "taillight", Vector3(-w * 0.37, 1.02, l * 0.49), Vector3(0.24, 0.40, 0.06))
		_add_box(groups, "taillight", Vector3(w * 0.37, 1.02, l * 0.49), Vector3(0.24, 0.40, 0.06))
	elif key == "firetruck":
		_add_wheels(groups, w * 0.96, [-l * 0.34, l * 0.27], 0.48, 0.28)
		_add_box(groups, "body", Vector3(0, 1.56, -l * 0.30), Vector3(w * 0.96, 2.20, l * 0.39))
		_add_box(groups, "glass", Vector3(0, 2.00, -l * 0.46), Vector3(w * 0.88, 0.66, 0.20))
		_add_box(groups, "body", Vector3(0, 1.52, l * 0.19), Vector3(w * 0.96, 2.08, l * 0.59))
		_add_mirrors(groups, w * 0.98, 1.80, -l * 0.40)
		# Compartimentos laterales metálicos y escalera superior
		_add_box(groups, "accent_metal", Vector3(0, 1.18, l * 0.19), Vector3(w * 0.975, 0.90, l * 0.44))
		_add_box(groups, "accent_metal", Vector3(-0.34, 2.70, l * 0.08), Vector3(0.12, 0.16, l * 0.70))
		_add_box(groups, "accent_metal", Vector3(0.34, 2.70, l * 0.08), Vector3(0.12, 0.16, l * 0.70))
		for rung in range(-3, 5):
			_add_box(groups, "accent_metal", Vector3(0, 2.70, float(rung) * 0.70), Vector3(0.68, 0.08, 0.10))
		_add_box(groups, "dark", Vector3(0, 0.56, -l * 0.495), Vector3(w * 0.94, 0.24, 0.12))
		_add_box(groups, "accent_metal", Vector3(0, 1.00, -l * 0.495), Vector3(w * 0.52, 0.38, 0.06))
		_add_box(groups, "headlight", Vector3(-w * 0.35, 0.96, -l * 0.495), Vector3(0.36, 0.20, 0.06))
		_add_box(groups, "headlight", Vector3(w * 0.35, 0.96, -l * 0.495), Vector3(0.36, 0.20, 0.06))
		_add_box(groups, "taillight", Vector3(-w * 0.37, 1.02, l * 0.495), Vector3(0.28, 0.38, 0.06))
		_add_box(groups, "taillight", Vector3(w * 0.37, 1.02, l * 0.495), Vector3(0.28, 0.38, 0.06))
	elif key == "police":
		_add_wheels(groups, w * 0.96, [-l * 0.30, l * 0.30], 0.34, 0.22)
		_add_box(groups, "body", Vector3(0, 0.66, 0), Vector3(w * 0.96, 0.58, l * 0.96))
		_add_box(groups, "accent_white", Vector3(0, 0.68, 0.06), Vector3(w * 0.97, 0.50, l * 0.36))
		_add_cabin(groups, "body", Vector3(0, 1.22, 0.14), Vector2(w * 0.88, l * 0.54), Vector2(w * 0.76, l * 0.34), 0.54, 0.08)
		_add_cabin(groups, "glass", Vector3(0, 1.21, 0.14), Vector2(w * 0.90, l * 0.49), Vector2(w * 0.78, l * 0.31), 0.42, 0.07)
		_add_mirrors(groups, w * 0.96, 1.02, -l * 0.12)
		# Defensa delantera policial (pushbar)
		_add_box(groups, "dark", Vector3(0, 0.56, -l * 0.49), Vector3(w * 0.56, 0.42, 0.12))
		_add_box(groups, "dark", Vector3(0, 0.42, l * 0.49), Vector3(w * 0.94, 0.18, 0.10))
		_add_box(groups, "headlight", Vector3(-w * 0.34, 0.70, -l * 0.485), Vector3(0.32, 0.16, 0.06))
		_add_box(groups, "headlight", Vector3(w * 0.34, 0.70, -l * 0.485), Vector3(0.32, 0.16, 0.06))
		_add_box(groups, "taillight", Vector3(-w * 0.34, 0.72, l * 0.485), Vector3(0.34, 0.16, 0.06))
		_add_box(groups, "taillight", Vector3(w * 0.34, 0.72, l * 0.485), Vector3(0.34, 0.16, 0.06))
	else:
		_add_box(groups, "body", Vector3(0, 0.8, 0), Vector3(w, 1.6, l))

	# Calcular AABB total y normalizar a exactamente (width, _, length) con y_min = 0.0.
	var low := Vector3(INF, INF, INF)
	var high := Vector3(-INF, -INF, -INF)
	for primitives in groups.values():
		for prim in primitives:
			var bounds: Array = _primitive_bounds(prim)
			low = low.min(bounds[0])
			high = high.max(bounds[1])
	var extent: Vector3 = high - low
	var scale := Vector3(w / maxf(0.001, extent.x), 1.0, l / maxf(0.001, extent.z))
	var origin := Vector3((low.x + high.x) * 0.5, low.y, (low.z + high.z) * 0.5)

	var mesh := ArrayMesh.new()
	var surface_index: int = 0
	for mat_key in groups.keys():
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		for prim in groups[mat_key]:
			if prim.kind == "box":
				var c: Vector3 = (prim.center - origin) * scale
				var s: Vector3 = prim.size * scale
				_append_box_flat(st, c, s)
			elif prim.kind == "cabin":
				_append_cabin_flat(st, prim, origin, scale)
			elif prim.kind == "cyl_x":
				_append_cylinder_x_flat(st, prim, origin, scale)
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, st.commit_to_arrays())
		mesh.surface_set_material(surface_index, materials[mat_key])
		surface_index += 1
	return mesh

static func _primitive_bounds(prim: Dictionary) -> Array:
	var c: Vector3 = prim.center
	if prim.kind == "box":
		var h: Vector3 = prim.size * 0.5
		return [c - h, c + h]
	if prim.kind == "cabin":
		var bw: float = maxf(float(prim.bottom.x), float(prim.top.x)) * 0.5
		var hy: float = float(prim.height) * 0.5
		var bz: float = float(prim.bottom.y) * 0.5
		var tz: float = float(prim.top.y) * 0.5
		var shift: float = float(prim.top_z_shift)
		var min_z: float = minf(-bz, shift - tz)
		var max_z: float = maxf(bz, shift + tz)
		return [Vector3(c.x - bw, c.y - hy, c.z + min_z), Vector3(c.x + bw, c.y + hy, c.z + max_z)]
	if prim.kind == "cyl_x":
		var r: float = float(prim.radius)
		var hx: float = float(prim.width) * 0.5
		return [Vector3(c.x - hx, c.y - r, c.z - r), Vector3(c.x + hx, c.y + r, c.z + r)]
	return [c, c]

static func _emit_flat_quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3) -> void:
	var n: Vector3 = (c - a).cross(b - a).normalized()
	st.set_normal(n); st.add_vertex(a)
	st.set_normal(n); st.add_vertex(c)
	st.set_normal(n); st.add_vertex(b)
	st.set_normal(n); st.add_vertex(a)
	st.set_normal(n); st.add_vertex(d)
	st.set_normal(n); st.add_vertex(c)

static func _append_box_flat(st: SurfaceTool, center: Vector3, size: Vector3) -> void:
	var h: Vector3 = size * 0.5
	var p000 := center + Vector3(-h.x, -h.y, -h.z)
	var p001 := center + Vector3(-h.x, -h.y, h.z)
	var p010 := center + Vector3(-h.x, h.y, -h.z)
	var p011 := center + Vector3(-h.x, h.y, h.z)
	var p100 := center + Vector3(h.x, -h.y, -h.z)
	var p101 := center + Vector3(h.x, -h.y, h.z)
	var p110 := center + Vector3(h.x, h.y, -h.z)
	var p111 := center + Vector3(h.x, h.y, h.z)
	_emit_flat_quad(st, p001, p101, p111, p011) # +Z
	_emit_flat_quad(st, p100, p000, p010, p110) # -Z
	_emit_flat_quad(st, p101, p100, p110, p111) # +X
	_emit_flat_quad(st, p000, p001, p011, p010) # -X
	_emit_flat_quad(st, p011, p111, p110, p010) # +Y
	_emit_flat_quad(st, p000, p100, p101, p001) # -Y

static func _append_cabin_flat(st: SurfaceTool, prim: Dictionary, origin: Vector3, scale: Vector3) -> void:
	var c: Vector3 = prim.center
	var hy: float = float(prim.height) * 0.5
	var bx: float = float(prim.bottom.x) * 0.5
	var bz: float = float(prim.bottom.y) * 0.5
	var tx: float = float(prim.top.x) * 0.5
	var tz: float = float(prim.top.y) * 0.5
	var sh: float = float(prim.top_z_shift)
	var p000 := (Vector3(c.x - bx, c.y - hy, c.z - bz) - origin) * scale
	var p001 := (Vector3(c.x - bx, c.y - hy, c.z + bz) - origin) * scale
	var p100 := (Vector3(c.x + bx, c.y - hy, c.z - bz) - origin) * scale
	var p101 := (Vector3(c.x + bx, c.y - hy, c.z + bz) - origin) * scale
	var p010 := (Vector3(c.x - tx, c.y + hy, c.z + sh - tz) - origin) * scale
	var p011 := (Vector3(c.x - tx, c.y + hy, c.z + sh + tz) - origin) * scale
	var p110 := (Vector3(c.x + tx, c.y + hy, c.z + sh - tz) - origin) * scale
	var p111 := (Vector3(c.x + tx, c.y + hy, c.z + sh + tz) - origin) * scale
	_emit_flat_quad(st, p001, p101, p111, p011) # +Z
	_emit_flat_quad(st, p100, p000, p010, p110) # -Z
	_emit_flat_quad(st, p101, p100, p110, p111) # +X
	_emit_flat_quad(st, p000, p001, p011, p010) # -X
	_emit_flat_quad(st, p011, p111, p110, p010) # +Y
	_emit_flat_quad(st, p000, p100, p101, p001) # -Y

static func _append_cylinder_x_flat(st: SurfaceTool, prim: Dictionary, origin: Vector3, scale: Vector3) -> void:
	var c: Vector3 = prim.center
	var r: float = float(prim.radius)
	var hx: float = float(prim.width) * 0.5
	var segs: int = int(prim.segments)
	var left_center := (Vector3(c.x - hx, c.y, c.z) - origin) * scale
	var right_center := (Vector3(c.x + hx, c.y, c.z) - origin) * scale
	for i in range(segs):
		var a0: float = TAU * float(i) / float(segs)
		var a1: float = TAU * float(i + 1) / float(segs)
		var l0 := (Vector3(c.x - hx, c.y + sin(a0) * r, c.z + cos(a0) * r) - origin) * scale
		var l1 := (Vector3(c.x - hx, c.y + sin(a1) * r, c.z + cos(a1) * r) - origin) * scale
		var r0 := (Vector3(c.x + hx, c.y + sin(a0) * r, c.z + cos(a0) * r) - origin) * scale
		var r1 := (Vector3(c.x + hx, c.y + sin(a1) * r, c.z + cos(a1) * r) - origin) * scale
		# Banda de rodadura (cilindro lateral)
		var radial: Vector3 = Vector3(0.0, sin((a0 + a1) * 0.5), cos((a0 + a1) * 0.5)).normalized()
		st.set_normal(radial); st.add_vertex(l0)
		st.set_normal(radial); st.add_vertex(r1)
		st.set_normal(radial); st.add_vertex(r0)
		st.set_normal(radial); st.add_vertex(l0)
		st.set_normal(radial); st.add_vertex(l1)
		st.set_normal(radial); st.add_vertex(r1)
		# Tapa izquierda (-X)
		st.set_normal(Vector3(-1, 0, 0)); st.add_vertex(left_center)
		st.set_normal(Vector3(-1, 0, 0)); st.add_vertex(l0)
		st.set_normal(Vector3(-1, 0, 0)); st.add_vertex(l1)
		# Tapa derecha (+X)
		st.set_normal(Vector3(1, 0, 0)); st.add_vertex(right_center)
		st.set_normal(Vector3(1, 0, 0)); st.add_vertex(r1)
		st.set_normal(Vector3(1, 0, 0)); st.add_vertex(r0)

static func _make_material(albedo: Color, roughness: float, emission: Color = Color(0, 0, 0), emission_energy: float = 0.0) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = albedo
	mat.roughness = roughness
	if emission_energy > 0.0:
		mat.emission_enabled = true
		mat.emission = emission
		mat.emission_energy_multiplier = emission_energy
	return mat

## `model_key` es el modelo que el núcleo asignó al vehículo; vacío usa el reparto por id.
static func create_vehicle(id: int, model_key: String = "") -> Node3D:
	var spec: Dictionary = Catalog.for_id(id) if model_key.is_empty() else Catalog.for_key(model_key)
	var root := Node3D.new()
	root.name = "Vehicle_%d" % id
	var instance := MeshInstance3D.new()
	instance.mesh = mesh_for(spec)
	instance.position.y = 0.05
	# The STL/procedural front points opposite to the +Z-forward traffic poses.
	instance.rotation.y = PI
	root.add_child(instance)
	if bool(spec.get("emergency", false)):
		_attach_emergency_beacons(root, spec, instance.mesh.get_aabb().size.y)
	return root

static func _attach_emergency_beacons(root: Node3D, spec: Dictionary, height: float) -> void:
	var key: String = String(spec.key)
	var beacon_y: float = height + 0.14
	var beacon_z: float = 0.2 if key == "police" else (float(spec.length) * 0.24 if key == "firetruck" else float(spec.length) * 0.14)
	var span: float = 0.36
	var box := BoxMesh.new()
	box.size = Vector3(0.42, 0.16, 0.24)
	for side in [["EmergencyBeaconLeft", -span, Color("ff2e2e")], ["EmergencyBeaconRight", span, Color("2e7dff")]]:
		var beacon := MeshInstance3D.new()
		beacon.name = side[0]
		beacon.mesh = box
		beacon.position = Vector3(float(side[1]), beacon_y, beacon_z)
		beacon.material_override = _make_material(side[2], 0.2, side[2], 2.8)
		root.add_child(beacon)
