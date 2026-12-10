#!/usr/bin/env python3
import argparse
from collections import defaultdict
from dataclasses import dataclass
from pathlib import Path
import sys
import time
from typing import Optional

OUTPUT_FOLDER = Path(r".\inc")
SELF_SORT_FILENAME = "subroutines.i"

ADDRESS_RANGES: list[tuple[int, int, str]] = [
    (0x00000000, 0x000004FF, "os_0.i"),
    (0x00000500, 0x00003FFF, "os_1.i"),
    (0x00004000, 0x00005FFF, "eeprom_0.i"),
    (0x00006000, 0x00007FFF, "eeprom_1.i"),
    (0x00008000, 0x00012DFF, "engine_calibration.i"),
    (0x00012E00, 0x000169FF, "engine_diagnostic.i"),
    (0x00016A00, 0x0001B9FF, "transmission_calibration.i"),
    (0x0001BA00, 0x0001C2FF, "transmission_diagnostic.i"),
    (0x0001C300, 0x0001D07F, "fuel.i"),
    (0x0001D080, 0x0001D9FF, "vehicle.i"),
    (0x0001DA00, 0x0001DAFF, "speedometer.i"),
    (0x00020000, 0x0007FFFF, "os_2.i"),
    (0x00FF0000, 0x00FFFFFF, "physical_ram.i"),
    (0xFFFF0000, 0xFFFFFFFF, "ram.i"),
]


@dataclass
class EquEntry:
    name: str
    value: int
    raw_value: str
    comment: Optional[str]


def parse_vasm_number(raw: str) -> Optional[int]:
    cleaned = raw.replace("_", "")
    try:
        if cleaned.startswith("$"):
            return int(cleaned[1:], 16)
        if cleaned.lower().startswith("0x"):
            return int(cleaned[2:], 16)
        if cleaned.startswith("%"):
            return int(cleaned[1:], 2)
        if cleaned.startswith("@"):
            return int(cleaned[1:], 8)
        return int(cleaned, 10)
    except ValueError:
        return None


def format_vasm_number(raw: str) -> str:
    if raw.startswith("$"):
        return f"${raw[1:].upper()}"
    if raw.lower().startswith("0x"):
        return f"{raw[:2]}{raw[2:].upper()}"
    return raw


def parse_equ_line(line: str) -> Optional[EquEntry]:
    if ";" in line:
        code_part, comment_part = line.split(";", 1)
    else:
        code_part, comment_part = line, None

    code_part = code_part.strip()
    if not code_part:
        return None

    parts = code_part.split()
    if len(parts) != 3 or parts[1].lower() != "equ":
        return None

    name, _, raw_value = parts
    value = parse_vasm_number(raw_value)
    if value is None:
        return None

    return EquEntry(
        name=name,
        value=value,
        raw_value=raw_value,
        comment=comment_part,
    )


def resolve_target_filename(address: int) -> str:
    for start, end, filename in ADDRESS_RANGES:
        if start <= address <= end:
            return filename
    return "other.i"


def format_equ_lines(entries: list[EquEntry]) -> list[str]:
    sorted_entries = sorted(entries, key=lambda e: (e.value, e.name))

    min_col = 60
    max_name_len = max((len(e.name) for e in sorted_entries), default=0)
    align_col = max(min_col, max_name_len + 4)

    lines: list[str] = []
    for entry in sorted_entries:
        formatted_value = format_vasm_number(entry.raw_value)
        if entry.comment is not None:
            formatted = f"{entry.name:<{align_col}}equ {formatted_value} ;{entry.comment}"
        else:
            formatted = f"{entry.name:<{align_col}}equ {formatted_value}"
        lines.append(formatted)

    return lines


def format_block(entries: list[EquEntry], line_ending: str = "\n") -> str:
    lines = format_equ_lines(entries)
    return line_ending.join(lines) + line_ending if lines else ""


def sort_vasm_equ_blocks_in_place(content: str, line_ending: str = "\n") -> str:
    output_lines: list[str] = []
    current_block: list[EquEntry] = []

    for line in content.splitlines():
        entry = parse_equ_line(line)
        if entry is not None:
            current_block.append(entry)
        else:
            if current_block:
                output_lines.extend(format_equ_lines(current_block))
                current_block.clear()
            output_lines.append(line)

    if current_block:
        output_lines.extend(format_equ_lines(current_block))
        current_block.clear()

    result = line_ending.join(output_lines)
    if content.endswith(("\r\n", "\n")):
        result += line_ending
    return result


def get_table_filenames() -> list[str]:
    filenames = list(dict.fromkeys(filename for _, _, filename in ADDRESS_RANGES))
    if "other.i" not in filenames:
        filenames.append("other.i")
    return [name for name in filenames if name != SELF_SORT_FILENAME]


def collect_entries_from_folder(folder: Path) -> tuple[dict[str, list[EquEntry]], str]:
    routed: dict[str, list[EquEntry]] = defaultdict(list)
    detected_ending = "\n"

    for filename in get_table_filenames():
        file_path = folder / filename
        if not file_path.is_file():
            continue

        with file_path.open("r", encoding="utf-8", newline="") as f:
            content = f.read()

        if "\r\n" in content:
            detected_ending = "\r\n"

        for line in content.splitlines():
            entry = parse_equ_line(line)
            if entry is not None:
                target_file = resolve_target_filename(entry.value)
                routed[target_file].append(entry)

    return routed, detected_ending


def sync_subroutines_file(folder: Path) -> None:
    subroutines_path = folder / SELF_SORT_FILENAME
    if not subroutines_path.is_file():
        return

    with subroutines_path.open("r", encoding="utf-8", newline="") as f:
        content = f.read()

    line_ending = "\r\n" if "\r\n" in content else "\n"
    sorted_content = sort_vasm_equ_blocks_in_place(content, line_ending)

    if sorted_content != content:
        with subroutines_path.open("w", encoding="utf-8", newline="") as out_f:
            out_f.write(sorted_content)
        print(f"Sorted in place -> {subroutines_path}")


def sync_folder_once(folder: Path = OUTPUT_FOLDER) -> None:
    try:
        folder.mkdir(parents=True, exist_ok=True)
        sync_subroutines_file(folder)

        routed_entries, line_ending = collect_entries_from_folder(folder)

        for filename in get_table_filenames():
            target_path = folder / filename
            entries = routed_entries.get(filename, [])
            rendered = format_block(entries, line_ending)

            existing = ""
            if target_path.is_file():
                with target_path.open("r", encoding="utf-8", newline="") as in_f:
                    existing = in_f.read()

            if rendered == existing:
                continue

            if not entries and not target_path.exists():
                continue

            with target_path.open("w", encoding="utf-8", newline="") as out_f:
                out_f.write(rendered)
            print(f"Updated {len(entries):>4} entries -> {target_path}")
    except OSError as err:
        print(f"Error syncing '{folder}': {err}", file=sys.stderr)


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Keep vasm .i address files sorted, uppercased, and routed by address range."
    )
    parser.add_argument(
        "--interval",
        type=float,
        default=0.0,
        help="Polling interval in seconds for continuous background mode (0 runs once and exits).",
    )
    return parser.parse_args()


def main() -> None:
    args = parse_args()

    if args.interval <= 0:
        sync_folder_once(OUTPUT_FOLDER)
        return

    print(f"Watching '{OUTPUT_FOLDER}' every {args.interval:g}s (Ctrl+C to stop)...")
    try:
        while True:
            sync_folder_once(OUTPUT_FOLDER)
            time.sleep(args.interval)
    except KeyboardInterrupt:
        print("\nStopped background sync.")


if __name__ == "__main__":
    main()