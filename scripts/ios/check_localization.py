#!/usr/bin/env python3
"""Checks that every localization key the iOS app and Live Activity use exists
in ko, en, zh-Hans and ja, and that the tables hold the same keys and formats.

Keys are string literals with a known prefix in the Swift sources, plus the
families the core builds at runtime (ride moments, vehicle-check stages, trust
states, demo scenarios, milestones, map apps). Runs without Xcode.
"""
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parents[2]
IOS = ROOT / "apps/ios"
CORE = ROOT / "packages/transit-core/Sources/TapsoTransit"
PREFIXES = (
    "distance", "transfer", "a11y", "brand", "home", "search", "setup", "route", "boarding", "recap", "mapImport",
    "check", "ride", "count", "trust", "favorite", "demo", "end", "handoff", "common",
    "alert", "live_activity", "shortcut", "live", "share", "returnTrip", "rescue", "control", "autoStart", "stopNudge", "boardFirst", "feedback", "nightGuard", "settings",
)
LITERAL = re.compile(r'"((?:%s)\.[A-Za-z0-9_.]+)"' % "|".join(PREFIXES))
# `RideText.countKey("<key>", n)` also reads "<key>.one" for a count of one.
COUNT_KEY = re.compile(r'countKey\(\s*(?:[^()]*\?\s*)?"([^"]+)"(?:\s*:\s*"([^"]+)")?')
STRINGS_LINE = re.compile(r'^"((?:[^"\\]|\\.)*)"\s*=\s*"((?:[^"\\]|\\.)*)";\s*$')


def enum_cases(path: pathlib.Path, name: str) -> list[str]:
    source = path.read_text()
    body = re.search(r"enum %s\b[^{]*\{(.*?)\n\}" % name, source, re.S).group(1)
    return re.findall(r"^\s*case (\w+)", body, re.M)


SPECIFIER = re.compile(r"%(?:(\d+)\$)?[-+ 0#]*\d*(?:\.\d+)?(hh|h|ll|l|q|z|t|j)?([@dDuUxXoOfeEgGcCsSp%])")


def placeholders(value: str) -> list[str]:
    """The argument types a format string consumes, in argument order (`%1$@` counts as `@` in slot 1).
    A translation may reorder positional arguments but never change their number or types."""
    slots: dict[int, str] = {}
    position = 0
    for index, length, kind in SPECIFIER.findall(value):
        if kind == "%":
            continue
        position = int(index) if index else position + 1
        kind = {"D": "d", "u": "d", "U": "d", "i": "d"}.get(kind, kind)
        slots[position] = kind
    return [slots[slot] for slot in sorted(slots)]


def load(table: pathlib.Path) -> dict[str, str]:
    entries = {}
    for number, line in enumerate(table.read_text().splitlines(), 1):
        if not line.strip() or line.startswith("//") or (line.startswith("/*") and line.rstrip().endswith("*/")):
            continue
        match = STRINGS_LINE.match(line)
        if not match:
            sys.exit(f"{table}:{number}: not a strings entry: {line}")
        if match.group(1) in entries:
            sys.exit(f"{table}:{number}: duplicate key {match.group(1)}")
        entries[match.group(1)] = match.group(2)
    return entries


