#!/usr/bin/env python3
"""Render small, source-faithful S3 H1/H2 VCD evidence windows.

The parser intentionally uses only the Python standard library.  It does not
invent samples after the VCD ends: window endpoints are clipped to the last
timestamp present in the VCD, and every displayed value comes from a VCD value
change (or the last such value before a real window boundary).
"""

from __future__ import annotations

import argparse
import csv
import html
import json
import math
import re
import sys
from dataclasses import dataclass, field
from pathlib import Path
from typing import Dict, Iterable, List, Optional, Sequence, Tuple


@dataclass
class Change:
    time_fs: int
    value: str


@dataclass
class Signal:
    path: str
    width: int
    code: str
    changes: List[Change] = field(default_factory=list)


@dataclass
class Marker:
    label: str
    time_ps: int
    kind: str


TIME_UNITS_FS = {
    "s": 1_000_000_000_000_000,
    "ms": 1_000_000_000_000,
    "us": 1_000_000_000,
    "ns": 1_000_000,
    "ps": 1_000,
    "fs": 1,
}


H1_SIGNALS = [
    ("clk", "dc_top.clk"),
    ("CacheRW", "dc_top.vif.CacheRW"),
    ("CacheEn", "dc_top.dut.CacheEn"),
    ("write set", "dc_top.dut.CacheSetData"),
    ("read set", "dc_top.dut.CacheSetTag"),
    ("SetDirtyWay", "dc_top.dut.CacheWays[0].SetDirtyWay"),
    ("dirty_s", "dc_top.dirty_s"),
    ("Dirty way0", "dc_top.dut.CacheWays[0].Dirty"),
]

H2_SIGNALS = [
    ("clk", "dc_top.clk"),
    ("Stall", "dc_top.vif.Stall"),
    ("PAdr", "dc_top.vif.PAdr"),
    ("NextSet", "dc_top.vif.NextSet"),
    ("CacheEn", "dc_top.dut.CacheEn"),
    ("LRU read set", "dc_top.dut.CacheSetLRU"),
    ("CurrLRU", "dc_top.history_curr"),
    ("NextLRU", "dc_top.history_next"),
    ("LRUMemory[S]", "dc_top.history_s"),
]


def parse_timescale(text: str) -> int:
    match = re.search(r"\$timescale\s+([^$]+?)\s+\$end", text, re.S)
    if not match:
        return 1_000  # VCDs emitted by the project are in ps when omitted.
    compact = re.sub(r"\s+", "", match.group(1)).lower()
    unit = re.match(r"(?:1|10|100)(s|ms|us|ns|ps|fs)$", compact)
    if not unit:
        raise ValueError(f"Unsupported VCD timescale: {match.group(1)!r}")
    number = int(re.match(r"(1|10|100)", compact).group(1))
    return number * TIME_UNITS_FS[unit.group(1)]


def norm_path(path: str) -> str:
    # Escaped VCD identifiers can contain a trailing space before $end.
    return re.sub(r"\s+", "", path.replace("\\", "")).strip(".")


def parse_vcd(path: Path) -> Tuple[int, int, Dict[str, Signal]]:
    text = path.read_text(encoding="utf-8", errors="replace")
    unit_fs = parse_timescale(text)
    lines = text.splitlines()
    scope: List[str] = []
    signals: Dict[str, Signal] = {}
    by_code: Dict[str, Signal] = {}
    header_done = False
    now = 0
    last_time = 0
    var_re = re.compile(r"\$var\s+\S+\s+(\d+)\s+(\S+)\s+(.+?)\s+\$end")

    for line in lines:
        stripped = line.strip()
        if not header_done:
            if stripped.startswith("$scope"):
                parts = stripped.split()
                if len(parts) >= 3:
                    scope.append(parts[2])
            elif stripped.startswith("$upscope"):
                if scope:
                    scope.pop()
            elif stripped.startswith("$var"):
                match = var_re.match(stripped)
                if not match:
                    continue
                width = int(match.group(1))
                code = match.group(2)
                name = match.group(3).strip().split()[0]
                full = ".".join(scope + [name])
                signal = Signal(full, width, code)
                signals[norm_path(full)] = signal
                by_code[code] = signal
            elif stripped.startswith("$enddefinitions"):
                header_done = True
            continue

        if not stripped or stripped.startswith("$"):
            continue
        if stripped.startswith("#"):
            try:
                now = int(stripped[1:])
                last_time = max(last_time, now)
            except ValueError:
                pass
            continue
        if stripped[0] in "01xXzZ" and len(stripped) >= 2:
            value, code = stripped[0], stripped[1:].strip()
        elif stripped[0] in "bBrRxXzZ":
            parts = stripped.split()
            if len(parts) != 2:
                continue
            value, code = parts[0][1:], parts[1]
        else:
            continue
        signal = by_code.get(code)
        if signal is not None:
            signal.changes.append(Change(now * unit_fs, value.lower()))

    if not signals:
        raise ValueError(f"No VCD variables found in {path}")
    for signal in signals.values():
        signal.changes = collapse_changes(signal.changes)
    return unit_fs, last_time * unit_fs, signals


