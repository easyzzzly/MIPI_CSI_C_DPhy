"""Build isolated VCS R1 profiles and check boundary evidence. Python 3.9+."""
import argparse
import hashlib
import json
import os
import re
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass, replace
from pathlib import Path
from tempfile import mkdtemp

sys.path.insert(0, str(Path(__file__).resolve().parent / "golden"))
from r1_vectors import Intent, raw, stream, stress, write_vectors
from mipi_ref.csi2 import crc16

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "sim" / "r1"


@dataclass(frozen=True)
class Profile:
    phy: str
    n: int
    width: int
    direction: str

    @property
    def key(self):
        shape = f"P-{self.phy}{self.n}-{self.width:02}" if self.width else f"L-{self.phy}{self.n}"
        return f"{shape}-{self.direction}"

    @property
    def slots(self):
        return self.width // (8 if self.phy == "D" else 16)


def profiles():
    for phy, counts, widths in [("D", (1, 2, 4), (8, 16, 32)),
                                ("C", (1, 2, 3), (16, 32, 64))]:
        for n in counts:
            for w in (*widths, 0):
                for direction in ("TX", "RX"):
                    yield Profile(phy, n, w, direction)


def digest(path):
    h = hashlib.sha256()
    with path.open("rb") as f:
        for block in iter(lambda: f.read(1 << 20), b""):
            h.update(block)
    return h.hexdigest()


def save(path, record):
    path.write_text(json.dumps(record, indent=2, sort_keys=True) + "\n", encoding="utf-8")


def execute(command, directory, log, timeout):
    with (directory / log).open("w") as target:
        subprocess.run(command, cwd=directory, stdout=target, stderr=subprocess.STDOUT,
                       check=True, timeout=timeout)


def build(profile, root):
    r1 = ROOT / "env" / "r1"
    common = ROOT / "env" / "common"
    adapter = "ppi" if profile.width else profile.phy.lower() + "phy"
    files = [common / "mipi_csi_common_pkg.sv", r1 / "r1_types_pkg.sv",
             r1 / "r1_protocol_pkg.sv", r1 / f"r1_{adapter}.sv",
             r1 / "r1_agent_pkg.sv", ROOT / "tc/r1_stream_test.sv", ROOT / "th/r1_selftest.sv"]
    flags = ["+define+R1_SELFTEST", f"+define+R1_N={profile.n}",
             f"+define+R1_W={profile.width}"]
    if profile.width:
        flags.append("+define+R1_PPI_ONLY")
    if profile.phy == "C":
        flags.append("+define+R1_CPHY")
    pli = Path(os.environ["VERDI_HOME"]) / "share/PLI/VCS/LINUX64"
    cmd = [os.getenv("VCS", "vcs"), "-full64", "-sverilog", "-timescale=1ps/1ps",
           "-ntb_opts", "uvm-1.2", "-debug_access+all", "-kdb",
           "-P", str(pli / "verdi.tab"), str(pli / "pli.a"),
           f"+incdir+{common}", f"+incdir+{r1}", *flags, *map(str, files),
           "-top", "r1_selftest", "-o", "simv"]
    sources = {str(f.relative_to(ROOT)): digest(f) for f in
               {*files, *common.glob("*.sv*"), *r1.glob("*.svh")}}
    info = {"command": cmd, "sources": sources, "vcs_home": os.environ["VCS_HOME"]}
    fingerprint = hashlib.sha256(json.dumps(info, sort_keys=True).encode()).hexdigest()[:16]
    directory = root / "build" / fingerprint
    directory.mkdir(parents=True)
    save(directory / "build.json", info)
    execute(cmd, directory, "compile.log", 300)
    if not (directory / "simv").is_file():
        raise RuntimeError(f"no executable in {directory}")
    return directory


