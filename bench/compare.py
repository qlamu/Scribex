"""Measure each output mode in separate VMs on Linux or macOS. Run from the repo root."""

import argparse
import csv
import os
from pathlib import Path
import subprocess
import sys
import tempfile


def measure(mode, rows, directory):
    path = directory / f"{mode}.pdf"
    args = ["mix", "run", "--no-compile", "bench/large_table.exs", mode, str(path), str(rows)]
    # wait4 reports this VM's high-water mark, independent of the compiler and
    # the previous writer. RUSAGE_CHILDREN would retain the largest so far.
    with tempfile.TemporaryFile(mode="w+") as output:
        actions = [(os.POSIX_SPAWN_DUP2, output.fileno(), 1)]
        pid = os.posix_spawnp("mix", args, os.environ, file_actions=actions)
        _, status, usage = os.wait4(pid, 0)
        output.seek(0)
        log = output.read()
    if status:
        sys.exit(f"{mode} benchmark failed (status {os.waitstatus_to_exitcode(status)})\n{log}")

    writer, *fields = log.strip().splitlines()[-1].split()
    metrics = {key: int(value) for key, value in (field.split("=") for field in fields)}
    peak = usage.ru_maxrss * (1024 if sys.platform == "linux" else 1)
    if writer != mode or metrics["rows"] != rows or metrics["bytes"] != path.stat().st_size or peak <= 0:
        sys.exit(f"Invalid {mode} benchmark results: {log}, peak RSS {peak}")
    return {"writer": mode, **metrics, "peak_rss_bytes": peak}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("rows", nargs="?", type=int, default=10_000)
    args = parser.parse_args()
    if args.rows < 0:
        parser.error("row count must be nonnegative")
    if sys.platform not in ("darwin", "linux"):
        parser.error("peak RSS measurement requires Linux or macOS")

    directory = Path("tmp/bench")
    directory.mkdir(parents=True, exist_ok=True)
    subprocess.run(["mix", "compile", "--warnings-as-errors"], check=True)
    results = [measure(mode, args.rows, directory) for mode in ("buffered", "stream", "direct")]

    with (directory / "results.csv").open("w", newline="") as output:
        writer = csv.DictWriter(output, fieldnames=results[0].keys())
        writer.writeheader()
        writer.writerows(results)

    summary = [
        "| Writer | Rows | Elapsed (ms) | Rows/s | PDF bytes | Peak RSS (MiB) |",
        "| --- | ---: | ---: | ---: | ---: | ---: |",
    ]
    for row in results:
        summary.append(
            f"| {row['writer']} | {row['rows']} | {row['elapsed_ms']} | "
            f"{row['rows_per_second']} | {row['bytes']} | {row['peak_rss_bytes'] / 2**20:.1f} |"
        )
    print("\n".join(summary))
    if "GITHUB_STEP_SUMMARY" in os.environ:
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as output:
            print("\n".join(summary), file=output)


if __name__ == "__main__":
    main()
