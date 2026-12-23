import importlib.util
from pathlib import Path
import re
import unittest

spec = importlib.util.spec_from_file_location("core_source", Path(__file__).parents[1] / "bin/core-source.py")
core_source = importlib.util.module_from_spec(spec)
spec.loader.exec_module(core_source)


class CoreSourceTests(unittest.TestCase):
    def wrap(self, core, newline="\n"):
        body = core_source.encode(core).replace("\n", newline)
        return f"before{newline}$__CoreText = @'{newline}{body}{newline}'@{newline}after{newline}"

    def test_round_trip_keeps_here_string_terminators_and_blank_lines(self):
        core = "\n#requires -Version 5.1\n$x = @'\ntext\n'@\n\n  '@ indented\n"
        _, decoded = core_source.decode(self.wrap(core))
        self.assertEqual(decoded, core)

    def test_round_trip_survives_crlf_checkout(self):
        core = "a\n'@\nb\n"
        _, decoded = core_source.decode(self.wrap(core, "\r\n"))
        self.assertEqual(decoded, core)

    def test_no_engine_line_can_end_the_here_string(self):
        body = core_source.encode("'@\n'@ x\n")
        self.assertFalse(re.search(r"(?m)^'@", body))

    def test_crlf_engine_is_refused(self):
        with self.assertRaises(ValueError):
            core_source.encode("a\r\nb")

    def test_host_engine_is_readable_and_versioned(self):
        source = (Path(__file__).parents[1] / "host.ps1").read_text(encoding="utf-8-sig")
        _, core = core_source.decode(source)
        self.assertRegex(core, r"\$global:Version\s*=\s*'\d+\.\d+\.\d+'")
        self.assertNotIn("__CoreB64Chunks", source)


if __name__ == "__main__":
    unittest.main()