def scenario(p, variant, seed):
    if variant == "stress":
        return list(stress(p.phy, seed))
    if variant == "tails":
        limit = p.n * max(p.slots, 1) * (2 if p.phy == "C" else 1)
        return [Intent(0, 0x13, data=bytes(range(wc))) for wc in range(max(13, limit))]
    if variant == "length":
        sizes = (0, 1, 2, 255, 256, 4096, 4097, 65535)
        return [Intent(0, 0x13, data=bytes(k % 256 for k in range(wc))) for wc in sizes]
    if variant == "wide":
        return [Intent(0, 0, 1), raw(0, 10, (x % 1024 for x in range(1920))),
                Intent(0, 1, 1), Intent(0, 0, 2),
                raw(0, 12, (x % 4096 for x in range(4096))), Intent(0, 1, 2)]
    items = stream(p.phy)
    if variant in ("pixel", "crc"):
        # Change the transmitted data, never the independent original pixels.
        items[1] = replace(items[1], data=items[1].data[:-1] + b"\xe5",
                           stale_crc=variant == "crc")
    return items


def check_records(out, p, items):
    count = 0
    bins = set()
    first_ps, last_ps = None, 0
    with (out / "observed.txt").open() as f:
        for i, item in enumerate(items):
            rows = item.routes(p.phy, p.n)
            for lane, row in enumerate(rows):
                prefix = int(p.phy == "C" and p.direction == "RX")
                previous = 0
                for k, expected in enumerate(row):
                    sample = f.readline().split()
                    if len(sample) != 10 or sample[:4] != ["T", str(i), str(lane), str(k)]:
                        raise ValueError(f"missing token {i}:{lane}:{k}")
                    if p.width and tuple(map(int, sample[5:7])) != divmod(k + prefix, p.slots):
                        raise ValueError(f"bad coordinate {sample}")
                    actual = (65536 + int(sample[9])) if int(sample[7]) else int(sample[8], 16)
                    timestamp = int(sample[4])
                    if actual != expected or timestamp <= 0 or timestamp < previous:
                        raise ValueError(f"{sample}: expected {expected:#x} with timestamp")
                    previous = timestamp
                    first_ps = timestamp if first_ps is None else min(first_ps, timestamp)
                    last_ps = max(last_ps, timestamp)
                    if p.width and int(sample[7]):
                        bins.add(f"lane{lane}:S1_slot{sample[6]}")
                    count += 1
                if p.width:
                    # Use the last *observed* slot after proving compact order.
                    bins.add(f"lane{lane}:mask{(2 << int(sample[6]))-1:X}")
            packet = f.readline().split()
            if (len(packet) != 12 or packet[:4] != ["P", str(i), str(item.vc), str(item.dt)]
                    or int(packet[5]) != len(item.data) or int(packet[-1]) != item.stale_crc):
                raise ValueError(f"bad packet {i}: {packet}")
            if item.stale_crc and [int(v, 16) for v in packet[9:11]] != [0xA98E, 0xB807]:
                raise ValueError("stale footer or recomputed CRC changed")
            if item.dt >= 16 and not item.stale_crc and (
                    [int(v, 16) for v in packet[9:11]] != [crc16(item.data)] * 2):
                raise ValueError(f"CRC disagrees with oracle at packet {i}")
            if item.dt < 16 and int(packet[4]) != item.field:
                raise ValueError(f"short data mismatch {i}")
            if p.phy == "C":
                for lane in range(p.n):
                    header = f.readline().split()
                    if (len(header) != 7 or header[:3] != ["H", str(i), str(lane)]
                            or header[4] != "1" or header[6] != "1"):
                        raise ValueError(f"missing good header copies {i}:{lane}: {header}")
            bins.add(f"vc{packet[2]}:dt{int(packet[3]):02X}")
        if f.read().strip():
            raise ValueError("unexpected observations")
    return count, sorted(bins), first_ps, last_ps


