"""Production Waitress entry point used by the Windows supervisor."""

import os
import sys
import threading
from pathlib import Path

PROJECT_ROOT = Path(__file__).resolve().parent.parent
if str(PROJECT_ROOT) not in sys.path:
    # Python Embedded does not automatically include the script directory.
    sys.path.insert(0, str(PROJECT_ROOT))
PROJECT_LIBS = PROJECT_ROOT / 'libs'
if PROJECT_LIBS.is_dir() and str(PROJECT_LIBS) not in sys.path:
    sys.path.insert(0, str(PROJECT_LIBS))

from django.db import connections
from waitress.server import create_server
from Landing_claro.wsgi import application


def main():
    stop_file = os.getenv('PORTAL_STOP_FILE', '').strip()
    server = create_server(
        application,
        host=os.getenv('WAITRESS_HOST', '0.0.0.0'),
        port=int(os.getenv('WAITRESS_PORT', '8008')),
        threads=int(os.getenv('WAITRESS_THREADS', '8')),
        channel_timeout=int(os.getenv('WAITRESS_CHANNEL_TIMEOUT', '120')),
    )
    monitor_finished = threading.Event()

    def monitor_stop_request():
        if not stop_file:
            return
        while not monitor_finished.wait(1):
            if Path(stop_file).exists():
                server.close()
                return

    monitor = threading.Thread(
        target=monitor_stop_request,
        name='portal-stop-monitor',
        daemon=True,
    )
    monitor.start()

    try:
        server.run()
    except KeyboardInterrupt:
        pass
    except OSError:
        # Closing the listening socket from the stop-monitor interrupts the
        # select loop. That is an expected, controlled shutdown on Windows.
        if not stop_file or not Path(stop_file).exists():
            raise
    finally:
        monitor_finished.set()
        server.close()
        connections.close_all()


if __name__ == '__main__':
    main()
