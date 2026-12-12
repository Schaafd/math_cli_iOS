"""Deterministic comparison of the terminal and the native Swift calculator.

Use the generated numeric cases in addition to the checked-in examples. They
exercise positive and negative operands, domain limits, ties and zeros. The
generator only uses numeric arguments and never passes filenames to the CLI.
"""
from __future__ import annotations

from collections.abc import Iterator
import json
import math
from pathlib import Path
import random
import re
import subprocess

CATALOG = Path(__file__).resolve().parents[1] / "MathCLI/Resources/Commands.json"
SCALAR_GROUPS = {
    "algebra", "trigonometry", "arithmetic", "conversion", "geometry",
    "number_theory", "complex", "statistics",
}


def inputs() -> Iterator[str]:
    rng = random.Random(31)
    for name, info in sorted(json.loads(CATALOG.read_text()).items()):
        category = info["category"]
        args = info["example"].split()[1:]
        if category in SCALAR_GROUPS:
            domain = [-8, -2, -1, 0, 1, 2, 3, 4, 7, 8, 12]
            if category != "number_theory":
                domain += [0.5, 1.25, -2.5, 3.75]
            if category == "conversion":
                domain = [-284.1, -3.2, 0, 1, 10.3, 10000.75]
            for first in domain:
                values = [first] + [rng.choice(domain) for _ in range(len(args) - 1)]
                if name in {"correlation", "covariance", "linear_regression"}:
                    values[0] = 3
                elif name == "round":
                    values[1] = rng.choice([0, 1, -1, 4])
                elif name == "mod_power":
                    values[1] = abs(values[1])
                elif name == "percentile":
                    values[0] = rng.choice([0, 0.5, 5, 20, 75, 100])
                yield name + " " + " ".join(map(str, values))
        elif category == "constants":
            yield name
        elif category == "control_flow":
            # Include both strings and numbers, especially strings that
            # the CLI treats as booleans only in a logical context.
            tokens = ["0", "-1", "-2.5", "42", "true", "false", "No", "Yes", "word", "'word here'", "1", "3.00000000001"]
            for left in tokens:
                if name in {"is_bool", "is_number", "is_string", "not"}:
                    yield f"{name} {left}"
                elif name == "if":
                    for branches in ("true false", "yes no", "word done", "12.5 -4"):
                        yield f"if {left} {branches}"
                else:
                    for right in ("-2.5", "1", "0", "word", "true", "3", "false"):
                        yield f"{name} {left} {right}"
        elif name == "series":
            for limits in ("2 7 1", "6 7 3", "3 -2 -1", "12 0 1", "-4 4 2", "7 4 -1"):
                yield f"series {limits}"
        elif name == "integrate":
            for formula in ("x", "x^3", "x^2 - 1", "sin(x)", "cos(x)", "exp(x)", "1/x", "sqrt(x)", "abs(x)"):
                for bounds in ("0 1", "4 2", "1 2"):
                    yield f"integrate '{formula}' {bounds}"
        elif name in {"ones", "identity", "zeros"}:
            yield info["example"]
            for rows in (1, 3, 5):
                yield f"{name} {rows}" + ("" if name == "identity" else " 2")
        elif category == "matrix" and name not in {"eigenvalues", "eigenvectors", "identity", "ones", "zeros"}:
            # Keep dimensions from the CLI examples. Vary the entries.
            fixed = 1 if name in {"det", "trace", "inverse"} else 0 if name == "diagonal" else 2
            dimensions = set(range(fixed))
            if name in {"matrix_multiply", "mmul"}:
                dimensions.update((6, 7))
            for _ in range(10):
                yield name + " " + " ".join(
                    token if i in dimensions else str(rng.randint(-7, 7)) for i, token in enumerate(args)
                )


def normalize(value):
    """Use the numeric result of operations with platform-specific presentation."""
    if isinstance(value, dict):
        kind = value.get("__math_cli_type__")
        if kind == "complex":
            return {"real": normalize(value["real"]), "imaginary": normalize(value["imag"])}
        if kind in {"tuple", "set"}:
            return normalize(value["items"])
        if kind == "mapping":
            return {str(key): normalize(item) for key, item in value["items"]}
        if kind == "numpy.ndarray":
            return normalize(value["data"])
        if kind in {"numpy.scalar", "display"}:
            return normalize(value["value"])
        return {str(key): normalize(item) for key, item in value.items()}
    if isinstance(value, list):
        return [normalize(item) for item in value]
    if isinstance(value, str) and value.endswith("i"):
        canonical = value.replace(" ", "").replace("−", "-").replace("+-", "-")
        number = complex(canonical[:-1] + "j")
        return {"real": number.real, "imaginary": number.imag}
    if isinstance(value, str):
        match = re.fullmatch(r"Magnitude: (.+), Phase: (.+) radians", value)
        if match:
            return list(map(float, match.groups()))
    return value


def equivalent(a, b):
    if type(a) is int and type(b) is int:
        return a == b
    if type(a) in (int, float) and type(b) in (int, float):
        # A zero should never stand in for a very small physical constant.
        return math.isclose(a, b, abs_tol=1e-12 if a == 0 else 0.0, rel_tol=1e-8)
    if type(a) is not type(b):
        return False
    if isinstance(a, list):
        return len(a) == len(b) and all(equivalent(x, y) for x, y in zip(a, b))
    if isinstance(a, dict):
        return a.keys() == b.keys() and all(equivalent(a[k], b[k]) for k in a)
    return a == b


def compare(engine, probe, environment):
    from utils.serialization import to_json_compatible

    commands = list(dict.fromkeys(inputs()))
    batch = subprocess.run(
        [probe, "--numbers"], input=json.dumps(commands), text=True,
        stdout=subprocess.PIPE, check=True, env=environment,
    )
    native = json.loads(batch.stdout)
    if len(native) != len(commands):
        raise RuntimeError("The Swift probe returned an incomplete batch")
    differences = []
    rejected = 0
    for command, answer in zip(commands, native):
        try:
            result = engine.execute(command).result
        except (ValueError, ArithmeticError, TypeError) as error:
            if "error" in answer:
                rejected += 1
                continue
            expected = {"error": str(error)}
        else:
            expected = normalize(to_json_compatible(result))
        if "error" in answer:
            actual = answer
        else:
            payload = next(iter(answer["value"].values()))
            actual = normalize(payload.get("_0", payload))
        if not equivalent(expected, actual):
            differences.append(f"{command} → CLI {expected}, Swift {actual}")
    if differences:
        raise AssertionError(f"{len(differences)} different results\n" + "\n".join(differences[:20]))
    names = {c.split()[0] for c in commands}
    print(f"Matched {len(commands)} inputs across {len(names)} commands, including {rejected} shared rejections")
