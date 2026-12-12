"""Compare formulas, graph samples, real eigenpairs and a stateful notebook.

These are behavior checks, not comparisons of platform-specific status text
or graph pixels. Run through check_exchange.py in its temporary workspace.
"""
from __future__ import annotations

import json
import math
from pathlib import Path

from numeric_parity import native_batch


def result(answer):
    assert "value" in answer, answer.get("error")
    return next(iter(answer["value"].values()))["_0"]


def formulas():
    for expr in ("x^3 + 2*x - 1", "x^2/2", "sin(x)", "cos(x)", "exp(x)", "log(x)"):
        for op in ("derivative", "derivative2", "integrate_symbolic"):
            yield f"{op} '{expr}' x"
    for expr in ("x*y", "x^2+y^2", "3*x^2*y + y^3"):
        yield f"partial '{expr}' x"
        yield f"gradient '{expr}' x y"
        yield f"laplacian '{expr}' x y"
    for expr in ("(x - 2)^3", "(x^2 - 9)*(x+1)", "(x - 1)*(x + 1)"):
        for op in ("expand", "factor", "simplify"):
            yield f"{op} '{expr}'"
    yield "simplify '(x^2 - 1)/(x - 1)'"
    for expr in ("sin(x)", "cos(x)", "exp(x)", "x^4 + x^2"):
        yield f"taylor '{expr}' x 0 6"
    for expr, point in (("sin(x)/x", 0), ("(x^2-4)/(x-2)", 2), ("cos(x)", 0)):
        yield f"limit '{expr}' x {point}"


def compare_math(engine, probe, environment):
    import numpy as np
    from plugins.calculus_plugin import _parse_expression

    matrices = ("[[2,1],[1,2]]", "[[1,2],[0,3]]", "[[3,0,0],[0,2,1],[0,1,2]]")
    commands = [*formulas(), *(f"{op} {matrix}" for matrix in matrices
                               for op in ("eigenvalues", "eigenvectors"))]
    for source, answer in zip(commands, native_batch(commands, probe, environment)):
        expected = engine.execute(source).result
        actual = result(answer)
        op, expression = source.split(maxsplit=1)
        if op == "limit":
            assert math.isclose(actual, float(expected), rel_tol=1e-7, abs_tol=1e-10), source
        elif op in ("eigenvalues", "eigenvectors"):
            reference = np.asarray(expected).real
            array = np.asarray(actual)
            assert array.shape == reference.shape, source
            if op == "eigenvalues":
                np.testing.assert_allclose(np.sort(array), np.sort(reference), atol=1e-10)
            else:
                # An eigenvector may flip sign or move to another column.
                np.testing.assert_allclose(np.linalg.norm(array, axis=0), 1, atol=1e-10)
                matrix = np.asarray(json.loads(expression))
                for vector in array.T:
                    product = matrix @ vector
                    np.testing.assert_allclose(product, (vector @ product) * vector, atol=1e-10)
                assert np.linalg.matrix_rank(array) == np.linalg.matrix_rank(reference), source
        else:
            wants = expected if isinstance(expected, list) else [expected]
            values = actual[1:-1].split(",") if op == "gradient" else [actual]
            assert len(values) == len(wants), source
            for x, y in zip(wants, values):
                # Use the CLI's bounded math parser, never Python eval.
                first = _parse_expression(x, ("x", "y"))
                second = _parse_expression(y.strip(), ("x", "y"))
                delta = (first - second).expand()
                assert delta == 0 or delta.equals(0), (source, x, y, delta)
    print(f"Matched {len(commands)} symbolic, limit and real eigenpair checks")
    return commands