def choose_signal(signals: Dict[str, Signal], wanted: str) -> Signal:
    target = norm_path(wanted)
    exact = signals.get(target)
    if exact is not None:
        return exact
    candidates = [sig for key, sig in signals.items()
                  if key.endswith("." + target) or key.endswith(target)]
    if len(candidates) == 1:
        return candidates[0]
    if not candidates:
        near = [key for key in signals if target.split(".")[-1] in key]
        hint = "; nearby=" + ", ".join(sorted(near)[:6]) if near else ""
        raise KeyError(f"VCD signal not found: {wanted}{hint}")
    raise KeyError(f"VCD signal is ambiguous: {wanted}: " +
                   ", ".join(sig.path for sig in candidates))


def parse_log(path: Path, bug: str, mode: str) -> Tuple[int, int, List[Marker]]:
    text = path.read_text(encoding="utf-8", errors="replace")
    markers: List[Marker] = []
    if bug == "h1":
        trigger = re.search(r"DC_H1_TRIGGER\s+t=(\d+)(?:\s+scope=([^\s]+))?", text)
        if not trigger:
            raise ValueError("log has no DC_H1_TRIGGER t=<ps> marker")
        start_ps = int(trigger.group(1))
        markers.append(Marker("H1 trigger", start_ps, "trigger"))
        if mode == "mutation":
            fatal = re.search(r"assert_dirty_same_set_forward: started at \d+ps failed at (\d+)ps", text)
            if fatal:
                markers.append(Marker("mutation fatal", int(fatal.group(1)), "fatal"))
        return start_ps, start_ps, markers

    holds = [int(x) for x in re.findall(r"DC_H2_HOLD\s+t=(\d+)", text)]
    release = re.search(r"DC_H2_RELEASE\s+t=(\d+)\s+set=(\d+)", text)
    if not holds:
        raise ValueError("log has no DC_H2_HOLD t=<ps> markers")
    if not release:
        raise ValueError("log has no DC_H2_RELEASE t=<ps> set=... marker")
    release_ps = int(release.group(1))
    first_ps = min(holds)
    for index, hold_ps in enumerate(sorted(holds[:3]), 1):
        markers.append(Marker(f"HOLD {index}", hold_ps, "hold"))
    markers.append(Marker("release", release_ps, "release"))
    if mode == "mutation":
        fatal = re.search(r"assert_hit_history_write: started at \d+ps failed at (\d+)ps", text)
        if not fatal:
            raise ValueError("H2 mutation log lacks the actual SVA failure time")
        markers.append(Marker("SVA detects",int(fatal.group(1)),"fatal"))
    return first_ps, release_ps, markers


def value_at(changes: Sequence[Change], time_fs: int) -> str:
    value = "x"
    for change in changes:
        if change.time_fs > time_fs:
            break
        value = change.value
    return value


def collapse_changes(changes: Sequence[Change]) -> List[Change]:
    """Keep the final settled value for each VCD timestamp.

    VCDs commonly contain several delta-cycle updates at one timestamp.  The
    source order is meaningful: the last record is the settled value seen by
    the next timestamp.  This also removes zero-length waveform segments.
    """
    collapsed: List[Change] = []
    for change in changes:
        if collapsed and collapsed[-1].time_fs == change.time_fs:
            collapsed[-1] = change
        else:
            collapsed.append(change)
    return collapsed


