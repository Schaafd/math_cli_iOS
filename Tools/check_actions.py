"""Check the App Intents metadata Xcode placed in a built app."""
import json
import sys
from pathlib import Path


EXPECTED = {
    "CalculateWithMath",
    "LookUpMathCommand",
    "OpenGraphingCalculator",
    "OpenScientificCalculator",
    "TypesetEquation",
}


def verify(folder: Path) -> None:
    path = folder / "Metadata.appintents" / "extract.actionsdata"
    data = json.loads(path.read_bytes())
    actions = set(data.get("actions", {}))
    shortcuts = data.get("autoShortcuts", [])
    if not EXPECTED <= actions:
        raise SystemExit(f"Missing compiled actions: {sorted(EXPECTED - actions)}")
    if len(shortcuts) != len(EXPECTED) or {item["actionIdentifier"] for item in shortcuts} != EXPECTED:
        raise SystemExit("Check the compiled App Shortcuts provider.")
    for shortcut in shortcuts:
        phrases = shortcut.get("phraseTemplates", [])
        if not any("${applicationName}" in entry.get("key", "") for entry in phrases):
            raise SystemExit(f"No app-name phrase for {shortcut['actionIdentifier']}")
    print("Verified all five compiled App Intents and their App Shortcut phrases.")


if __name__ == "__main__":
    verify(Path(sys.argv[1]))
