#!/usr/bin/env python3
"""Compile directed case recipes and independent data expectations for the PL."""
import argparse
import json
from pathlib import Path

A, B, C, D, E = (0x1640 + way * 0x1000 for way in range(5))
OTHER = 0x80
VALUE = 0xD17D00D001020304
SECOND = 0xFE803010A5B6C7D8


def initial_word(address):
    return 0xA500000000000000 | (address << 16) | (address ^ 0x5AAA)


class Recipe:
    def __init__(self):
        self.words = {}
        self.steps = []

    def word(self, address):
        return self.words.get(address, initial_word(address))

    def push(self, op, address=0, expected=0, fetch=False, writebacks=(), **fields):
        self.steps.append(dict(op=op, address=address, expected=expected, fetch=fetch,
                               writebacks=list(writebacks), **fields))

    def load(self, address, fetch=False, writebacks=()):
        self.push("LOAD", address, self.word(address), fetch, writebacks)

    def store(self, address, data, mask=0xFF):
        self.push("STORE", address, data=data, mask=mask)
        old = bytearray(self.word(address).to_bytes(8, "little"))
        new = data.to_bytes(8, "little")
        for index in range(8):
            if mask & (1 << index):
                old[index] = new[index]
        self.words[address] = int.from_bytes(old, "little")

    def line(self, address):
        assert address % 64 == 0
        return dict(address=address, words=[self.word(address + index * 8) for index in range(8)])

    def clean(self, address, dirty=False, historical=False):
        self.push("CLEAN", address, writebacks=[self.line(address)] if dirty else [],
                  historical=self.line(address) if historical else None)

    def peek_line(self, address):
        for word in self.line(address)["words"]:
            self.push("PEEK", address, expected=word)
            address += 8


def recipes():
    cases = {}
    r = Recipe()
    r.load(A, fetch=True)
    r.load(A + 8)
    r.load(A + 56)
    cases[1] = r

    r = Recipe()
    r.load(A, fetch=True)
    r.store(A, VALUE)
    r.load(A)
    r.store(A + 8, SECOND, mask=0x04)
    r.load(A + 8)
    r.store(A + 8, VALUE, mask=0x18)
    r.load(A + 8)
    r.clean(A, dirty=True)
    r.peek_line(A)
    cases[2] = r

    for case_id in (3, 4):
        r = Recipe()
        r.load(A, fetch=True)
        if case_id == 4:
            r.store(A, VALUE)
            r.store(A + 56, SECOND)
        # Filling the remaining ways in order makes A the tree-PLRU victim.
        for address in (B, C, D):
            r.load(address, fetch=True)
        r.load(E, fetch=True, writebacks=[r.line(A)] if case_id == 4 else [])
        r.load(A, fetch=True)
        r.load(A + 56)
        if case_id == 4:
            r.peek_line(A)
        cases[case_id] = r

    r = Recipe()
    r.load(A, fetch=True)
    r.store(A, VALUE)
    r.clean(A, dirty=True)
    r.load(A)
    r.clean(A)
    r.peek_line(A)
    cases[5] = r

    r = Recipe()
    r.load(A, fetch=True)
    r.load(B, fetch=True)
    r.store(B, VALUE)
    r.clean(A, historical=True)
    r.load(A)
    r.load(B)
    r.clean(B, dirty=True)
    r.peek_line(A)
    r.peek_line(B)
    cases[6] = r

    r = Recipe()
    r.load(A, fetch=True)
    r.store(A, VALUE)
    r.push("FLUSH_LINE", A, writebacks=[r.line(A)])
    r.load(A, fetch=True)
    r.push("FLUSH_LINE", A)
    r.load(A, fetch=True)
    r.peek_line(A)
    cases[7] = r

    r = Recipe()
    r.load(A, fetch=True)
    r.push("INVAL", A)
    r.load(A, fetch=True)
    r.load(A + 56)
    cases[8] = r

    r = Recipe()
    r.push("FLUSH_ALL")
    r.load(A, fetch=True)
    r.load(OTHER, fetch=True)
    r.store(A, VALUE)
    r.store(OTHER, SECOND)
    # FLUSH_ALL walks sets in increasing index order.
    r.push("FLUSH_ALL", writebacks=[r.line(OTHER), r.line(A)])
    r.peek_line(A)
    r.peek_line(OTHER)
    r.push("FLUSH_ALL")
    cases[9] = r

    # S01: a requester bypassing the cache sees the store only after CLEAN.
    r = Recipe()
    r.load(A, fetch=True)
    r.store(A, VALUE)
    r.push("PEEK", A, expected=initial_word(A))
    r.clean(A, dirty=True)
    r.push("PEEK", A, expected=VALUE)
    r.load(A)
    cases[10] = r

    # S02: an external write leaves a valid clean cache copy stale until INVAL.
    r = Recipe()
    r.load(A, fetch=True)
    r.push("POKE", A, data=SECOND)
    r.load(A)
    r.push("INVAL", A)
    r.words[A] = SECOND
    r.load(A, fetch=True)
    r.push("PEEK", A, expected=SECOND)
    cases[11] = r

    # S03: FLUSH hands a dirty line to the external requester and ends cache ownership.
    r = Recipe()
    r.load(A, fetch=True)
    r.store(A, VALUE)
    r.push("FLUSH_LINE", A, writebacks=[r.line(A)])
    r.push("PEEK", A, expected=VALUE)
    r.push("POKE", A, data=SECOND)
    r.words[A] = SECOND
    r.load(A, fetch=True)
    r.push("PEEK", A, expected=SECOND)
    cases[12] = r
    return {case_id: recipe.steps for case_id, recipe in cases.items()}