def compare_graphs(engine, probe, environment):
    import numpy as np

    values = [1, 4, 2, 6, 3, 8]
    series = " ".join(map(str, values))
    commands = [
        "plot sin -6 6", "plot 'x^2 + 1' -2 2",
        f"plot_bar {series}", f"plot_line {series}", f"plot_data {series}",
        f"plot_box {series}", f"plot_hist 3 {series}",
        "plot_scatter [1,2,3,4] [3,5,7,9]", "plot_heatmap [[1,2],[3,4]]",
    ]
    for source, answer in zip(commands, native_batch(commands, probe, environment)):
        terminal = engine.execute(source).result
        assert isinstance(terminal, str) and len(terminal.splitlines()) > 1, source
        plot = result(answer)
        points = plot["points"]
        x = np.array([p["x"] for p in points])
        y = np.array([p["y"] for p in points])
        op = source.split()[0]
        if op == "plot":
            extent = 6 if "sin" in source else 2
            assert plot["kind"] == "line" and len(points) == 241
            np.testing.assert_allclose(x, np.linspace(-extent, extent, 241), atol=1e-12)
            np.testing.assert_allclose(y, np.sin(x) if extent == 6 else x*x + 1, atol=1e-12)
        elif op == "plot_heatmap":
            assert plot["kind"] == "heatmap"
            assert {(p["x"], p["y"]): p["value"] for p in points} == {
                (0, 0): 1, (1, 0): 2, (0, 1): 3, (1, 1): 4,
            }
        elif op == "plot_box":
            assert plot["kind"] == "box"
            np.testing.assert_allclose(y, np.percentile(values, [0, 25, 50, 75, 100]))
        elif op == "plot_hist":
            counts, edges = np.histogram(values, bins=3)
            assert plot["kind"] == "histogram"
            np.testing.assert_allclose(y, counts)
            np.testing.assert_allclose(x, (edges[1:] + edges[:-1]) / 2)
        elif op == "plot_scatter":
            assert plot["kind"] == "scatter"
            np.testing.assert_array_equal(x, [1, 2, 3, 4])
            np.testing.assert_array_equal(y, [3, 5, 7, 9])
            for name, expected in (("slope", 2), ("intercept", 1), ("rSquared", 1)):
                assert math.isclose(plot["fit"][name], expected), source
        else:
            assert plot["kind"] == {"plot_bar": "bar", "plot_line": "line", "plot_data": "scatter"}[op]
            np.testing.assert_array_equal(y, values)
            np.testing.assert_array_equal(x, np.arange(len(values)))
    print(f"Rendered {len(commands)} terminal graphs and checked the native plot data")
    return commands


def compare_notebook(engine, probe, environment):
    folder = Path("phone-workspace").resolve()
    folder.mkdir()
    for root in (folder, Path.cwd()):
        (root / "example.mathcli").write_text("price = 20\nprice * 1.08\n", encoding="utf-8")
    # Strings below are tokens to look for in platform-specific confirmations.
    # None means that both evaluators must reject the step.
    steps = [
        ("set radius 12", ""), ("get radius", 12), ("vars", "radius"),
        ("persist tax 0.08", ""), ("get tax", .08),
        ("def triple x = multiply $x 3", "triple"), ("funcs", "triple"),
        ("triple $radius", 36), ("export_vars values.json", ""), ("export_funcs definitions.json", ""),
        ("unset radius", "radius"), ("get radius", None), ("undef triple", "triple"),
        ("triple 3", None), ("clear_vars false", ""), ("get tax", .08),
        ("import_vars values.json", ""), ("import_funcs definitions.json", ""), ("triple $radius", 36),
        ("eval 'set radius 8; multiply $radius 5'", 40), ("ans", 40), ("get radius", 12),
        ("eval 'set radius 0; divide 1 0'", None), ("ans", 12), ("get radius", 12),
        ("eval '2+3; ans * 9'", 45), ("eval 'ans + 1'", None),
        ("run example.mathcli", "21.6"), ("get price", None),
        ("run example.mathcli true", "[2] price * 1.08"),
        ("run example.mathcli invalid", None),
    ]
    commands = [source for source, _ in steps]
    for (source, expected), answer in zip(steps, native_batch(commands, probe, environment, folder)):
        try:
            terminal = engine.execute(source).result
        except (ArithmeticError, ValueError, TypeError):
            assert expected is None and "error" in answer, (source, expected, answer)
            continue
        actual = result(answer)
        assert expected is not None, source
        if isinstance(expected, str):
            assert str(terminal).strip() and str(actual).strip(), source
            assert expected in str(terminal) and expected in str(actual), source
            if source.startswith("export_"):
                path = Path(source.split()[-1])
                for file in (path, folder / path):
                    assert json.loads(file.read_text()), (source, file)
        else:
            assert terminal == actual == expected, (source, terminal, actual)
    print(f"Matched {len(commands)} variable, function, file and script steps")
    return commands
