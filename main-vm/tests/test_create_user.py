"""Offline tests: mock IPA/sudo; never create real accounts or change services."""
import errno
import json
import os
from pathlib import Path
import pty
import select
import subprocess
import tempfile
import time
import unittest


SCRIPT = Path(__file__).resolve().parents[1] / "create-user.sh"
MOCK = r'''#!/usr/bin/env python3
import json, os, sys
from pathlib import Path
name = Path(sys.argv[0]).name
args = sys.argv[1:]
root = Path(os.environ["MOCK_ROOT"])
mode = os.environ.get("MOCK_CASE", "")
with (root / "trace").open("a", encoding="utf-8") as stream:
    stream.write(json.dumps([name] + args, ensure_ascii=False) + "\n")
if name == "hostname":
    print("minos.lab.test")
elif name == "getent":
    sys.exit(0 if mode == "local" or args[-1] in ("root", "azureadmin") else 2)
elif name == "kinit":
    assert args == ["admin@LAB.TEST"], "Do not consume the user's first password change"
    sys.exit(1 if mode == "auth-failure" else 0)
elif name == "ipa":
    action = args[0]
    if action == "user-show":
        sys.exit(0 if mode == "existing" or (root / "created").exists() else 2)
    if action == "user-add":
        (root / "created").touch()
    if action == "sudorule-show":
        sys.exit(0 if mode == "rule-exists" or (root / "rule").exists() else 2)
    if action == "sudorule-add":
        if mode == "grant-failure":
            sys.exit(2)
        (root / "rule").touch()
elif name == "sudo":
    if args[0] == "sss_cache" and mode == "cache-failure":
        sys.exit(1)
    if args[:3] == ["-l", "-U", "tanaka"]:
        print("(ALL : ALL) ALL")
elif name == "id":
    print("uid=1664200002 gid=1664200002")
'''


class CreateUserTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.fixture = tempfile.TemporaryDirectory()
        cls.key = Path(cls.fixture.name) / "sample key"
        subprocess.run(
            ["ssh-keygen", "-q", "-t", "ed25519", "-N", "", "-f", str(cls.key)],
            check=True, capture_output=True,
        )
        cls.public_key = Path(str(cls.key) + ".pub")

    @classmethod
    def tearDownClass(cls):
        cls.fixture.cleanup()

    def run_script(self, args, mode="", input_text=""):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            binary = root / "bin"
            binary.mkdir()
            for name in ("hostname", "ipa", "kinit", "id", "getent", "sudo", "sss_cache", "systemctl"):
                path = binary / name
                path.write_text(MOCK, encoding="utf-8")
                path.chmod(0o755)
            env = dict(
                os.environ, PATH=str(binary) + ":" + os.environ["PATH"],
                MOCK_ROOT=str(root), MOCK_CASE=mode,
            )
            master, slave = pty.openpty()
            process = subprocess.Popen(
                ["bash", str(SCRIPT)] + list(map(str, args)),
                stdin=slave, stdout=slave, stderr=slave, env=env,
            )
            os.close(slave)
            output = bytearray()
            try:
                if input_text:
                    os.write(master, input_text.encode("utf-8"))
                deadline = time.monotonic() + 10
                while True:
                    if time.monotonic() > deadline:
                        process.kill()
                        self.fail("Script waited unexpectedly: " + output.decode("utf-8", "replace"))
                    readable, _, _ = select.select([master], [], [], 0.1)
                    if not readable:
                        continue
                    try:
                        chunk = os.read(master, 65536)
                    except OSError as error:
                        if error.errno == errno.EIO:
                            break
                        raise
                    if not chunk:
                        break
                    output.extend(chunk)
                process.wait(timeout=2)
            finally:
                if process.poll() is None:
                    process.kill()
                process.wait(timeout=2)
                os.close(master)
            trace = root / "trace"
            calls = [json.loads(line) for line in trace.read_text(encoding="utf-8").splitlines()] if trace.exists() else []
            return process.returncode, output.decode("utf-8", "replace"), calls, (root / "created").exists()

    def options(self, choice="no", login="tanaka", key=None):
        return [
            "--user", login, "--first", "Taro", "--last", "Tanaka",
            "--key", key or self.public_key, "--sudo", choice,
        ]

    def test_help_and_invalid_arguments_do_not_authenticate(self):
        for args in (["--help"], ["--unknown"], ["--user"]):
            code, _, calls, created = self.run_script(args)
            self.assertEqual(code == 0, args == ["--help"])
            self.assertEqual(calls, [])
            self.assertFalse(created)

    def test_without_sudo_creates_only_the_user(self):
        code, output, calls, created = self.run_script(self.options("no", "suzuki.dev"))
        self.assertEqual(code, 0, output)
        self.assertTrue(created)
        add = next(call for call in calls if call[:2] == ["ipa", "user-add"])
        self.assertEqual(add[2], "suzuki.dev")
        self.assertIn("--homedir=/home/suzuki.dev", add)
        self.assertIn("--password", add)
        self.assertTrue(any(arg.startswith("--sshpubkey=ssh-ed25519 ") for arg in add))
        self.assertFalse(any(call[0] == "sudo" or (call[0] == "ipa" and call[1].startswith("sudorule")) for call in calls))
        self.assertEqual([call for call in calls if call[0] == "kinit"], [["kinit", "admin@LAB.TEST"]])

    def test_with_sudo_limits_scope_and_refreshes_cache(self):
        code, output, calls, created = self.run_script(self.options("yes"))
        self.assertEqual(code, 0, output)
        self.assertTrue(created)
        self.assertIn(["ipa", "sudorule-add-option", "minos-tanaka-admin", "--sudooption=authenticate"], calls)
        self.assertIn(["ipa", "sudorule-add-host", "minos-tanaka-admin", "--hosts=minos.lab.test"], calls)
        grant = ["ipa", "sudorule-add-user", "minos-tanaka-admin", "--users=tanaka"]
        refresh = ["sudo", "sss_cache", "-R", "-d", "lab.test"]
        self.assertLess(calls.index(grant), calls.index(refresh))
        self.assertIn(["sudo", "systemctl", "restart", "sssd"], calls)
        self.assertIn(["sudo", "-l", "-U", "tanaka"], calls)
        flattened = [item for call in calls for item in call]
        self.assertNotIn("--hostcat=all", flattened)
        self.assertNotIn("--usercat=all", flattened)
        self.assertNotIn("--sudooption=!authenticate", flattened)
        self.assertEqual([call for call in calls if call[0] == "kinit"], [["kinit", "admin@LAB.TEST"]])

    def test_interactive_fields_and_default_no(self):
        answers = "yamada\nHanako\nYamada\n{}\n\n".format(self.public_key)
        code, output, calls, _ = self.run_script([], input_text=answers)
        self.assertEqual(code, 0, output)
        add = next(call for call in calls if call[:2] == ["ipa", "user-add"])
        self.assertEqual(add[2], "yamada")
        self.assertIn("--first=Hanako", add)
        self.assertFalse(any(call[0] == "sudo" for call in calls))

    def test_interactive_yes(self):
        args = self.options()[:-2]
        code, output, calls, _ = self.run_script(args, input_text="YES\n")
        self.assertEqual(code, 0, output)
        self.assertTrue(any(call[:2] == ["ipa", "sudorule-add"] for call in calls))

    def test_existing_user_and_rule_are_not_overwritten(self):
        for mode in ("existing", "rule-exists", "local"):
            code, _, calls, created = self.run_script(self.options("yes"), mode=mode)
            self.assertNotEqual(code, 0)
            self.assertFalse(created)
            self.assertFalse(any(call[:2] == ["ipa", "user-add"] for call in calls))

    def test_invalid_name_choice_and_keys_stop_before_authentication(self):
        for options in (self.options(login="-bad"), self.options(choice="maybe"), self.options(key=self.key)):
            code, _, calls, created = self.run_script(options)
            self.assertNotEqual(code, 0)
            self.assertFalse(created)
            self.assertFalse(any(call[0] == "kinit" for call in calls))
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "multiple.pub"
            path.write_text(self.public_key.read_text() * 2)
            code, _, calls, _ = self.run_script(self.options(key=path))
            self.assertNotEqual(code, 0)
            self.assertFalse(any(call[0] == "kinit" for call in calls))

    def test_admin_auth_failure_creates_nothing(self):
        code, _, calls, created = self.run_script(self.options(), mode="auth-failure")
        self.assertNotEqual(code, 0)
        self.assertFalse(created)
        self.assertFalse(any(call[0] == "ipa" for call in calls))

    def test_partial_failure_keeps_user_and_reports_recovery(self):
        for mode in ("grant-failure", "cache-failure"):
            code, output, calls, created = self.run_script(self.options("yes"), mode=mode)
            self.assertNotEqual(code, 0)
            self.assertTrue(created)
            self.assertIn("The IPA user already exists", output)
            self.assertFalse(any(call[0] == "ipa" and call[1] in ("user-del", "passwd") for call in calls))


if __name__ == "__main__":
    unittest.main()