def line_literal(line):
    return "512'h" + "".join(f"{word:016x}" for word in reversed(line["words"]))


def write_package(cases, path):
    lines = [
        "package dc_proto_vectors;",
        "  import dc_proto_pkg::*;",
        "  function automatic step_t case_step(input logic [3:0] case_id,",
        "                                     input logic [5:0] step_id,",
        "                                     input logic historical);",
        "    step_t s;",
        "    s = '0;",
        "    case ({case_id, step_id})",
    ]
    for case_id, steps in cases.items():
        for step_id, step in enumerate(steps):
            values = [
                f"s.op = OP_{step['op']};",
                f"s.address = 56'h{step['address']:x};",
            ]
            for field in ("expected", "data", "mask"):
                if step.get(field):
                    width = 8 if field == "mask" else 64
                    values.append(f"s.{field} = {width}'h{step[field]:x};")
            if step["fetch"]:
                values.append("s.fetch = 1'b1;")
            if step["writebacks"]:
                values.append(f"s.wb_count = 2'd{len(step['writebacks'])};")
                for index, line in enumerate(step["writebacks"]):
                    values.extend([f"s.wb_addr{index} = 56'h{line['address']:x};",
                                   f"s.wb_line{index} = {line_literal(line)};"])
            if line := step.get("historical"):
                values.extend([
                    "if (historical) begin",
                    "  s.wb_count = 2'd1;",
                    f"  s.wb_addr0 = 56'h{line['address']:x};",
                    f"  s.wb_line0 = {line_literal(line)};",
                    "end",
                ])
            lines.append(f"      10'd{case_id * 64 + step_id}: begin")
            lines.extend("        " + value for value in values)
            lines.append("      end")
    lines.extend(["      default: s.op = OP_END;", "    endcase", "    return s;",
                  "  endfunction", "endpackage"])
    path.write_text("\n".join(lines) + "\n")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("output", type=Path)
    opts = parser.parse_args()
    opts.output.mkdir(parents=True, exist_ok=True)
    cases = recipes()
    write_package(cases, opts.output / "dc_proto_vectors.sv")
    (opts.output / "cases.json").write_text(json.dumps(cases, indent=2) + "\n")


if __name__ == "__main__":
    main()
