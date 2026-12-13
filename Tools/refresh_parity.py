"""Generate portable, offline reference cases using a trusted local Math CLI checkout.

Run with the CLI virtualenv and all extras. No Python code runs on the phone.
"""
from __future__ import annotations

import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path

DEST = Path(__file__).resolve().parents[1]


def write(path, content):
    path.parent.mkdir(exist_ok=True, parents=True)
    path.write_text(json.dumps(content, allow_nan=False, ensure_ascii=False, indent=2) + "\n")


def normalize(result, *, real_spectrum=False):
    # NumPy versions may return the real spectrum as complex arrays. Drop
    # only zero imaginary parts in those two fixtures. Keep complex arithmetic
    # typed even when its result happens to lie on the real axis.
    if isinstance(result, complex):
        if real_spectrum and result.imag == 0:
            return float(result.real)
        # Complex libm results can differ in the last bit across Python
        # builds. Retain 15 significant digits, well beyond the test precision.
        return {"real": float(f"{result.real:.15g}"), "imaginary": float(f"{result.imag:.15g}")}
    if isinstance(result, (list, tuple)):
        return [normalize(x, real_spectrum=real_spectrum) for x in result]
    if isinstance(result, dict):
        return {str(k): normalize(v, real_spectrum=real_spectrum) for k, v in result.items()}
    if hasattr(result, "tolist"):
        return normalize(result.tolist(), real_spectrum=real_spectrum)
    return result


def guide(catalog):
    lines = [
        "# Command catalog", "",
        "Pick a command in **Library** to see the syntax, pin it or open an example. "
        "Review filenames before running import, export or script commands. "
        "For the tables below, load the example data in **Library → Memory** first.",
        "",
        "Generated from the terminal reference by [refresh_parity.py](../Tools/refresh_parity.py). "
        "Read [Compatibility and limits](PARITY.md) for platform differences.", "",
    ]
    for category in sorted({item["category"] for item in catalog.values()}):
        heading = category.replace("_", " ").capitalize()
        lines.extend([f"## {heading}", "", "| Command | Example |", "| --- | --- |"])
        for name, item in sorted(catalog.items()):
            if item["category"] == category:
                example = item["example"].replace("|", r"\|").replace("\n", " ")
                lines.append(f"| `{name}` | `{example}` |")
        lines.append("")
    (DEST / "Docs/COMMANDS.md").write_text("\n".join(lines), encoding="utf-8")


def export_example(manager):
    """A real terminal notebook for the app's model and SwiftData tests."""
    from cli.command_engine import MathCommandEngine
    from utils.sessions import SessionManager

    sessions = SessionManager(config_dir=Path.cwd() / "example-sessions")
    sessions.create_session("Bridge")
    engine = MathCommandEngine(manager, manager.get_operations_metadata(), session_manager=sessions)
    for line in ("radius = 12", "def double x = multiply $x 2", "double $radius", "export_session Bridge.json"):
        engine.execute(line)
    document = json.loads(Path("Bridge.json").read_text())
    # Only wall-clock timestamps vary between fixture generations.
    document["exported_at"] = "2025-01-01T12:00:05.000000"
    for i, row in enumerate(document["history"]):
        row["timestamp"] = f"2025-01-01T12:00:0{i}.000000"
    write(DEST / "MathCLITests/Fixtures/Bridge.json", document)


def generate(cli):
    from cli.command_engine import MathCommandEngine
    from cli.command_parser import format_operation_usage
    from cli.examples import example_for
    from core.plugin_manager import PluginManager

    fixtures = cli / "tests/fixtures"
    revision = subprocess.check_output(["git", "-C", str(cli), "rev-parse", "HEAD"], text=True).strip()
    manager = PluginManager()
    manager.discover_plugins()
    if manager.get_unavailable_plugins():
        raise RuntimeError("Install all CLI extras first")
    metadata = manager.get_operations_metadata()
    catalog = {}
    for name, info in sorted(metadata.items()):
        if name.startswith("_"):
            continue
        catalog[name] = dict(
            example=example_for(name, info),
            usage=format_operation_usage(name, info),
            help=info["help"],
            category=info["category"],
        )

    def execute(command):
        engine = MathCommandEngine(manager, metadata, record_history=False)
        spectrum = command.split()[0] in {"eigenvalues", "eigenvectors"}
        return normalize(engine.execute(command).result, real_spectrum=spectrum)

    # Keep examples and answers separate. Test fixtures are never part of the app.
    examples = []
    for sample in json.loads((fixtures / "swift_samples.json").read_text())["samples"]:
        command = sample["input"]
        examples.append({"input": command, "value": execute(command)})
    workflows = json.loads((fixtures / "portable_calculations.json").read_text())["cases"]
    write(DEST / "MathCLI/Resources/Commands.json", catalog)
    guide(catalog)
    write(
        DEST / "MathCLITests/Fixtures/Terminal.json",
        {"source": revision, "samples": examples, "cases": workflows},
    )
    export_example(manager)


if __name__ == "__main__":
    source = Path(sys.argv[1]).resolve(strict=True)
    sys.path.insert(0, str(source))
    with tempfile.TemporaryDirectory() as work:
        for key in ("HOME", "USERPROFILE", "APPDATA", "XDG_CONFIG_HOME"):
            os.environ[key] = work
        os.chdir(work)
        generate(source)
