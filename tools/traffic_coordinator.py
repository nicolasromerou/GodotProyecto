#!/usr/bin/env python3
"""Local, deterministic signal-priority planner for the Godot traffic demo."""
from __future__ import annotations

import argparse
import json
import math
from typing import Any

APPROACH_NAMES = ("N", "E", "S", "W")
APPROACHES = {"NS": (0, 2), "EW": (1, 3)}
BUS_PRIORITY_WAIT_GRACE = 25.0
SOLO_MAX_DEMAND = 2.0
HEAVY_MIN_DEMAND = 5.0
SOLO_HEAVY_RATIO = 3.0
STARVATION_WAIT_LIMIT = 40.0
PROTECTED_LEFT_MIN = 2.0
PROTECTED_OPPOSING_MIN = 3.0


def _readings(value: Any, name: str) -> list[float]:
    if not isinstance(value, list) or len(value) != 4:
        raise ValueError(f"{name} debe contener cuatro lecturas")
    readings: list[float] = []
    for item in value:
        if isinstance(item, bool) or not isinstance(item, (int, float)):
            raise ValueError(f"{name} solo admite números")
        number = float(item)
        if not math.isfinite(number) or number < 0:
            raise ValueError(f"{name} debe contener números finitos no negativos")
        readings.append(number)
    return readings


