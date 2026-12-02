#!/usr/bin/env python3
"""Sign locally built macOS bundles with a persistent, certificate-pinned identity.

Build host: macOS 15 or later. Pass nested frameworks before the enclosing app.
This identity is for local development. For distribution use Developer ID.
macOS may ask for privacy permissions again when moving from ad-hoc signing.
"""

import argparse
import errno
import os
from pathlib import Path
import platform
import stat
import subprocess
import tempfile


CERTIFICATE_CONFIG = """[ req ]
prompt = no
distinguished_name = name
x509_extensions = signing
[ name ]
CN = PaperClip Local Build Signing
[ signing ]
basicConstraints = critical,CA:FALSE
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
"""


def check_private(path: Path, *, directory: bool = False) -> None:
    details = path.lstat()
    is_expected_type = stat.S_ISDIR(details.st_mode) if directory else stat.S_ISREG(details.st_mode)
    allowed_mode = 0o700 if directory else 0o600
    if not is_expected_type or details.st_uid != os.getuid() or stat.S_IMODE(details.st_mode) != allowed_mode:
        raise RuntimeError(f"Expected an owner-only {'directory' if directory else 'file'} at {path}")


def create_identity(storage: Path, identity: Path) -> None:
    with tempfile.TemporaryDirectory(prefix=".new-identity-", dir=storage) as scratch:
        work = Path(scratch)
        publish = work / "identity"
        publish.mkdir(mode=0o700)
        password = publish / "passphrase"
        archive = publish / "signing.p12"
        config = work / "certificate.conf"
        private_password = work / "private-passphrase"
        private_key = work / "private.pem"
        certificate = work / "certificate.pem"
        config.write_text(CERTIFICATE_CONFIG, encoding="utf-8")

        for secret in [password, private_password]:
            with secret.open("wb") as output:
                subprocess.run(["/usr/bin/openssl", "rand", "-hex", "32"], stdout=output, check=True)
        subprocess.run([
            "/usr/bin/openssl", "req", "-x509", "-newkey", "rsa:3072", "-sha256", "-days", "3650",
            "-config", str(config), "-passout", f"file:{private_password}",
            "-keyout", str(private_key), "-out", str(certificate),
        ], check=True)
        subprocess.run([
            "/usr/bin/openssl", "pkcs12", "-export", "-inkey", str(private_key), "-in", str(certificate),
            "-passin", f"file:{private_password}", "-passout", f"file:{password}", "-out", str(archive),
        ], check=True)
        check_private(password)
        check_private(archive)

        try:
            # Atomic publication keeps overlapping builds on the same identity.
            publish.rename(identity)
        except OSError as error:
            if error.errno not in (errno.EEXIST, errno.ENOTEMPTY):
                raise


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--identity-directory", type=Path,
        default=Path.home() / "Library/Application Support/PaperClip Build Signing",
        help="Use a separate location for the local signing identity.",
    )
    parser.add_argument("bundle", type=Path, nargs="+", help="Sign bundles from the innermost framework to the app.")
    args = parser.parse_args()
    if platform.system() != "Darwin" or int(platform.mac_ver()[0].split(".")[0]) < 15:
        parser.error("Local signing requires macOS 15 or later on the build Mac.")

    os.umask(0o077)
    storage = args.identity_directory.expanduser()
    storage.mkdir(mode=0o700, parents=True, exist_ok=True)
    check_private(storage, directory=True)
    identity = storage / "identity"
    if not identity.exists():
        create_identity(storage, identity)
    check_private(identity, directory=True)
    archive = identity / "signing.p12"
    password = identity / "passphrase"
    check_private(archive)
    check_private(password)

    source = Path(__file__).resolve().parent / "local-signing/SignBundle.m"
    with tempfile.TemporaryDirectory(prefix="paperclip-local-signer-") as scratch:
        signer = Path(scratch) / "sign-bundle"
        subprocess.run([
            "/usr/bin/xcrun", "clang", "-fobjc-arc", "-framework", "Foundation", "-framework", "Security",
            str(source), "-o", str(signer),
        ], check=True)
        subprocess.run([signer, archive, password, *args.bundle], check=True)
    for bundle in args.bundle:
        subprocess.run(["/usr/bin/codesign", "--verify", "--strict", bundle], check=True)


if __name__ == "__main__":
    try:
        main()
    except (OSError, RuntimeError, subprocess.CalledProcessError) as error:
        raise SystemExit(f"Local signing failed: {error}") from error