def main() -> int:
    used = set()
    # The core names copy keys as string literals too (`RideGuidance` builds
    # "ride.predicted.*" and "ride.waiting.*"); reading only its enums reported
    # those as unused, inviting a deletion that would put raw keys on screen.
    for path in list(IOS.rglob("*.swift")) + list(CORE.rglob("*.swift")):
        if "/Tests/" in str(path):
            continue
        source = path.read_text()
        used.update(LITERAL.findall(source))
        for keys in COUNT_KEY.findall(source):
            used.update(f"{key}.one" for key in keys if key)

    moments = enum_cases(CORE / "RideGuidance.swift", "RideMoment")
    for moment in moments:
        used.update({f"ride.{moment}.headline", f"ride.{moment}.detail", f"ride.{moment}.eyebrow"})
        if moment != "riding":
            used.add(f"ride.{moment}.compact")
    for stage in enum_cases(CORE / "VehicleCheck.swift", "VehicleCheckStage"):
        used.update({f"check.{stage}.headline", f"check.{stage}.detail"})
    # Kept only as the marketing site's copy source: apps/web/src/demo/rideCopy.ts quotes
    # them (its preview still draws a trust badge) and a web test requires each quoted key
    # to exist here. The app itself no longer shows them (TrustBadge removed 2026-11-10).
    for status in enum_cases(CORE / "RideGuidance.swift", "VehicleIdentityStatus"):
        used.add(f"trust.vehicle.{status}")
    for status in enum_cases(CORE / "RideGuidance.swift", "DataLinkStatus"):
        used.add(f"trust.data.{status}")
    for milestone in enum_cases(CORE / "RideGuidance.swift", "RideMilestone"):
        used.update({f"alert.{milestone}.title", f"alert.{milestone}.body"})
    for scenario in enum_cases(CORE / "DemoCatalog.swift", "DemoRideScenario"):
        used.add(f"demo.scenario.{scenario}")
    for app in enum_cases(CORE / "MapHandoff.swift", "MapApp"):
        used.add(f"handoff.failed.{app}")
    # `SharedPlaceCard`: "mapImport.source." + `SharedPlaceSource.rawValue`.
    for source in enum_cases(CORE / "SharedPlace.swift", "SharedPlaceSource"):
        used.add(f"mapImport.source.{source}")
    # `TransitAPIFailure.copyKey` + ".title" / ".body", built at runtime.
    failures = re.findall(r'case \.(\w+): "(\w+)"', (CORE / "TransitAPIModels.swift").read_text())
    if not failures:
        sys.exit("no TransitAPIFailure names found in TransitAPIModels.swift")
    for case, name in failures:
        if case != name:
            sys.exit(f"TransitAPIFailure.{case} names itself {name}")
        used.update({f"live.error.{name}.title", f"live.error.{name}.body"})
    # Prefixes built by concatenation in Swift, not literal keys themselves.
    used.add("mapImport.title")  # Required by the cross-surface consistency check below.
    used -= {"trust.vehicle.", "trust.data.", "demo.scenario.", "handoff.failed.", "alert.", "mapImport.source."}
    used = {key for key in used if not key.endswith(".")}

    # Korean is the source; every shipped language must carry exactly its keys and formats.
    languages = ("ko", "en", "zh-Hans", "ja")
    tables = {name: load(IOS / f"Resources/{name}.lproj/Localizable.strings") for name in languages}
    infos = {name: load(IOS / f"Resources/{name}.lproj/InfoPlist.strings") for name in languages}
    ko = tables["ko"]
    problems = []
    for key in sorted(used):
        for name, table in tables.items():
            if key not in table:
                problems.append(f"missing in {name}: {key}")
    for name, table in tables.items():
        if name == "ko":
            continue
        for key in sorted(set(ko) ^ set(table)):
            problems.append(f"only in {'ko' if key in ko else name}: {key}")
        for key in sorted(set(ko) & set(table)):
            if placeholders(ko[key]) != placeholders(table[key]):
                problems.append(f"format arguments differ: {key}: ko {placeholders(ko[key])} {name} {placeholders(table[key])}")
        # The permission prompts iOS shows: same keys in every language.
        for key in sorted(set(infos["ko"]) ^ set(infos[name])):
            problems.append(f"InfoPlist.strings only in {'ko' if key in infos['ko'] else name}: {key}")
    # V6 K1: Home, the import navigation title and share extension instruction use one name.
    for name, table in tables.items():
        title = table.get("home.mapImport.title")
        if not title or table.get("mapImport.title") != title or title not in table.get("share.copied.body", ""):
            problems.append(f"map import name differs in {name}")
    for name in languages:
        for label, table in ((name, tables[name]), (f"{name} InfoPlist", infos[name])):
            for key, value in table.items():
                if not value.strip():
                    problems.append(f"empty in {label}: {key}")
                if "\u202f" in value or "\u00a0" in value:
                    problems.append(f"nonstandard space in {label}: {key}")
    unused = sorted(set(ko) - used)
    if problems:
        print("\n".join(problems))
        return 1
    print(f"localization ok ({', '.join(languages)}): {len(used)} keys used, {len(ko)} per table" + (f", unused: {', '.join(unused)}" if unused else ""))
    return 0


if __name__ == "__main__":
    sys.exit(main())