def check_run(out, p, items, variant):
    text = (out / "sim.log").read_text(errors="replace")
    negative = variant in ("pixel", "crc")
    errors = int(negative) + int(variant == "crc")
    if (re.findall(r"^UVM_FATAL\s*:\s*(\d+)\s*$", text, re.M) != ["0"] or
            re.findall(r"^UVM_ERROR\s*:\s*(\d+)\s*$", text, re.M) != [str(errors)] or
            re.search(r"^(?:Error-|Fatal-|Error:|Fatal:)|\[SVA\].*(?:fail|error)", text, re.M)):
        raise ValueError("unexpected simulator, assertion or UVM outcome")
    if negative:
        match = re.findall(r"^UVM_ERROR .*\[PIXEL_MISMATCH\].*burst=1 .*payload_byte=4 .*packet=1 vc=5 .*x=0 expected=0 actual=1\s*$",
                           text, re.M)
        if len(match) != 1 or text.count("[R1_INJECT] PIXEL_EDIT") != 1:
            raise ValueError("missing or duplicate independent pixel signature")
    if variant == "crc" and not re.search(r"^UVM_ERROR .*\[CRC_DATA\].*burst=1 .*rx=a98e calc=b807",text,re.M|re.I):
        raise ValueError("missing CRC signature")
    attempts = {key: int(n) for key, n in re.findall(r"R1_ASSERT (\w+) attempts=(\d+)", text)}
    if p.width and (not attempts.get("PPI_MASK") or
                    (p.direction == "TX" and not attempts.get("PPI_STOP"))):
        raise ValueError("inactive PPI assertions")
    totals = re.findall(r"\[R1_TOTAL\] packets=(\d+) tokens=(\d+) frames=(\d+) lines=(\d+) "
                        r"pixels=(\d+) hits=(\d+) errors=(\d+)", text)
    tokens, bins, first_ps, last_ps = check_records(out, p, items)
    expected = (len(items), tokens, sum(x.dt == 1 for x in items),
                sum(bool(x.pixels) for x in items), sum(len(x.pixels) for x in items),
                int(negative), errors)
    if len(totals) != 1 or tuple(map(int, totals[0])) != expected:
        raise ValueError(f"totals {totals}, expected {expected}")
    execute(["fsdbreport", "boundary.fsdb", "-s", "/r1_selftest/boundary_active",
             "-o", "activity.rpt"], out, "wave.log", 60)
    samples = re.findall(r"^\s*\d+\s+([01])\s*$", (out / "activity.rpt").read_text(), re.M)
    if samples.count("1") < len(items) or not samples or samples[-1] != "0":
        raise ValueError("missing active or closed FSDB window")
    if variant == "tails" and p.width:
        for lane in range(p.n):
            for size in range(1, p.slots + 1):
                if f"lane{lane}:mask{(1 << size)-1:X}" not in bins:
                    raise ValueError(f"uncovered tail lane={lane}, slots={size}")
    return {"tokens": tokens, "packets": len(items), "frames": expected[2],
            "first_sample_ps": first_ps, "last_sample_ps": last_ps,
            "payload_bytes": sum(len(x.data) for x in items),
            "pixels": expected[4], "expected_errors": errors, "bins": bins, "assertions": attempts}


