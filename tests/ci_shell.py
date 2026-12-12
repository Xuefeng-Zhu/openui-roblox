"""Exercise the shell configured for CI with disposable step scripts."""

import re
import shlex
import subprocess
import tempfile
import unittest
from pathlib import Path


class WorkflowShell(unittest.TestCase):
    def test_step_results(self):
        workflow = Path(".github/workflows/ci.yml").read_text()
        shells = re.findall(r"^\s*shell: (.+)$", workflow, re.MULTILINE)
        for shell in set(shells or ["bash"]):
            command = "bash -eo pipefail {0}" if shell == "bash" else shell
            for script, expected in [
                ("echo 'SCRIPT ERROR: probe' >&2", 1),
                ("echo 'ERROR: probe'", 1),
                ("exit 7", 7),
                ("echo 'WARNING: probe'", 0),
            ]:
                with self.subTest(shell=shell, script=script), tempfile.TemporaryDirectory() as tmp:
                    step = Path(tmp) / "step.sh"
                    step.write_text(script + "\n")
                    result = subprocess.run(
                        [arg.format(step) for arg in shlex.split(command)], capture_output=True
                    )
                    self.assertEqual(result.returncode, expected, result.stderr)


if __name__ == "__main__":
    unittest.main()
