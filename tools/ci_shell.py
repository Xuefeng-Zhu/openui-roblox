"""Run a GitHub Actions Bash step and fail on errors logged with exit code zero."""

import re
import subprocess
import sys

color = re.compile(rb"\x1b\[[0-9;]*m")
error = re.compile(rb"^\s*(?:SCRIPT )?ERROR:", re.IGNORECASE)

with subprocess.Popen(
    ["bash", "--noprofile", "--norc", "-eo", "pipefail", sys.argv[1]],
    stdout=subprocess.PIPE,
    stderr=subprocess.STDOUT,
) as step:
    failed = False
    for line in step.stdout:
        sys.stdout.buffer.write(line)
        sys.stdout.buffer.flush()
        if error.match(color.sub(b"", line)):
            failed = True
    sys.exit(step.wait() or int(failed))
