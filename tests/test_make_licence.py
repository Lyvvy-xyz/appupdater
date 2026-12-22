import base64
import datetime
import importlib.util
import io
import json
from pathlib import Path
import re
import unittest
from unittest.mock import patch

from cryptography.exceptions import InvalidSignature
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec
from cryptography.hazmat.primitives.asymmetric.utils import encode_dss_signature

spec = importlib.util.spec_from_file_location("make_licence", Path(__file__).parents[1] / "bin/make-licence.py")
make_licence = importlib.util.module_from_spec(spec)
spec.loader.exec_module(make_licence)

# The same shape Read-LicenceKey in host.ps1 accepts.
KEY_SHAPE = re.compile(r"^AU1\.([A-Za-z0-9_-]{8,2048})\.([A-Za-z0-9_-]{80,100})$")


def unb64(text):
    return base64.urlsafe_b64decode(text + "=" * (-len(text) % 4))


class MakeLicenceTests(unittest.TestCase):
    def setUp(self):
        self.private = ec.generate_private_key(ec.SECP256R1())
        self.pem = self.private.private_bytes(serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8,
                                              serialization.NoEncryption())

    def test_key_carries_terms_and_verifies(self):
        key = make_licence.make_key(self.pem, "Contoso Ltd", 2, datetime.date(2027, 6, 1), "AU-1")
        body, sig = KEY_SHAPE.match(key).groups()
        self.assertEqual(json.loads(unb64(body)), {"c": "Contoso Ltd", "s": 2, "x": "2027-06-01", "n": "AU-1"})
        raw = unb64(sig)
        self.assertEqual(len(raw), 64)
        der = encode_dss_signature(int.from_bytes(raw[:32], "big"), int.from_bytes(raw[32:], "big"))
        self.private.public_key().verify(der, unb64(body), ec.ECDSA(hashes.SHA256()))
        with self.assertRaises(InvalidSignature):
            self.private.public_key().verify(der, unb64(body).replace(b'"s":2', b'"s":9'), ec.ECDSA(hashes.SHA256()))

    def test_other_curves_are_refused(self):
        other = ec.generate_private_key(ec.SECP384R1()).private_bytes(
            serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8, serialization.NoEncryption())
        with self.assertRaises(ValueError):
            make_licence.make_key(other, "Contoso Ltd", 1, datetime.date(2027, 6, 1), "AU-1")

    def test_default_end_is_one_year_on(self):
        self.assertEqual(make_licence.one_year_after(datetime.date(2026, 12, 22)), datetime.date(2027, 12, 22))
        self.assertEqual(make_licence.one_year_after(datetime.date(2028, 2, 29)), datetime.date(2029, 2, 28))

    def test_command_line_reads_signing_key_from_stdin(self):
        stdin = io.TextIOWrapper(io.BytesIO(self.pem))
        out, err = io.StringIO(), io.StringIO()
        with patch("sys.stdin", stdin), patch("sys.stdout", out), patch("sys.stderr", err):
            make_licence.main(["--customer", " Fabrikam ", "--seats", "3", "--until", "2027-01-31", "--id", "AU-9"])
        body = json.loads(unb64(KEY_SHAPE.match(out.getvalue().strip()).group(1)))
        self.assertEqual(body, {"c": "Fabrikam", "s": 3, "x": "2027-01-31", "n": "AU-9"})
        self.assertIn("AU-9: Fabrikam, 3 seat(s), until 2027-01-31", err.getvalue())

    def test_zero_seats_is_refused(self):
        with patch("sys.stderr", io.StringIO()), self.assertRaises(SystemExit):
            make_licence.main(["--customer", "X", "--seats", "0"])


if __name__ == "__main__":
    unittest.main()