def changes_in_window(signal: Signal, start_fs: int, end_fs: int) -> List[Change]:
    out: List[Change] = []
    if not signal.changes:
        return out
    before = value_at(signal.changes, start_fs)
    out.append(Change(start_fs, before))
    out.extend(change for change in signal.changes
               if start_fs < change.time_fs <= end_fs)
    return collapse_changes(out)


def value_display(value: str, width: int) -> str:
    value = value.lower()
    if width == 1:
        return value
    if any(ch in value for ch in "xz"):
        return "b" + value
    if width <= 4:
        return "b" + value.zfill(width)
    try:
        return "0x" + format(int(value, 2), "x")
    except ValueError:
        return "b" + value


def bit_value(value: str) -> Optional[int]:
    value = value[-1:].lower()
    return 1 if value == "1" else 0 if value == "0" else None


def rising_edges(signal: Signal, start_fs: int, end_fs: int) -> List[int]:
    previous = bit_value(value_at(signal.changes, start_fs))
    result: List[int] = []
    for change in signal.changes:
        if change.time_fs <= start_fs or change.time_fs > end_fs:
            continue
        current = bit_value(change.value)
        if previous == 0 and current == 1:
            result.append(change.time_fs)
        previous = current
    return result


def ps_from_fs(time_fs: int) -> float:
    return time_fs / 1_000.0


def fmt_ps(time_fs: int) -> str:
    value = ps_from_fs(time_fs)
    return f"{value:.3f}".rstrip("0").rstrip(".")


def write_csv(path: Path, rows: Iterable[Tuple[float, str, str]]) -> None:
    with path.open("w", newline="", encoding="utf-8") as handle:
        handle.write("# same_timestamp_policy=last_record_wins\n")
        writer = csv.writer(handle)
        writer.writerow(["time_ps", "signal", "value"])
        for row in rows:
            writer.writerow(row)


def svg_escape(value: str) -> str:
    return html.escape(value, quote=True)


