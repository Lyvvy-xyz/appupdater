#!/usr/bin/env python3
"""Make an AppUpdater licence key.

The signing key's PEM is read from standard input, so it never lands on disk:

    ssh api-appupdater vault.get projects/appupdater/licence-signing-key \
      | python3 bin/make-licence.py --customer "Contoso Ltd" --seats 2

The key is AU1.<base64url JSON>.<base64url signature>; Read-LicenceKey in host.ps1 checks it
against the public key in Get-LicenceTerms. The signature is ECDSA P-256 over SHA-256 in the
64-byte r||s form that .NET's ECDsa.VerifyData expects.
"""
import argparse
import base64
import datetime
import json
import secrets
import sys

from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec
from cryptography.hazmat.primitives.asymmetric.utils import decode_dss_signature


def b64url(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


def one_year_after(day: datetime.date) -> datetime.date:
    try:
        return day.replace(year=day.year + 1)
    except ValueError:
        return day.replace(year=day.year + 1, day=28)


def make_key(private_pem: bytes, customer: str, seats: int, until: datetime.date, key_id: str) -> str:
    private = serialization.load_pem_private_key(private_pem, password=None)
    if not isinstance(private, ec.EllipticCurvePrivateKey) or private.curve.name != "secp256r1":
        raise ValueError("the signing key must be an EC P-256 private key")
    body = json.dumps({"c": customer, "s": seats, "x": until.isoformat(), "n": key_id},
                      separators=(",", ":"), ensure_ascii=False).encode()
    r, s = decode_dss_signature(private.sign(body, ec.ECDSA(hashes.SHA256())))
    return "AU1." + b64url(body) + "." + b64url(r.to_bytes(32, "big") + s.to_bytes(32, "big"))


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description="Make an AppUpdater licence key from a signing key on stdin.")
    parser.add_argument("--customer", required=True, help="who the licence is for, shown in the app")
    parser.add_argument("--seats", type=int, default=1, help="number of admin seats (default 1)")
    parser.add_argument("--until", type=datetime.date.fromisoformat,
                        help="last day the key works, YYYY-MM-DD (default one year from today)")
    parser.add_argument("--id", dest="key_id", help="key id for your records (default AU-<date>-<random>)")
    args = parser.parse_args(argv)
    if args.seats < 1:
        parser.error("--seats must be at least 1")
    today = datetime.date.today()
    until = args.until or one_year_after(today)
    key_id = args.key_id or f"AU-{today:%Y%m%d}-{secrets.token_hex(3).upper()}"
    print(make_key(sys.stdin.buffer.read(), args.customer.strip(), args.seats, until, key_id))
    print(f"{key_id}: {args.customer.strip()}, {args.seats} seat(s), until {until}", file=sys.stderr)
    return 0


if __name__ == "__main__":
    sys.exit(main())
