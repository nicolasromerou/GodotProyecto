extends RefCounted
## Dimensiones compartidas por la vista y los volúmenes de tráfico (metros).
## Incluye los 3 modelos STL base, 5 modelos civiles adicionales (sedán/taxi, furgón,
## camión, microbús y moto de reparto con conductor) y 3 vehículos de emergencia
## (ambulancia, bomberos y policía) con prioridad semafórica.
const MODELS = [
	{"key": "suv", "label": "SUV", "tipo": "auto", "path": "res://modelosBlec/suv-compacto-blanco.stl", "length": 4.6, "width": 2.15, "color": Color("e5e7e8"), "emergency": false},
	{"key": "pickup", "label": "Pickup", "tipo": "camioneta", "path": "res://modelosBlec/pickup-compacta.stl", "length": 5.1, "width": 2.2, "color": Color("bd6f48"), "emergency": false},
	{"key": "bus", "label": "Bus urbano", "tipo": "bus", "path": "res://modelosBlec/bus-urbano.stl", "length": 9.4, "width": 2.5, "color": Color("519daf"), "emergency": false},
	{"key": "taxi", "label": "Sedán / Taxi", "tipo": "auto", "path": "", "length": 4.5, "width": 1.95, "color": Color("dfba4c"), "emergency": false},
	{"key": "van", "label": "Furgón", "tipo": "camioneta", "path": "", "length": 5.4, "width": 2.15, "color": Color("58a8ab"), "emergency": false},
	{"key": "truck", "label": "Camión", "tipo": "camion", "path": "", "length": 7.2, "width": 2.4, "color": Color("6b8759"), "emergency": false},
	{"key": "microbus", "label": "Microbús / Van", "tipo": "bus", "path": "", "length": 6.6, "width": 2.25, "color": Color("6e8496"), "emergency": false},
	{"key": "moto", "label": "Moto reparto", "tipo": "moto", "path": "", "length": 2.3, "width": 0.95, "color": Color("d45b38"), "emergency": false},
	{"key": "ambulance", "label": "Ambulancia", "tipo": "emergencia", "path": "", "length": 5.8, "width": 2.2, "color": Color("eef1f4"), "emergency": true},
	{"key": "firetruck", "label": "Bomberos", "tipo": "emergencia", "path": "", "length": 8.2, "width": 2.45, "color": Color("c43a31"), "emergency": true},
	{"key": "police", "label": "Policía", "tipo": "emergencia", "path": "", "length": 4.7, "width": 2.0, "color": Color("344b69"), "emergency": true},
]

const CIVIL_KEYS = ["suv", "pickup", "bus", "taxi", "van", "truck", "microbus", "moto"]
const EMERGENCY_KEYS = ["ambulance", "firetruck", "police"]

static func for_id(id: int) -> Dictionary:
	return for_key(CIVIL_KEYS[posmod(id - 1, CIVIL_KEYS.size())])

## Modelo por nombre; si el nombre no existe devuelve el primero del catálogo.
static func for_key(key: String) -> Dictionary:
	for spec: Dictionary in MODELS:
		if spec.key == key:
			return spec
	return MODELS[0]

static func is_emergency(key: String) -> bool:
	return bool(for_key(key).get("emergency", false))
