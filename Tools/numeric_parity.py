"""Deterministic comparison of the terminal and the native Swift calculator.

These cases supplement the checked-in examples with domain limits, ties,
mixed text and numeric inputs, missing data and cancellation. File operations
are exercised separately in an isolated temporary directory.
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

    yield from sequence_inputs()


def sequence_inputs() -> Iterator[str]:
    """Inline values are supported even when no named table is open."""
    for values in (
        "4", "-1 -1", "0 0 0 0", "1 2 3 4 5", "1 -1.5 3 0.25 -8",
        "-1 -4 -8", "1 2 2 2 100", "2 9 -1 7 8 12 -20", "0.25 -0.5 0.25 0.75",
    ):
        for name in ("describe_data", "time_series_analysis", "detect_outliers", "unique_values",
                     "normalize_data", "missing_values", "data_info", "drop_nulls", "merge_data"):
            yield f"{name} {values}"
        for fn in ("mean", "min", "max", "count", "sum"):
            yield f"aggregate_data {fn} {values}"
        for name in ("filter_data", "add_column", "fill_nulls"):
            for threshold in ("0", "-1.5", "3"):
                yield f"{name} {threshold} {values}"
        for flag in ("true", "false", "maybe", "0"):
            yield f"sort_data {flag} {values}"
        for name in ("drop_column", "rolling_mean"):
            for index in (-1, 0, 1, 2, 1.5, len(values.split()), len(values.split()) + 1):
                yield f"{name} {index} {values}"
    for token in ("null", "NA", "None", "nan", "NaN", "word"):
        for name in ("missing_values", "drop_nulls", "data_info", "fill_nulls -9"):
            yield f"{name} 1 {token} 3"
            yield f"{name} {token} 0 1 {token}"
    for x in ("[1,2,4]", "[-1,0,3]", "[1,1,1]", "[1]", "[1,-1]"):
        for y in ("[0,1,4]", "[-1,0]", "[0,0,0]"):
            for operation in ("merge_data", "divergence", "correlation_matrix"):
                yield f"{operation} {x} {y}"
    for steps in (-1, 0, 1, 2, 3, 4.5, 7, 1001):
        for args in ("1.25 -2 1 4", "-1 9 8 0", "0 0 0 0"):
            yield f"solve_ode {args} {steps}"
    yield "rolling_mean 3 1e20 1 -1e20 4 1e20"
    yield "normalize_data -1e308 0 1e308"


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
        trend = re.fullmatch(r"Trend: y = (.+)x ([+-]) ([0-9.eE+-]+)", value)
        if trend and not trend[3].startswith("-"):
            return [float(trend[1]), float(trend[2] + trend[3])]
        if value.startswith("Count: ") and "\nStd Dev: " in value:
            return {name: float(v) for name, v in (s.split(": ") for s in value.splitlines())}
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


def native_batch(commands, probe, environment, folder=None):
    batch = subprocess.run(
        [probe, "--batch"], input=json.dumps(commands), text=True,
        stdout=subprocess.PIPE, check=True, env=environment, cwd=folder,
    )
    native = json.loads(batch.stdout)
    if len(native) != len(commands):
        raise RuntimeError("The Swift probe returned an incomplete batch")
    return native


def _compare_results(engine, probe, environment, commands):
    from utils.serialization import to_json_compatible

    native = native_batch(commands, probe, environment)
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
    return rejected


def compare_statistics(engine, probe, environment):
    """Stress offsets, changes of unit, cancellation and constant series."""
    samples = (
        "1 2", "1 2 4 8", "1000000000000.01 1000000000000.02 1000000000000.03",
        "1e16 10000000000000002", "1e15 1000000000000001 1000000000000003",
        "1e40 1 1e40 1", "-1e144 1e144 1e-12 1", "1e-132 2e-132 3e-132", "-1e154 1e154",
        "5e-324 5e-324", "3e-18 0 0 0 1e-18", "-12 60 -4 12 -9",
        "1e18 -1e18 1 1 2", "1.0 1.0 1.0", "1.5 1.5 1.5 1.5",
    )
    commands = []
    for values in samples:
        for operation in (
            "mean", "sum", "product", "min", "max", "median", "mode", "variance", "pop_variance",
            "std_dev", "pop_std_dev", "geometric_mean", "harmonic_mean", "skewness", "kurtosis",
            "range", "iqr", "quartiles", "zscore 1.2", "ttest 2.3", "percentile 25",
        ):
            commands.append(f"{operation} {values}")
        tokens = values.split()
        for other in dict.fromkeys((values, " ".join(reversed(tokens)))):
            for operation in ("correlation", "linear_regression", "covariance"):
                commands.append(f"{operation} {len(tokens)} {values} {other}")
    rejected = _compare_results(engine, probe, environment, commands)
    print(f"Matched {len(commands)} statistics cases, including {rejected} shared rejections")
    return commands


def compare_rounding(engine, probe, environment):
    """Check exact decisions at and one representable value either side of a tie."""
    commands = [
        "round(2.675, 2)", "round 9e99 255", "round 1.739e308 -307",
        "round 1e-309 310", "round 1.2 -310", "round -2.5 400", "round 5e-324 323",
    ]
    for value, places in (
        (2.675, 2), (2.685, 2), (0.05, 1), (0.15, 1), (0.125, 2), (0.375, 2),
        (2.5, 0), (3.5, 0), (5., -1), (25., -1), (35., -1), (250., -2),
        (500., -3), (5e24, -25), (2.5e100, -100),
    ):
        for x in (math.nextafter(value, 0), value, math.nextafter(value, math.inf)):
            for sign in (1, -1):
                commands.append(f"round {sign*x!r} {places}")
    answers = native_batch(commands, probe, environment)
    for command, answer in zip(commands, answers):
        expected = engine.execute(command).result
        actual = answer.get("value", {}).get("number", {}).get("_0")
        if expected != actual:
            raise AssertionError(f"{command} → CLI {expected}, Swift {answer}")
    print(f"Matched {len(commands)} exact rounding checks")
    return commands


def compare_expressions(engine, probe, environment):
    """Check operator binding and the value types passed between calls."""
    commands = [
        "√(9)!", "√ (9)!", "√9!", "√(-4)^2", "√(-2)^0", "√(4)^2",
        "√16 + 3!", "√(2+7)!", "2.π", "(2+3)(5-2)", "sqrt(9,)",
        "sum([1, 2, 3])", "mean((1,2,3))", "median([3!, 2^3, 1+1])",
        "(1,)", "(1,2,3)", "[1+2,3!]", "[1+2,3!] | sum", "mean(1,2,3,)",
        "series_values = [1+1, 2^2, 3!]", "sum(series_values) / 3",
        "min(series_values)", "mean(series_values)", "max($series_values)",
        "det([[1,2],[3,4]])", "sum([1,2],[3,4])", "[1,2] + [3,4]",
        "sum 1 [2,3]", "mean(1,[2,3])", "min(2,[3,4])", "sum(1,[2,3],4)",
        "gcd([8,4,2])", "gcd 48 18 24", "gcd -4", "lcm [12,18,24]", "lcm(2,4,0)",
        "lcm -11", "gcd 6 3.5", "rolling_mean(2,[1,3,5])",
        "min [1,2] 3", "sum [1,2] [3,4]", "mean [1,2] 3", "sum [1+2,3!]",
        "cdiv 1e250 1e250 1e250 1e250", "magnitude 1e250 1e250",
        "cpower 0 0 2 0", "cpower 0 0 0 0", "sum([1,,3])", "sqrt([1])", "sin((4,5))", "[1,2;3,4]",
        "3j", "2.5J", "1e2j", "2j(3+5)", "(2+3j)*(2-3j)",
        "z_test = 2 + 3j", "ans * 2", "add $z_test 2", "abs $z_test",
        "z_test | multiply 3", "abs(3+4j)", "abs 3+4j", "cadd(2,3,4,5)",
        "ans/2", "complex(3,4)", "complex 1 2 | add 3",
        "sum(1j,2j)", "product(1j,2j)", "add(3j,2)", "divide(1,2j)",
        "(-4)^0.5", "power -4 0.5", "(1+1j)^2.5", "(2+3j)^(1-2j)",
        "(0j)^0", "1j^2", "pow(1j,2)", "2j^(-1)", "(3+4j)^0",
        "1j % 2", "(2j)!", "exp(2j)", "sqrt(-4)", "sqrt(3+4j)",
        "2j / 0", "0j^(-1)", "0j^1j", "1e500j", "add 2j 3j",
    ]
    for left in ("2", "-1j", "(1+2j)", "(3-4j)"):
        for right in ("-1", "2j", "(4+5j)", "0"):
            for symbol in "+-*/":
                commands.append(f"{left} {symbol} {right}")
    rejected = _compare_results(engine, probe, environment, commands)
    print(f"Matched {len(commands)} expression steps, including {rejected} shared rejections")
    return commands


def compare(engine, probe, environment):
    commands = list(dict.fromkeys(inputs()))
    rejected = _compare_results(engine, probe, environment, commands)
    names = {c.split()[0] for c in commands}
    print(f"Matched {len(commands)} inputs across {len(names)} commands, including {rejected} shared rejections")
    return commands