def render_svg(path: Path, title: str, lanes: List[Tuple[str, Signal, List[Change]]],
               start_fs: int, end_fs: int, markers: List[Marker]) -> None:
    width = 1260
    left, right = 210, 28
    # Reserve a little extra header room when several H2 markers are stacked.
    # This keeps the last marker label below the title/subtitle area.
    top, lane_h = 108 + max(0, len(markers) - 1) * 26, 50
    bottom = 46
    height = top + lane_h * len(lanes) + bottom
    plot_w = width - left - right
    duration = max(end_fs - start_fs, 1)

    def x(time_fs: int) -> float:
        return left + plot_w * (time_fs - start_fs) / duration

    chunks = [
        f'<svg xmlns="http://www.w3.org/2000/svg" width="{width}" height="{height}" '
        f'viewBox="0 0 {width} {height}">',
        '<rect width="100%" height="100%" fill="white"/>',
        '<style>text{font-family:monospace}.label{font-size:20px;fill:#18212b}'
        '.value{font-size:20px;fill:#112233}.grid{stroke:#d9e0e7;stroke-width:1}'
        '.lane{stroke:#edf0f3;stroke-width:1}.marker{stroke:#52606d;stroke-width:2}'
        '.marker.fatal{stroke:#c62828}.markertext{font-size:20px;fill:#334e68;font-weight:bold}'
        '.markertext.fatal{fill:#b71c1c}</style>',
        f'<text x="{left}" y="42" font-size="24" font-weight="bold">{svg_escape(title)}</text>',
        f'<text x="{left}" y="72" font-size="16">window {fmt_ps(start_fs)}..{fmt_ps(end_fs)} ps</text>',
    ]
    start_ps = math.ceil(start_fs / 1_000)
    end_ps = math.floor(end_fs / 1_000)
    span_ps = max(1, end_ps - start_ps)
    raw_step = max(1.0, span_ps / 8.0)
    magnitude = 10 ** math.floor(math.log10(raw_step))
    step_ps = next((int(base * magnitude) for base in (1, 2, 5, 10)
                    if base * magnitude >= raw_step), max(1, math.ceil(raw_step)))
    ticks_ps = list(range(start_ps, end_ps + 1, step_ps))
    if not ticks_ps:
        ticks_ps = [start_ps]
    if ticks_ps[-1] != end_ps and end_ps >= start_ps:
        ticks_ps.append(end_ps)
    for tick_index, tick_ps in enumerate(ticks_ps):
        tick = tick_ps * 1_000
        xpos = x(min(max(tick, start_fs), end_fs))
        chunks.append(f'<line class="grid" x1="{xpos:.2f}" y1="{top-14}" x2="{xpos:.2f}" y2="{height-bottom}"/>')
        if tick_index == 0:
            anchor, dx = "start", 2
        elif tick_index == len(ticks_ps) - 1:
            anchor, dx = "end", -2
        else:
            anchor, dx = "middle", 0
        chunks.append(f'<text x="{xpos+dx:.2f}" y="{height-13}" text-anchor="{anchor}" font-size="18">{tick_ps}</text>')
    for index, marker in enumerate(markers):
        time_fs = marker.time_ps * 1_000
        if time_fs < start_fs or time_fs > end_fs:
            continue
        xpos = x(time_fs)
        marker_class = "marker fatal" if marker.kind == "fatal" else "marker"
        text_class = "markertext fatal" if marker.kind == "fatal" else "markertext"
        chunks.append(f'<line class="{marker_class}" x1="{xpos:.2f}" y1="{top-18}" x2="{xpos:.2f}" y2="{height-bottom}"/>')
        label_x=min(xpos+4,width-10)
        label_anchor='end' if xpos>width-220 else 'start'
        chunks.append(f'<text class="{text_class}" x="{label_x:.2f}" y="{top-8-index*23}" text-anchor="{label_anchor}">{svg_escape(marker.label)} {marker.time_ps}ps</text>')

    colors = ["#245c9c", "#7a3e9d", "#147a55", "#a85d14", "#227c88", "#9a2e52", "#3f6f1f", "#5a4a9a", "#8e3e30"]
    for index, (label, signal, changes) in enumerate(lanes):
        y0 = top + index * lane_h
        ym = y0 + lane_h // 2
        chunks.append(f'<line class="lane" x1="0" y1="{y0+lane_h-1}" x2="{width}" y2="{y0+lane_h-1}"/>')
        chunks.append(f'<text class="label" x="12" y="{ym+7}">{svg_escape(label)}</text>')
        scalar = signal.width == 1
        if scalar:
            high, low = y0 + 10, y0 + 38
            points: List[str] = []
            previous = bit_value(changes[0].value) if changes else None
            current_y = high if previous == 1 else low
            points.append(f"{x(start_fs):.2f},{current_y}")
            for change in changes[1:]:
                xpos = x(change.time_fs)
                points.append(f"{xpos:.2f},{current_y}")
                current = bit_value(change.value)
                current_y = high if current == 1 else low
                points.append(f"{xpos:.2f},{current_y}")
            points.append(f"{x(end_fs):.2f},{current_y}")
            chunks.append(f'<polyline fill="none" stroke="{colors[index % len(colors)]}" stroke-width="3" points="{" ".join(points)}"/>')
        else:
            ybus = ym
            chunks.append(f'<line x1="{x(start_fs):.2f}" y1="{ybus}" x2="{x(end_fs):.2f}" y2="{ybus}" stroke="{colors[index % len(colors)]}" stroke-width="3"/>')
            for change_index, change in enumerate(changes):
                next_time = changes[change_index + 1].time_fs if change_index + 1 < len(changes) else end_fs
                segment_width = x(next_time) - x(change.time_fs)
                if next_time <= change.time_fs or segment_width <= 0:
                    continue
                if change_index > 0:
                    xpos = x(change.time_fs)
                    chunks.append(f'<line x1="{xpos:.2f}" y1="{ybus-12}" x2="{xpos:.2f}" y2="{ybus+12}" stroke="{colors[index % len(colors)]}" stroke-width="2"/>')
                # Put a bus value in the middle of its actual segment.  Very
                # narrow segments remain in CSV/JSON but are label-free.
                if segment_width >= 42:
                    midpoint = (x(change.time_fs) + x(next_time)) / 2
                    text = value_display(change.value, signal.width)
                    text_width = max(20, 12 * len(text))
                    if text_width <= segment_width - 6:
                        chunks.append(f'<text class="value" x="{midpoint:.2f}" y="{ybus-15}" text-anchor="middle">{svg_escape(text)}</text>')
    chunks.append('</svg>')
    path.write_text("\n".join(chunks), encoding="utf-8")


