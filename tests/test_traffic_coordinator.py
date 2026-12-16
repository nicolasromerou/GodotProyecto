#!/usr/bin/env python3
"""Focused tests for the local traffic-priority planner."""
import json
import os
import subprocess
import sys
import tempfile
import unittest

from tools.traffic_coordinator import plan

SCRIPT = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "tools", "traffic_coordinator.py")


def junction(identifier, counts=None, queues=None, wait=None, downstream=None, bus_counts=None, **extra):
    return {
        "id": identifier,
        "counts": counts or [0, 0, 0, 0],
        "queues": queues or [0, 0, 0, 0],
        "wait": wait or [0, 0, 0, 0],
        "downstream_queues": downstream or [0, 0, 0, 0],
        "bus_counts": bus_counts or [0, 0, 0, 0],
        "sensors_online": True,
        "fallback": False,
        **extra,
    }


class TrafficCoordinatorTests(unittest.TestCase):
    def network(self, first, **overrides):
        junctions = [first] + [junction(index) for index in range(2, 10)]
        if overrides:
            junctions[0].update(overrides)
        return {"junctions": junctions}

    def test_selects_axis_with_larger_stopped_queue(self):
        result = plan(self.network(junction(1, queues=[1, 4, 0, 0])))
        self.assertEqual(result["decisions"][0]["priority"], "EW")

    def test_waiting_time_prevents_starvation(self):
        result = plan(self.network(junction(1, counts=[2, 2, 0, 0], wait=[0, 30, 0, 0])))
        self.assertEqual(result["decisions"][0]["priority"], "EW")

    def test_avoids_downstream_gridlock_when_alternative_exists(self):
        result = plan(self.network(junction(1, queues=[3, 2, 0, 0], downstream=[0, 5, 0, 0])))
        self.assertEqual(result["decisions"][0]["priority"], "NS")

    def test_keeps_previous_axis_when_scores_are_close(self):
        result = plan(self.network(junction(1, counts=[2, 2.1, 0, 0], previous_axis="NS")))
        self.assertEqual(result["decisions"][0]["priority"], "NS")

    def test_prioritizes_bus_before_shorter_waiting_queue(self):
        result = plan(self.network(junction(
            1,
            counts=[8, 0, 0, 1],
            queues=[6, 0, 0, 1],
            wait=[5, 0, 0, 2],
            bus_counts=[0, 0, 0, 1],
            previous_axis="NS",
        )))
        decision = result["decisions"][0]
        self.assertEqual(decision["priority"], "EW")
        self.assertIn("bus", decision["reason"])

    def test_long_wait_can_preempt_bus_to_prevent_starvation(self):
        result = plan(self.network(junction(
            1,
            counts=[2, 0, 0, 1],
            queues=[2, 0, 0, 1],
            wait=[30, 0, 0, 0],
            bus_counts=[0, 0, 0, 1],
        )))
        self.assertEqual(result["decisions"][0]["priority"], "NS")

    def test_empty_or_unhealthy_cross_does_not_receive_priority(self):
        data = self.network(junction(1))
        data["junctions"][1]["sensors_online"] = False
        decisions = plan(data)["decisions"]
        self.assertEqual(decisions[0]["priority"], "")
        self.assertEqual(decisions[0]["reason"], "sin demanda; esperar en rojo")
        self.assertEqual(decisions[1]["priority"], "")

    def test_rejects_malformed_or_unsafe_input(self):
        with self.assertRaises(ValueError):
            plan([])
        with self.assertRaises(ValueError):
            plan({"junctions": []})
        with self.assertRaises(ValueError):
            plan(self.network(junction(1, counts=[float("nan"), 0, 0, 0])))
        duplicate = self.network(junction(1))
        duplicate["junctions"][1]["id"] = 1
        with self.assertRaises(ValueError):
            plan(duplicate)
        with self.assertRaises(ValueError):
            plan(self.network(junction(1, previous_axis=[])))


    def test_reads_input_file_as_godot_sends_it(self):
        # Es el camino que usa la demo: la instantánea va en un archivo UTF-8.
        payload = self.network(junction(1, queues=[3, 0, 3, 0]))
        with tempfile.TemporaryDirectory() as folder:
            path = os.path.join(folder, "entrada.json")
            with open(path, "w", encoding="utf-8") as archivo:
                json.dump(payload, archivo)
            result = subprocess.run([sys.executable, SCRIPT, "--input-file", path], capture_output=True, text=True, check=False)
        self.assertEqual(result.returncode, 0, result.stderr)
        decisions = json.loads(result.stdout)["decisions"]
        self.assertEqual(len(decisions), 9)
        self.assertEqual(decisions[0]["priority"], "NS")

    def test_missing_input_file_is_reported(self):
        result = subprocess.run([sys.executable, SCRIPT, "--input-file", os.path.join(tempfile.gettempdir(), "no-existe-fti.json")], capture_output=True, text=True, check=False)
        self.assertEqual(result.returncode, 2)

    def test_dispatches_solo_approach_before_opposite_heavy_jam(self):
        # Escenario: 8 vehículos en Oeste (índice 3) y 1 vehículo solo en Este (índice 1).
        result = plan(self.network(junction(1, counts=[0, 1, 0, 8], queues=[0, 1, 0, 8], wait=[0, 2, 0, 5])))
        decision = result["decisions"][0]
        self.assertEqual(decision["priority"], "E")
        self.assertIn("despacho rápido", decision["reason"])

    def test_dispatches_solo_approach_before_perpendicular_heavy_jam(self):
        # Escenario: 8 vehículos en Oeste y 1 vehículo solo en Norte.
        result = plan(self.network(junction(1, counts=[1, 0, 0, 8], queues=[1, 0, 0, 8], wait=[2, 0, 0, 5])))
        decision = result["decisions"][0]
        self.assertEqual(decision["priority"], "N")
        self.assertIn("despacho rápido", decision["reason"])

    def test_protects_left_turns_when_opposite_approaches_are_busy(self):
        result = plan(self.network(junction(
            1,
            counts=[4, 0, 4, 0],
            queues=[3, 0, 3, 0],
            left_turn_counts=[2, 0, 0, 0],
        )))
        decision = result["decisions"][0]
        self.assertEqual(decision["priority"], "N")
        self.assertIn("giro izquierda", decision["reason"])

    def test_night_mode_prioritizes_earliest_arrival_and_stays_red_when_empty(self):
        empty = plan(self.network(junction(1, night_mode=True)))
        self.assertEqual(empty["decisions"][0]["priority"], "")
        self.assertIn("nocturno", empty["decisions"][0]["reason"])
        # Oeste llegó primero (wait=6s), Norte llegó después con más autos (wait=2s):
        # en modo nocturno debe pasar primero Oeste por orden de llegada.
        arrivals = plan(self.network(junction(
            1,
            counts=[2, 0, 0, 1],
            queues=[2, 0, 0, 1],
            wait=[2, 0, 0, 6],
            night_mode=True,
        )))
        self.assertEqual(arrivals["decisions"][0]["priority"], "W")
        self.assertIn("llegada", arrivals["decisions"][0]["reason"])

    def test_emergency_vehicle_overrides_heavy_traffic_and_buses(self):
        result = plan(self.network(junction(
            1,
            counts=[8, 0, 0, 1],
            queues=[8, 0, 0, 1],
            wait=[20, 0, 0, 1],
            bus_counts=[2, 0, 0, 0],
            emergency_counts=[0, 0, 0, 1],
        )))
        decision = result["decisions"][0]
        self.assertEqual(decision["priority"], "W")
        self.assertIn("emergencia", decision["reason"])


if __name__ == "__main__":
    unittest.main()
