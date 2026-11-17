#!/usr/bin/env python3
"""Compare stable FPGA self-test results with the VCS18 functional core."""
import argparse
import json
from collections import Counter
from pathlib import Path


def parse(path, completion):
    lines = path.read_text().splitlines()
    if not any(line.startswith(completion) for line in lines):
        raise ValueError(f"Missing completion record in {path}")
    return [dict(field.split("=", 1) for field in line.split()[1:])
            for line in lines if line.startswith("PROTO case=")]


def key(row):
    return tuple(int(row[name]) for name in ("case", "profile", "fault"))


def compare(reference, board, historical, repeat, suite):
    labels = {
        "verdict", "error", "step", "cpu", "fetch", "wb", "beats", "ack", "checks",
        "cycles", "addr", "exp", "act", "fault_fired", "bus_id", "beat",
    }
    by_case = {}
    for row in reference:
        signature = {label: row[label].lower() for label in labels}
        if by_case.setdefault(key(row), signature) != signature:
            raise ValueError(f"VCS18 reported unstable results for {key(row)}")

    if suite == "visibility":
        required = Counter((case, profile, 0) for case in (10, 11, 12) for profile in (0, 1))
    elif historical:
        required = Counter({(6, profile, 0): 1 for profile in range(3)})
    else:
        required = Counter({(case, 0, 0): repeat for case in range(1, 10)})
        required.update((case, profile, 0) for profile in (1, 2) for case in (2, 4, 6))
        required.update([(1, 0, 1), (1, 0, 2), (6, 0, 0)])
    if Counter(map(key, board)) != required or set(by_case) != set(required):
        raise ValueError("VCS18 or FPGA case matrix differs from the requested suite")

    previous_run = 0
    for row in board:
        run = int(row["run"])
        if run != (previous_run + 1) % 256:
            raise ValueError(f"Out-of-order or stale FPGA run ID: {run}")
        previous_run = run
        expected = by_case[key(row)]
        for label, expected_value in expected.items():
            if row[label].lower() != expected_value:
                raise ValueError(f"Run {run}, {key(row)}, {label}: "
                                 f"VCS18={expected_value}, FPGA={row[label]}")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("simulation", type=Path)
    parser.add_argument("board", type=Path)
    parser.add_argument("--variant", choices=("fixed", "old"), required=True)
    parser.add_argument("--repeat", type=int, default=1)
    parser.add_argument("--suite", choices=("p0", "visibility"), default="p0")
    args = parser.parse_args()
    if args.suite == "visibility" and (args.variant != "fixed" or args.repeat != 1):
        parser.error("visibility requires --variant fixed and --repeat 1")
    reference = parse(args.simulation, "PROTO_SIM_PASS ")
    board = parse(args.board, "PROTO_BOARD_PASS ")
    compare(reference, board, args.variant == "old", args.repeat, args.suite)
    print(json.dumps({"passed": True, "variant": args.variant, "compared_runs": len(board), "suite": args.suite,
                      "simulation": str(args.simulation), "board": str(args.board)}, indent=2))


if __name__ == "__main__":
    main()