def main(argv: Optional[Sequence[str]] = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--vcd", required=True, type=Path)
    parser.add_argument("--log", required=True, type=Path)
    parser.add_argument("--bug", required=True, choices=["h1", "h2"])
    parser.add_argument("--mode", required=True, choices=["normal", "mutation"])
    parser.add_argument("--out", required=True, type=Path)
    args = parser.parse_args(argv)

    try:
        _, vcd_end_fs, all_signals = parse_vcd(args.vcd)
        window_start_ps, window_end_ps, markers = parse_log(args.log, args.bug, args.mode)
        if args.bug == "h1" and args.mode == "mutation" and not any(m.kind == "fatal" for m in markers):
            clk = choose_signal(all_signals, "dc_top.clk")
            trigger_fs = window_start_ps * 1_000
            next_edges = [edge for edge in rising_edges(clk, trigger_fs, vcd_end_fs) if edge > trigger_fs]
            if next_edges:
                markers.append(Marker("mutation fatal", int(ps_from_fs(next_edges[0])), "fatal"))
        if args.bug == "h1":
            start_fs = max(0, window_start_ps * 1_000 - 10_000)
            end_fs = min(vcd_end_fs, (window_end_ps + 20) * 1_000)
        else:
            start_fs = max(0, window_start_ps * 1_000 - 10_000)
            end_fs = min(vcd_end_fs, (window_end_ps + 15) * 1_000)
        if end_fs < start_fs:
            raise ValueError(f"empty real VCD window after clipping: {fmt_ps(start_fs)}..{fmt_ps(end_fs)} ps")
        spec = H1_SIGNALS if args.bug == "h1" else H2_SIGNALS
        lanes: List[Tuple[str, Signal, List[Change]]] = []
        for label, wanted in spec:
            signal = choose_signal(all_signals, wanted)
            lanes.append((label, signal, changes_in_window(signal, start_fs, end_fs)))
    except (OSError, ValueError, KeyError) as exc:
        print(f"render_s3_wave.py: error: {exc}", file=sys.stderr)
        return 2

    args.out.mkdir(parents=True, exist_ok=True)
    stem = f"s3_{args.bug}_{args.mode}"
    svg_path = args.out / f"{stem}.svg"
    csv_path = args.out / f"{stem}_window.csv"
    json_path = args.out / f"{stem}_window.json"
    title = f"S3 {args.bug.upper()} - {args.mode} - real VCD evidence"
    render_svg(svg_path, title, lanes, start_fs, end_fs, markers)

    csv_rows: List[Tuple[float, str, str]] = []
    json_lanes = []
    for label, signal, changes in lanes:
        json_changes = []
        for change in changes:
            time_ps = ps_from_fs(change.time_fs)
            display = value_display(change.value, signal.width)
            csv_rows.append((time_ps, label, display))
            json_changes.append({"time_ps": time_ps, "value": change.value, "display": display})
        json_lanes.append({"label": label, "source": signal.path, "width": signal.width, "changes": json_changes})
    write_csv(csv_path, csv_rows)
    payload = {
        "bug": args.bug,
        "mode": args.mode,
        "vcd": str(args.vcd),
        "log": str(args.log),
        "vcd_end_ps": ps_from_fs(vcd_end_fs),
        "timestamp_policy": "last_record_wins",
        "window_ps": {"start": ps_from_fs(start_fs), "end": ps_from_fs(end_fs)},
        "markers": [{"label": m.label, "time_ps": m.time_ps, "kind": m.kind} for m in markers],
        "lanes": json_lanes,
    }
    json_path.write_text(json.dumps(payload, indent=2) + "\n", encoding="utf-8")
    print(json.dumps({"svg": str(svg_path), "csv": str(csv_path), "json": str(json_path)}, indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