def simulate(root, directory, p, rate, variant, seed):
    out = root / p.key / str(rate) / variant / str(seed)
    out.mkdir(parents=True)
    items = scenario(p, variant, seed)
    ui = 1000000 // rate
    write_vectors(out, p.phy, p.n, items, p.phy == "C" and not p.width)
    budget = 2 * (110000000 + sum(5000000 + (len(i.data) + 64)*8*ui for i in items))
    cmd = [str(directory / "simv"), "+UVM_VERBOSITY=UVM_LOW", f"+ntb_random_seed={seed}",
           f"+R1_TX={int(p.direction == 'TX')}", f"+R1_UI_PS={ui}", f"+R1_LINK={p.key}",
           f"+R1_CASE={variant}", f"+R1_BUDGET_PS={budget}", "+R1_CPHY_FILE=states.txt"]
    if p.width and p.direction == "TX":
        if variant in ("stream", "stress"):
            cmd += [f"+R1_WAIT={5 if variant == 'stream' else seed}"]
        if variant == "crc":
            last = (len(items[1].routes(p.phy, p.n)[0]) - 1) // p.slots
            cmd += ["+R1_WAIT=5", f"+R1_WAIT_BEAT={last}"]
        if variant == "pixel" and p.phy == "C":
            cmd += ["+R1_WAIT=1", f"+R1_WAIT_BEAT={3 // p.slots}"]
    if p.width and p.direction == "RX" and p.n > 1 and variant in ("stream", "stress"):
        cmd += [f"+R1_SKEW_PS={ui * (p.width if p.phy == 'D' else 7*p.slots) // 2}"]
    if p.width and p.direction == "RX" and variant == "tails":
        cmd.append("+R1_CONT=0")
    if not p.width and p.phy == "D":
        cmd += [f"+R1_CONT={int(variant != 'noncontinuous')}"]
    if not p.width and p.phy == "C" and p.direction == "RX":
        cmd.append("+R1_CPHY_CHECK=states.txt")
    if variant != "length":
        cmd.append("+R1_TRACE")
    save(out / "manifest.json", {"scope": "VIP_SELF", "profile": p.key, "rate": rate,
         "case": variant, "seed": seed, "build": directory.name, "command": cmd,
         "inputs": {name: digest(out / name) for name in ("vectors.txt", "states.txt")}})
    result = {"key": f"{p.key}:{rate}:{variant}:{seed}"}
    try:
        execute(cmd, out, "sim.log", 240)
        result.update(check_run(out, p, items, variant))
        result["evidence"] = {name: digest(out / name) for name in (
            "sim.log", "manifest.json", "boundary.fsdb", "activity.rpt", "events.txt", "observed.txt")}
        result["status"] = "PASS"
    except FileNotFoundError as exc:
        result.update(status="BLOCKED", reason=str(exc))
    except (OSError, subprocess.SubprocessError, ValueError) as exc:
        result.update(status="FAIL", reason=str(exc))
    save(out / "result.json", result)
    print(result["status"], result["key"], result.get("reason", ""), flush=True)
    return result


def audit(root):
    """Verify an archived run without trusting a PASS line or executing its commands."""
    plan = json.loads((root / "plan.json").read_text())
    summary = json.loads((root / "summary.json").read_text())
    run = json.loads((root / "run.json").read_text())
    profiles_by_key = {p.key: p for p in profiles()}
    expected = {(key, r, v, s) for key, variants in plan.items() for r, v, s in variants}
    if not expected or len(expected) != sum(map(len, plan.values())):
        raise ValueError("empty or duplicate run plan")
    if run["args"]["matrix"] and run["args"]["case"] in ("stream", "acceptance"):
        required = {(key, rate) for key in profiles_by_key for rate in (500, 1000)}
        if {(k, r) for k, r, v, s in expected if v == "stream"} != required:
            raise ValueError("incomplete stream matrix")
    saved = {row["key"]: row for row in summary["rows"]}
    if (len(summary["rows"]) != len(expected) or len(saved) != len(expected)
            or summary["passed"] != summary["total"] or summary["total"] != len(expected)):
        raise ValueError("incomplete or failed summary")
    for key, rate, variant, seed in sorted(expected):
        p = profiles_by_key[key]
        out = root / key / str(rate) / variant / str(seed)
        manifest = json.loads((out / "manifest.json").read_text())
        result = json.loads((out / "result.json").read_text())
        if ([manifest[k] for k in ("profile","rate","case","seed")] != [key,rate,variant,seed]
                or result != saved[f"{key}:{rate}:{variant}:{seed}"] or result["status"] != "PASS"):
            raise ValueError(f"wrong run identity or status: {out}")
        build_dir = root / "build" / manifest["build"]
        if not (build_dir / "compile.log").stat().st_size or not (build_dir / "simv.daidir").is_dir():
            raise ValueError(f"missing compile evidence: {build_dir}")
        for name in ("manifest.json","boundary.fsdb","activity.rpt","observed.txt","events.txt","sim.log"):
            if digest(out / name) != result["evidence"][name]:
                raise ValueError(f"modified evidence: {out / name}")
        for name in ("vectors.txt","states.txt"):
            if digest(out / name) != manifest["inputs"][name]:
                raise ValueError(f"modified input: {out / name}")
        tokens, bins, start, end = check_records(out, p, scenario(p,variant,seed))
        if (tokens,bins,start,end) != tuple(result[k] for k in
                ("tokens","bins","first_sample_ps","last_sample_ps")):
            raise ValueError(f"reconstructed observations disagree: {out}")
    print(f"R1_AUDIT_PASS {len(expected)} cases at {run['sha']}")
    return 0


