"""Project-budget credential regressions. All credentials below are fake sentinels."""
import importlib.util
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

spec = importlib.util.spec_from_file_location(
    "campaign_credentials", Path(__file__).resolve().parents[1] /
    "scripts/qa/campaign_credentials.py")
credentials = importlib.util.module_from_spec(spec)
spec.loader.exec_module(credentials)


class ProjectCredentialContract(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        self.root = Path(self.directory.name)
        self.key_file = self.root / "keys"

    def write(self, text):
        self.key_file.write_text(text, encoding="utf-8")
        self.key_file.chmod(0o600)

    def load(self, names=("OPENAI_API_KEY",), env=None):
        return credentials.load_credentials(names, key_file=self.key_file,
                                            environ={} if env is None else env)

    def test_selects_project_between_two_other_projects(self):
        for header in ("nimagent", "[NimAgentLibrary]", "# nimagent", "## NimAgentLibrary:"):
            with self.subTest(header=header):
                self.write("OPENAI_API_KEY=unscoped-before\n"
                           "[elsewhere]\nOPENAI_API_KEY=other-before\n"
                           f"{header}\nOPENAI_API_KEY=project-openai\n"
                           "OLLAMA_API_KEY=project-ollama\n"
                           "next_project\nOPENAI_API_KEY=other-after\n")
                loaded = self.load(("OPENAI_API_KEY", "OLLAMA_API_KEY"))
                self.assertEqual(dict(loaded), {"OPENAI_API_KEY": "project-openai",
                                               "OLLAMA_API_KEY": "project-ollama"})

    def test_unknown_section_cannot_supply_a_missing_project_key(self):
        for boundary in ("another_project", "# another_project", "[Another Project]",
                         "# Another Project", "# NimAgent production", "[nimagent-prod]"):
            with self.subTest(boundary=boundary):
                self.write(f"nimagent\nOLLAMA_API_KEY=project\n{boundary}\n"
                           "OPENAI_API_KEY=wrong-project-secret\n")
                with self.assertRaises(credentials.CredentialError) as failure:
                    self.load()
                self.assertNotIn("wrong-project-secret", str(failure.exception))

    def test_operator_yek_layout_with_blank_lines_between_project_keys(self):
        for heading in ("nimagent", "NimAgentLibrary"):
            with self.subTest(heading=heading):
                self.write("NimFactory\nOPENAI_API_KEY=foreign-before\n\n"
                           "OLLAMA_API_KEY=foreign-ollama-before\n\n\n"
                           f"{heading}\n\nOPENAI_API_KEY=project-openai\n\n"
                           "OLLAMA_API_KEY=project-ollama\n\n\n"
                           "Companion\nOPENAI_API_KEY=foreign-after\n\n"
                           "OLLAMA_API_KEY=foreign-ollama-after\n")
                self.assertEqual(dict(self.load(("OPENAI_API_KEY", "OLLAMA_API_KEY"))),
                                 {"OPENAI_API_KEY": "project-openai",
                                  "OLLAMA_API_KEY": "project-ollama"})

    def test_no_substring_or_unscoped_fallback(self):
        for text in ("OPENAI_API_KEY=global\n", "[nimagent-prod]\nOPENAI_API_KEY=prod\n",
                     "# notnimagent\nOPENAI_API_KEY=other\n"):
            with self.subTest(text=text):
                self.write(text)
                with self.assertRaises(credentials.CredentialError):
                    self.load(env={"OPENAI_API_KEY": "global-environment"})

    def test_omnitest_explicit_markdown_layout(self):
        for heading in ("## NimAgentLibrary :", "nimagent :", "NimAgentLibrary=", "[NimAgent]"):
            with self.subTest(heading=heading):
                self.write("## unrelated :\nollama_key wrong-before\n"
                           f"{heading}\n"
                           "ollama_key project-ollama\nopenai_api_key: project-openai\n"
                           "OtherProject=\nOLLAMA_API_KEY=wrong-after\n")
                self.assertEqual(dict(self.load(("OPENAI_API_KEY", "OLLAMA_API_KEY"))),
                                 {"OPENAI_API_KEY": "project-openai",
                                  "OLLAMA_API_KEY": "project-ollama"})

    def test_empty_unknown_assignment_is_a_scope_boundary(self):
        for boundary in ("OtherProject=", "OTHER_VAR =", "## OtherProject :", "# Some other project"):
            self.write("nimagent\nOPENAI_API_KEY=project-openai\n" + boundary +
                       "\nollama_key foreign-key\n")
            with self.assertRaises(credentials.CredentialError) as failure:
                self.load(("OLLAMA_API_KEY",))
            self.assertNotIn("foreign-key", str(failure.exception))

    def test_alias_duplicates_and_empty_values_never_fall_back(self):
        for value in ("ollama_key project-one\nOLLAMA_API_KEY=project-two",
                      "ollama_key: ", "OLLAMA_API_KEY="):
            self.write("## nimagent :\n" + value + "\nOtherProject=\nOLLAMA_API_KEY=foreign")
            with self.assertRaises(credentials.CredentialError):
                self.load(("OLLAMA_API_KEY",), {"OLLAMA_API_KEY": "unscoped"})

    def test_generic_environment_cannot_override_project_file(self):
        self.write("nimagent\nOPENAI_API_KEY=project\n")
        loaded = self.load(env={"OPENAI_API_KEY": "foreign-budget",
                                "OLLAMA_API_KEY": "foreign-ollama"})
        self.assertEqual(loaded["OPENAI_API_KEY"], "project")
        self.assertEqual(dict(loaded.sources), {"OPENAI_API_KEY": "file:nimagent"})

    def test_explicit_project_environment_precedence(self):
        self.write("nimagent\nOPENAI_API_KEY=file-value\nOLLAMA_API_KEY=ollama-file\n")
        env = {"NIMAGENTLIBRARY_OPENAI_API_KEY": "explicit-project",
               "OPENAI_API_KEY": "unrelated"}
        loaded = self.load(("OPENAI_API_KEY", "OLLAMA_API_KEY"), env)
        self.assertEqual(loaded["OPENAI_API_KEY"], "explicit-project")
        self.assertEqual(loaded["OLLAMA_API_KEY"], "ollama-file")
        self.assertEqual(loaded.sources["OPENAI_API_KEY"],
                         "environment:NIMAGENTLIBRARY_OPENAI_API_KEY")

    def test_scoped_environment_needs_no_file(self):
        loaded = self.load(env={"NIMAGENT_OPENAI_API_KEY": "project-only"})
        self.assertEqual(loaded["OPENAI_API_KEY"], "project-only")
        self.assertFalse(self.key_file.exists())

    def test_alias_environment_conflict_is_refused_without_values(self):
        with self.assertRaises(credentials.CredentialError) as failure:
            self.load(env={"NIMAGENT_OPENAI_API_KEY": "first-private-value",
                           "NIMAGENTLIBRARY_OPENAI_API_KEY": "second-private-value"})
        self.assertNotIn("first-private-value", str(failure.exception))
        self.assertNotIn("second-private-value", repr(failure.exception))

    def test_equal_environment_aliases_are_unambiguous(self):
        loaded = self.load(env={"NIMAGENT_OPENAI_API_KEY": "same-project",
                                "NIMAGENTLIBRARY_OPENAI_API_KEY": "same-project"})
        self.assertEqual(loaded["OPENAI_API_KEY"], "same-project")

    def test_file_duplicates_and_alias_sections_are_refused(self):
        for text in ("nimagent\nOPENAI_API_KEY=one\nOPENAI_API_KEY=one\n",
                     "nimagent\nOPENAI_API_KEY=one\n[nimagentlibrary]\nOPENAI_API_KEY=two\n",
                     "nimagent\nOPENAI_API_KEY=one\n# nimagent\nOLLAMA_API_KEY=two\n"):
            with self.subTest(text=text):
                self.write(text)
                with self.assertRaises(credentials.CredentialError):
                    self.load()

    def test_empty_values_never_fall_back_to_global_environment(self):
        for value in ("", "''", '""', "# empty"):
            with self.subTest(value=value):
                self.write(f"nimagent\nOPENAI_API_KEY={value}\n")
                with self.assertRaises(credentials.CredentialError):
                    self.load(env={"OPENAI_API_KEY": "wrong-budget"})

    def test_blank_environment_alias_is_absent_and_whitespace_is_invalid(self):
        self.write("nimagent\nOPENAI_API_KEY=file-value\n")
        self.assertEqual(self.load(env={"NIMAGENT_OPENAI_API_KEY": ""})["OPENAI_API_KEY"],
                         "file-value")
        for value in (" ", "value\nheader", "value\x00suffix"):
            with self.assertRaises(credentials.CredentialError):
                self.load(env={"NIMAGENT_OPENAI_API_KEY": value})

    def test_shell_metacharacters_are_literal_and_never_executed(self):
        marker = self.root / "must-not-exist"
        value = f"$(touch {marker}) `${{HOME}}`"
        self.write(f"nimagent\nexport OPENAI_API_KEY = '{value}' # literal\n")
        loaded = self.load()
        self.assertEqual(loaded["OPENAI_API_KEY"], value)
        self.assertFalse(marker.exists())

    def test_separator_and_trailing_comment_support(self):
        self.write("# nimagent\n# ---\n\nexport OPENAI_API_KEY = fake-token # explanation\n")
        self.assertEqual(self.load()["OPENAI_API_KEY"], "fake-token")

    def test_malformed_assignment_errors_do_not_echo_secret_line(self):
        for value in ('"PRIVATE-ONE', '"PRIVATE-TWO"; touch bad', 'PRIVATE THREE',
                      "'PRIVATE-FOUR'bad"):
            self.write(f"nimagent\nOPENAI_API_KEY={value}\n")
            with self.assertRaises(credentials.CredentialError) as failure:
                self.load()
            self.assertNotIn("PRIVATE", str(failure.exception))
            self.assertIn("line 2", str(failure.exception))

    def test_unsupported_active_syntax_fails_closed(self):
        self.write("nimagent\nOther Project\nOPENAI_API_KEY=wrong-project\n")
        with self.assertRaises(credentials.CredentialError):
            self.load()

    def test_only_requested_provider_is_exposed(self):
        self.write("nimagent\nOPENAI_API_KEY=project-openai\nOLLAMA_API_KEY=project-ollama\n")
        loaded = self.load()
        self.assertEqual(list(loaded), ["OPENAI_API_KEY"])
        self.assertNotIn("project-openai", repr(loaded))
        self.assertNotIn("project-ollama", str(loaded))
        self.assertNotIn("project-openai", json.dumps(dict(loaded.sources)))
        with self.assertRaises(TypeError):
            loaded.sources["OPENAI_API_KEY"] = "changed"

    def test_empty_request_does_not_read_file(self):
        with mock.patch.object(credentials, "_read_private_file", side_effect=AssertionError("read")):
            self.assertEqual(dict(self.load(())), {})

    def test_unknown_requested_names_and_string_argument_are_rejected(self):
        for names in (("UNSUPPORTED_SECRET",), "OPENAI_API_KEY"):
            with self.assertRaises(credentials.CredentialError):
                self.load(names)

    def test_non_utf8_file_error_has_no_bytes(self):
        self.key_file.write_bytes(b"nimagent\nOPENAI_API_KEY=PRIVATE\xff\n")
        self.key_file.chmod(0o600)
        with self.assertRaises(credentials.CredentialError) as failure:
            self.load()
        self.assertNotIn("PRIVATE", str(failure.exception))

    @unittest.skipUnless(os.name == "posix", "POSIX read-access contract")
    def test_readable_file_mode_and_owner_are_operator_policy(self):
        self.write("nimagent\nOPENAI_API_KEY=fake\n")
        if os.geteuid() == 0:
            os.chown(self.key_file, 65534, 65534)
        for mode in (0o400, 0o600, 0o640, 0o644, 0o664):
            with self.subTest(mode=mode):
                self.key_file.chmod(mode)
                before = self.key_file.stat()
                for shared in (False, True):
                    loaded = credentials.load_credentials(("OPENAI_API_KEY",), environ={},
                        key_file=self.key_file, allow_shared_file=shared)
                    self.assertEqual(loaded["OPENAI_API_KEY"], "fake")
                after = self.key_file.stat()
                self.assertEqual((before.st_uid, before.st_gid, before.st_mode),
                                 (after.st_uid, after.st_gid, after.st_mode))
        self.assertEqual(self.key_file.read_text(), "nimagent\nOPENAI_API_KEY=fake\n")

    @unittest.skipUnless(os.name == "posix", "POSIX read-safety contract")
    def test_symlink_directory_and_fifo_are_rejected(self):
        self.write("nimagent\nOPENAI_API_KEY=fake\n")
        link = self.root / "link"
        link.symlink_to(self.key_file)
        for path in (link, self.root):
            with self.assertRaises(credentials.CredentialError):
                credentials.load_credentials(("OPENAI_API_KEY",), environ={}, key_file=path)
        fifo = self.root / "fifo"
        os.mkfifo(fifo, 0o600)
        with self.assertRaises(credentials.CredentialError):
            credentials.load_credentials(("OPENAI_API_KEY",), environ={}, key_file=fifo)

    def test_size_limit_precedes_read(self):
        self.write("nimagent\nOPENAI_API_KEY=fake\n")
        with mock.patch.object(credentials, "MAX_KEY_FILE_BYTES", 4):
            with self.assertRaises(credentials.CredentialError):
                self.load()

    def test_subprocess_environments_expose_only_explicitly_requested_key(self):
        env = {"PATH": os.environ.get("PATH", ""), "HOME": str(self.root),
               "OPENAI_API_KEY": "foreign-openai", "OLLAMA_API_KEY": "foreign-ollama",
               "NIMAGENT_OPENAI_API_KEY": "project-key", "GH_TOKEN": "git-private",
               "DATABASE_URL": "database-private", "OTHER_API_KEY": "other-private",
               "HTTPS_PROXY": "http://user:password@proxy", "PYTHONPATH": "injection",
               "LD_PRELOAD": "injection", "GIT_CONFIG_COUNT": "1"}
        offline = credentials.sanitized_environment(env)
        command = [sys.executable, "-I", "-c", "import json,os; print(json.dumps(dict(os.environ)))"]
        observed = json.loads(subprocess.check_output(command, env=offline, text=True))
        for name in env:
            if name not in ("PATH", "HOME"):
                self.assertNotIn(name, observed)
        live = dict(offline)
        live.update(self.load(env=env))
        observed = json.loads(subprocess.check_output(command, env=live, text=True))
        self.assertEqual(observed["OPENAI_API_KEY"], "project-key")
        self.assertNotIn("OLLAMA_API_KEY", observed)
        self.assertNotIn("NIMAGENT_OPENAI_API_KEY", observed)
        self.assertNotIn("GH_TOKEN", observed)


if __name__ == "__main__":
    unittest.main()

