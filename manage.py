#!/usr/bin/env python
"""Django's command-line utility for administrative tasks."""
import os
import sys
from pathlib import Path


# Python Embedded for Windows does not add the script directory to sys.path.
# Adding only this project's root keeps management commands self-contained.
PROJECT_ROOT = Path(__file__).resolve().parent
if str(PROJECT_ROOT) not in sys.path:
    sys.path.insert(0, str(PROJECT_ROOT))
PROJECT_LIBS = PROJECT_ROOT / 'libs'
if PROJECT_LIBS.is_dir() and str(PROJECT_LIBS) not in sys.path:
    # Keeps dependencies isolated when the server uses Python Embedded.
    sys.path.insert(0, str(PROJECT_LIBS))


def main():
    """Run administrative tasks."""
    os.environ.setdefault('DJANGO_SETTINGS_MODULE', 'Landing_claro.settings')
    try:
        from django.core.management import execute_from_command_line
    except ImportError as exc:
        raise ImportError(
            "Couldn't import Django. Are you sure it's installed and "
            "available on your PYTHONPATH environment variable? Did you "
            "forget to activate a virtual environment?"
        ) from exc
    execute_from_command_line(sys.argv)


if __name__ == '__main__':
    main()