def plan(payload: dict[str, Any]) -> dict[str, Any]:
    """Choose one compatible axis per sensor-healthy junction."""
    if not isinstance(payload, dict):
        raise ValueError("La entrada debe ser un objeto JSON")
    junctions = payload.get("junctions")
    if not isinstance(junctions, list) or len(junctions) != 9:
        raise ValueError("Se requieren exactamente nueve cruces")
    decisions: list[dict[str, Any]] = []
    seen: set[int] = set()
    for junction in junctions:
        if not isinstance(junction, dict):
            raise ValueError("Cada cruce debe ser un objeto")
        junction_id = junction.get("id")
        if isinstance(junction_id, bool) or not isinstance(junction_id, int) or not 1 <= junction_id <= 9:
            raise ValueError("Identificador de cruce fuera de rango")
        if junction_id in seen:
            raise ValueError("Identificador de cruce duplicado")
        seen.add(junction_id)
        counts = _readings(junction.get("counts"), "counts")
        queues = _readings(junction.get("queues"), "queues")
        waits = _readings(junction.get("wait"), "wait")
        bus_counts = _readings(junction.get("bus_counts", [0, 0, 0, 0]), "bus_counts")
        left_turns = _readings(junction.get("left_turn_counts", [0, 0, 0, 0]), "left_turn_counts")
        emergency_counts = _readings(junction.get("emergency_counts", [0, 0, 0, 0]), "emergency_counts")
        downstream = _readings(junction.get("downstream_queues", [0, 0, 0, 0]), "downstream_queues")
        previous = junction.get("previous_axis", "")
        if previous not in ("", "NS", "EW", "N", "E", "S", "W"):
            raise ValueError("previous_axis debe ser NS, EW, N, E, S, W o vacío")
        if not isinstance(junction.get("sensors_online"), bool) or not isinstance(junction.get("fallback"), bool):
            raise ValueError("El estado de sensores debe ser booleano")
        if not junction["sensors_online"] or junction["fallback"]:
            decisions.append({"id": junction_id, "priority": "", "reason": "sensores fuera de servicio"})
            continue
        if not any(count > 0 for count in counts) and not any(queue > 0 for queue in queues) and not any(bus > 0 for bus in bus_counts):
            decisions.append({
                "id": junction_id,
                "priority": "",
                "reason": "modo nocturno: todo rojo sin vehículos" if junction.get("night_mode", False) else "sin demanda; esperar en rojo",
                "scores": {"NS": 0.0, "EW": 0.0},
            })
            continue

        if any(emergency > 0.0 for emergency in emergency_counts):
            emergency_axes = [i for i in range(4) if emergency_counts[i] > 0.0]
            chosen = max(emergency_axes, key=lambda idx: (waits[idx], emergency_counts[idx], counts[idx]))
            decisions.append({
                "id": junction_id,
                "priority": APPROACH_NAMES[chosen],
                "reason": f"prioridad de emergencia en acceso {APPROACH_NAMES[chosen]} (rescate)",
                "scores": {axis: round(sum(counts[i] + queues[i] for i in approaches), 2) for axis, approaches in APPROACHES.items()},
            })
            continue

        if junction.get("night_mode", False):
            # En modo nocturno los semáforos descansan en rojo y atienden estrictamente
            # por orden de llegada (mayor tiempo de espera en el sensor).
            present = [i for i in range(4) if counts[i] > 0.0 or queues[i] > 0.0]
            earliest = max(present, key=lambda idx: (waits[idx], queues[idx], counts[idx]))
            decisions.append({
                "id": junction_id,
                "priority": APPROACH_NAMES[earliest],
                "reason": f"modo nocturno: prioridad por llegada en acceso {APPROACH_NAMES[earliest]}",
                "scores": {axis: round(sum(counts[i] + queues[i] for i in approaches), 2) for axis, approaches in APPROACHES.items()},
            })
            continue

        scores: dict[str, float] = {}
        for axis, approaches in APPROACHES.items():
            score = sum(
                2.0 * counts[index]
                + 4.0 * queues[index]
                + 0.15 * waits[index]
                - 2.0 * downstream[index]
                for index in approaches
            )
            scores[axis] = max(0.0, score)

        demand = [max(counts[i], queues[i]) for i in range(4)]

        # Escenario 1: despacho rápido de un acceso con cola mínima (1-2 vehículos)
        # antes de atender un taco grande (>= 5 vehículos y >= 3x la cola corta),
        # siempre que el taco no lleve espera crítica y la salida del acceso corto esté libre.
        solo_candidates = [i for i in range(4) if 0.0 < demand[i] <= SOLO_MAX_DEMAND and downstream[i] < 4.0]
        heavy_candidates = [i for i in range(4) if demand[i] >= HEAVY_MIN_DEMAND]
        if len(solo_candidates) == 1 and heavy_candidates:
            solo = solo_candidates[0]
            heaviest = max(heavy_candidates, key=lambda idx: (demand[idx], waits[idx]))
            other_active = [i for i in range(4) if i not in (solo, heaviest) and demand[i] > 0.0]
            if (
                not other_active
                and demand[heaviest] >= demand[solo] * SOLO_HEAVY_RATIO
                and waits[heaviest] < STARVATION_WAIT_LIMIT
                and bus_counts[solo] == 0.0
            ):
                decisions.append({
                    "id": junction_id,
                    "priority": APPROACH_NAMES[solo],
                    "reason": f"despacho rápido de acceso {APPROACH_NAMES[solo]} ({int(round(demand[solo]))} veh) antes del taco en {APPROACH_NAMES[heaviest]}",
                    "scores": {axis: round(score, 2) for axis, score in scores.items()},
                })
                continue

        # Escenario 2: fase protegida para giros a la izquierda cuando ambos sentidos
        # opuestos tienen demanda fuerte que impediría virar de forma segura.
        left_protected = [
            i for i in range(4)
            if left_turns[i] >= PROTECTED_LEFT_MIN
            and demand[i] >= PROTECTED_OPPOSING_MIN
            and demand[(i + 2) % 4] >= PROTECTED_OPPOSING_MIN
            and downstream[i] < 4.0
        ]
        if left_protected and max(waits) < STARVATION_WAIT_LIMIT:
            chosen = max(left_protected, key=lambda idx: (left_turns[idx], demand[idx], waits[idx]))
            decisions.append({
                "id": junction_id,
                "priority": APPROACH_NAMES[chosen],
                "reason": f"giro izquierda protegido en acceso {APPROACH_NAMES[chosen]} ({int(round(left_turns[chosen]))} giros)",
                "scores": {axis: round(score, 2) for axis, score in scores.items()},
            })
            continue

        best = max(scores, key=scores.get)
        bus_axes = [
            axis for axis, approaches in APPROACHES.items()
            if sum(bus_counts[index] for index in approaches) > 0
        ]
        bus_priority = False
        waiting_override = False
        if bus_axes:
            bus_axis = max(
                bus_axes,
                key=lambda axis: (
                    sum(bus_counts[index] for index in APPROACHES[axis]),
                    scores[axis],
                ),
            )
            other_axes = [axis for axis in scores if axis not in bus_axes]
            bus_wait = max(waits[index] for index in APPROACHES[bus_axis])
            other_wait = max(
                (waits[index] for axis in other_axes for index in APPROACHES[axis]),
                default=0.0,
            )
            if not other_axes or other_wait <= bus_wait + BUS_PRIORITY_WAIT_GRACE:
                best = bus_axis
                bus_priority = True
            else:
                best = max(scores, key=scores.get)
                waiting_override = True
        previous_axis = "NS" if previous in ("NS", "N", "S") else "EW" if previous in ("EW", "E", "W") else ""
        if not bus_priority and previous_axis in scores and scores[previous_axis] > 0 and scores[previous_axis] >= scores[best] * 0.9:
            best = previous_axis
        priority = best if scores[best] > 0 or bus_priority else ""
        reason = (
            "prioridad de bus; luego balance de colas"
            if bus_priority
            else "espera máxima para evitar hambre"
            if waiting_override
            else "balance de colas, espera y congestión aguas abajo"
        )
        decisions.append({
            "id": junction_id,
            "priority": priority,
            "reason": reason,
            "scores": {axis: round(score, 2) for axis, score in scores.items()},
        })
    if seen != set(range(1, 10)):
        raise ValueError("Faltan cruces de la red")
    return {"decisions": decisions}


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    entrada = parser.add_mutually_exclusive_group(required=True)
    # Godot usa --input-file: en Windows, al pasar el JSON como argumento, el sistema
    # le quita las comillas internas y Python recibe un texto que ya no es JSON.
    entrada.add_argument("--input-file", help="Archivo UTF-8 con la instantánea de las nueve intersecciones")
    entrada.add_argument("--input-json", help="Instantánea como texto JSON; útil para probar desde una terminal")
    args = parser.parse_args()
    try:
        if args.input_file is not None:
            with open(args.input_file, encoding="utf-8") as archivo:
                texto = archivo.read()
        else:
            texto = args.input_json
        payload = json.loads(texto)
        if not isinstance(payload, dict):
            raise ValueError("La entrada debe ser un objeto JSON")
        print(json.dumps(plan(payload), separators=(",", ":"), allow_nan=False))
    except (json.JSONDecodeError, ValueError, OSError) as error:
        parser.error(str(error))


if __name__ == "__main__":
    main()
