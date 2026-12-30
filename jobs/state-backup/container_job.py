"""Single-scope Azure Container Apps Job entry point."""

import datetime
import logging
import os
import sys

import job


def main(args):
    if len(args) != 1 or args[0] not in ("platform", "workload"):
        return 2
    scope = args[0]
    try:
        job.run(os.environ, datetime.datetime.now(datetime.timezone.utc), scope)
    except Exception:
        # Avoid including request URLs, secrets or state in console logs.
        logging.error("Backup failed for %s", scope)
        return 1
    return 0


if __name__ == "__main__":
    logging.basicConfig(level=logging.INFO)
    sys.exit(main(sys.argv[1:]))
