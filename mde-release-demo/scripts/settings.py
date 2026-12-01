"""Print a value from mde-release-demo/settings.yml by its dotted path, for the shell scripts.

Usage: settings.py <path>     e.g. settings.py local.standing_ip
A list prints one item per line.
"""

import sys
from pathlib import Path

import yaml

SETTINGS = Path(__file__).resolve().parent.parent / "settings.yml"


def main() -> int:
    if len(sys.argv) != 2:
        print(__doc__, file=sys.stderr)
        return 2
    value = yaml.safe_load(SETTINGS.read_text(encoding="utf-8"))
    for key in sys.argv[1].split("."):
        if not isinstance(value, dict) or key not in value:
            print(f"settings.py: {sys.argv[1]} is not in {SETTINGS.name}", file=sys.stderr)
            return 1
        value = value[key]
    print("\n".join(map(str, value)) if isinstance(value, list) else value)
    return 0


if __name__ == "__main__":
    sys.exit(main())