def main():
    choices = {p.key: p for p in profiles()}
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--matrix", action="store_true")
    mode.add_argument("--profile", choices=choices)
    mode.add_argument("--audit", type=Path)
    parser.add_argument("--case", choices=("acceptance","stream","pixel","crc","tails","stress","wide",
                                            "length","noncontinuous"), default="stream")
    parser.add_argument("--rate", type=int, choices=(500,1000), default=1000)
    parser.add_argument("--seed", type=int, default=1)
    parser.add_argument("--jobs", type=int, choices=range(1, 9), default=1)
    args = parser.parse_args()
    if args.audit:
        return audit(args.audit)
    selected = list(choices.values()) if args.matrix else [choices[args.profile]]
    if args.case == "noncontinuous":
        selected = [p for p in selected if not p.width and p.phy == "D"]
    if not selected or not 0 < args.seed < 2**31:
        parser.error("no applicable profiles or invalid seed")
    OUT.mkdir(exist_ok=True)
    root = Path(mkdtemp(prefix="run-", dir=OUT))
    print("Evidence:", root, flush=True)
    def git(*cmd):
        return subprocess.check_output(["git", *cmd], cwd=ROOT, text=True).strip()
    save(root / "run.json", {"sha": git("rev-parse","HEAD"), "status": git("status","--porcelain"),
         "args": vars(args), "oracle": {str(f.relative_to(ROOT)): digest(f)
         for f in (ROOT / "tools").rglob("*.py")}, "vcs_home": os.environ["VCS_HOME"],
         "verdi_home": os.environ["VERDI_HOME"]})
    groups = {}
    for p in selected:
        groups.setdefault((p.phy, p.n, p.width), []).append(p)
    def cases(p):
        if args.case != "acceptance":
            for rate in ((500,1000) if args.matrix else (args.rate,)):
                for seed in ((1,2,3) if args.matrix and args.case == "stress" else (args.seed,)):
                    yield rate, args.case, seed
            return
        for rate in (500,1000):
            yield rate, "stream", 1
        for variant in ("pixel", "crc", "tails"):
            yield 1000, variant, 1
        if not p.width and p.phy == "D":
            yield 1000, "noncontinuous", 1
        if p.n == (4 if p.phy == "D" else 3) and p.width in (0,32 if p.phy == "D" else 64):
            for seed in (1,2,3):
                yield 1000, "stress", seed
            yield 1000, "wide", 1
        if p.n == 1 and p.width in (0,8 if p.phy == "D" else 16):
            yield 500, "length", 1

    plan = {p.key: list(cases(p)) for p in selected}
    save(root / "plan.json", plan)

    def run_group(group):
        directory = build(group[0], root)
        return [simulate(root,directory,p,r,v,s)
                for p in group for r,v,s in plan[p.key]]

    with ThreadPoolExecutor(max_workers=args.jobs) as pool:
        rows = [record for results in pool.map(run_group, groups.values()) for record in results]
    keys = {f"{p}:{r}:{v}:{s}" for p, cases_for_p in plan.items()
            for r,v,s in cases_for_p}
    total = sum(map(len, plan.values()))
    if not rows or len(rows) != total or len(keys) != total or {row["key"] for row in rows} != keys:
        raise RuntimeError("missing or duplicate outcomes")
    passed = sum(r["status"] == "PASS" for r in rows)
    save(root / "summary.json", {"passed": passed, "total": total, "rows": rows})
    print(f"VIP_SELF {passed}/{total} {root}")
    return int(passed != total)


if __name__ == "__main__":
    sys.exit(main())
