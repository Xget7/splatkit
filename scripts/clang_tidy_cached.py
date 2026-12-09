#!/usr/bin/env python3
"""Run clang-tidy once per translation unit, skipping a unit an identical earlier run found clean.

A unit's key hashes the clang-tidy binary, the configuration clang-tidy resolves for the
file, its compile command, the unit preprocessed with that command (-E -dD) and the raw
text of every file the preprocessor read: comments, NOLINT markers and inactive #if blocks
never reach -E output, yet clang-tidy reads them. Only clean units are stored, as empty
files named by their key, so a unit with findings runs every time.

Reads the sources, one per line, from stdin; exits 1 when any unit has findings.
"""

import argparse
from concurrent.futures import ThreadPoolExecutor
import functools
import hashlib
import json
import os
from pathlib import Path
import re
import shlex
import subprocess
import sys
import threading

KEY_FORMAT = b"clang-tidy-cached 1"
TIDY_ARGS = ("--quiet",)
PREPROCESS_ARGS = ("-E", "-dD")
DROPPED_FLAGS = {"-c", "-MD", "-MMD"}
DROPPED_FLAGS_WITH_VALUE = {"-o", "-MF", "-MT", "-MQ"}
LINE_MARKER = re.compile(rb'^# \d+ "((?:[^"\\]|\\.)*)"', re.MULTILINE)
MARKER_ESCAPE = re.compile(rb"\\(.)")
HASH_CHUNK_BYTES = 1 << 20


def file_digest(path):
    digest = hashlib.sha256()
    with open(path, "rb") as file:
        while chunk := file.read(HASH_CHUNK_BYTES):
            digest.update(chunk)
    return digest.hexdigest()


def preprocess_command(arguments):
    """The compile command with its output and dependency-file flags swapped for -E -dD."""
    command = []
    skip_value = False
    for argument in arguments:
        if skip_value:
            skip_value = False
        elif argument in DROPPED_FLAGS_WITH_VALUE:
            skip_value = True
        elif argument not in DROPPED_FLAGS:
            command.append(argument)
    return command + list(PREPROCESS_ARGS)


@functools.lru_cache(maxsize=None)
def real_file(directory, name):
    path = os.path.realpath(os.path.join(directory, os.fsdecode(name)))
    return path if os.path.isfile(path) else None


def included_files(preprocessed, directory):
    """Every real file named by a line marker, resolved against the compile directory."""
    names = {MARKER_ESCAPE.sub(rb"\1", name) for name in LINE_MARKER.findall(preprocessed)}
    return sorted({path for name in names if (path := real_file(directory, name))})


def compile_entries(build_dir):
    """Every compile command per source file; clang-tidy lints a file once per command."""
    entries = {}
    for entry in json.loads(Path(build_dir, "compile_commands.json").read_text()):
        arguments = entry.get("arguments") or shlex.split(entry["command"])
        source = Path(entry["directory"], entry["file"]).resolve()
        entries.setdefault(source, []).append({**entry, "arguments": arguments})
    return entries


class Run:
    def __init__(self, clang_tidy, build_dir, cache):
        self.clang_tidy = clang_tidy
        self.build_dir = build_dir
        self.cache = cache
        self.entries = compile_entries(build_dir)
        self.tool = hashlib.sha256(
            self.tidy_output("--version").encode() + file_digest(clang_tidy).encode()
        ).hexdigest()
        self.digest = functools.lru_cache(maxsize=None)(file_digest)
        self.print_lock = threading.Lock()

    def tidy_output(self, *arguments):
        return subprocess.run(
            [self.clang_tidy, "-p", self.build_dir, *TIDY_ARGS, *arguments],
            capture_output=True, text=True, check=True).stdout

    def key(self, source):
        """The unit's cache key, or None when it is not in the database or fails to preprocess."""
        entries = self.entries.get(source)
        if not entries:
            return None
        key = hashlib.sha256(KEY_FORMAT)
        for part in (self.tool, self.tidy_output("--dump-config", str(source))):
            key.update(b"\0" + part.encode())
        for entry in entries:
            preprocessed = subprocess.run(
                preprocess_command(entry["arguments"]), cwd=entry["directory"],
                capture_output=True, check=False)
            if preprocessed.returncode != 0:
                return None
            key.update(b"\0" + json.dumps(entry, sort_keys=True).encode())
            key.update(b"\0" + preprocessed.stdout)
            for path in included_files(preprocessed.stdout, entry["directory"]):
                key.update(b"\0" + os.fsencode(path) + b"\0" + self.digest(path).encode())
        return key.hexdigest()

    def lint(self, source):
        """Returns (ran, clean) for one unit."""
        key = self.key(source)
        marker = self.cache / key if key else None
        if marker and marker.exists():
            os.utime(marker)
            return False, True
        result = subprocess.run(
            [self.clang_tidy, "-p", self.build_dir, *TIDY_ARGS, str(source)],
            capture_output=True, text=True, check=False)
        clean = result.returncode == 0 and not result.stdout.strip()
        if clean and marker:
            marker.touch()
        elif not clean:
            with self.print_lock:
                sys.stdout.write(result.stdout)
                sys.stdout.flush()
                sys.stderr.write(result.stderr)
                sys.stderr.flush()
        return True, clean


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--clang-tidy", required=True)
    parser.add_argument("-p", dest="build_dir", required=True, help="compile database directory")
    parser.add_argument("--cache", type=Path, required=True)
    parser.add_argument("--jobs", type=int, default=os.cpu_count())
    parser.add_argument("--label", required=True)
    args = parser.parse_args()

    args.cache.mkdir(parents=True, exist_ok=True)
    run = Run(args.clang_tidy, args.build_dir, args.cache)
    sources = [Path(line).resolve() for line in sys.stdin.read().splitlines() if line]
    with ThreadPoolExecutor(max_workers=args.jobs) as pool:
        results = list(pool.map(run.lint, sources))
    ran = sum(1 for unit_ran, _ in results if unit_ran)
    print(f"clang-tidy {args.label}: {ran} of {len(results)} TUs ({len(results) - ran} cached)")
    return 0 if all(clean for _, clean in results) else 1


if __name__ == "__main__":
    sys.exit(main())
