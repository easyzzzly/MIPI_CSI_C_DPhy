"""Reproduce standalone protocol and physical fault tests without a DUT."""
import argparse
import os
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from tempfile import mkdtemp

from r1 import OUT, ROOT, execute, save


def fixtures():
    yield "protocol", 1, 0, False, "R1_PROTOCOL_PASS"
    yield "integration", 1, 8, False, "R1_CONTROLLER_PASS"
    yield "tap", 2, 8, False, "R1_TAP_PASS"
    for n in (1, 2, 4):
        yield "dphy", n, 0, False, "D_TEST_PASS"
    for n in (1, 2, 3):
        yield "cphy", n, 0, True, "R1_CPHY_PASS"
    for n, width, c in [(1, 8, False), (2, 16, False), (4, 32, False),
                        (3, 16, True), (1, 32, True), (2, 64, True)]:
        yield "ppi", n, width, c, "PPI TEST PASS"


def unit(root, fixture):
    kind, n, width, c, signature = fixture
    name = f"{kind}-{'C' if c else 'D'}{n}-{width}"
    directory = root / name
    directory.mkdir()
    r1 = ROOT / "env" / "r1"
    common = ROOT / "env" / "common"
    flags = [f"+define+R1_N={n}", f"+define+R1_W={width}"]
    if kind == "integration":
        # Expand the actual DUT filelist relative to sim/, without the test player.
        inputs = [(ROOT / "sim" / line).resolve()
                  for line in (ROOT / "cfg/r1_ppi.f").read_text().splitlines()
                  if line.endswith(".sv")]
    elif kind == "tap":
        flags.append("+define+R1_EXTERNAL_READY")
        inputs = [r1 / "r1_types_pkg.sv", r1 / "r1_ppi.sv"]
    else:
        flags.append("+define+R1_SELFTEST")
        inputs = [r1 / "r1_types_pkg.sv"]
        if kind in ("protocol", "cphy"):
            inputs.insert(0, common / "mipi_csi_common_pkg.sv")
        inputs.append(r1 / ("r1_protocol_pkg.sv" if kind == "protocol" else f"r1_{kind}.sv"))
    inputs.append(r1 / f"r1_{kind}_test.sv")
    if c:
        flags.append("+define+R1_CPHY")
    command = [os.environ.get("VCS", "vcs"), "-full64", "-sverilog", "-timescale=1ps/1ps",
               "-ntb_opts", "uvm-1.2", f"+incdir+{common}", *flags, *map(str, inputs),
               "-top", f"r1_{kind}_test"]
    save(directory / "compile.json", command)
    execute(command, directory, "compile.log", 300)
    variants = {"ppi": [[], ["+TX"], ["+GATED"], ["+TX", "+GATED"]],
                "cphy": [["+LONG"]]}.get(kind, [[]])
    passed = []
    for idx, args in enumerate(variants):
        log = f"run-{idx}.log"
        execute(["./simv", *args], directory, log, 240)
        output = (directory / log).read_text(errors="replace")
        matches = [line for line in output.splitlines() if line.startswith(signature)]
        if len(matches) != 1:
            raise RuntimeError(f"no unique {signature}: {directory / log}")
        passed.append({"args": args, "result": matches[0]})
    print(f"{name}: {len(passed)} passed", flush=True)
    return name, passed


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--jobs", type=int, choices=range(1, 9), default=1)
    options = parser.parse_args()
    OUT.mkdir(exist_ok=True)
    root = Path(mkdtemp(prefix="unit-", dir=OUT))
    print("Evidence:", root, flush=True)
    with ThreadPoolExecutor(max_workers=options.jobs) as pool:
        results = dict(pool.map(lambda entry: unit(root, entry), fixtures()))
    save(root / "summary.json", results)
    print("R1_UNIT_PASS", sum(map(len, results.values())))
