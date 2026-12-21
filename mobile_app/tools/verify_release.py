"""Fail closed before publishing an Android update to existing users."""
import argparse
import json
import re
import subprocess
from pathlib import Path

PACKAGE = 'com.studentpulse.studentpulse'
# Public certificate SHA-256, checked against official builds 108, 109 and 120.
CERT_SHA256 = 'ca3fe21b0ed83d7d1d54b6982ec9680d54aff99cbea6464600f1b2ff4fdcec17'
MIN_PREVIOUS_BUILD = 120


def validate(cert_output, badging, previous, build, version):
    certificates = re.findall(
        r'^Signer #\d+ certificate SHA-256 digest:\s*([0-9a-fA-F]{64})\s*$',
        cert_output, re.MULTILINE,
    )
    if [c.lower() for c in certificates] != [CERT_SHA256]:
        raise ValueError('Unexpected signing certificate(s); restore the original production key.')
    package_line = next((line for line in badging.splitlines() if line.startswith('package: ')), '')
    fields = dict(re.findall(r"\b(name|versionCode|versionName)='([^']*)'", package_line))
    if fields.get('name') != PACKAGE:
        raise ValueError('APK package differs from installed StudentSphere.')
    if fields.get('versionCode') != str(build) or fields.get('versionName') != version:
        raise ValueError('APK version differs from the release manifest.')
    last = previous.get('build') if isinstance(previous, dict) else None
    if type(last) is not int or last < MIN_PREVIOUS_BUILD:
        raise ValueError('Latest release manifest has an invalid or unexpectedly old build number.')
    if build <= last:
        raise ValueError(f'New build {build} must be greater than published build {last}.')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--apk', required=True, type=Path)
    parser.add_argument('--build-tools', required=True, type=Path)
    parser.add_argument('--previous-manifest', required=True, type=Path)
    parser.add_argument('--build', required=True, type=int)
    parser.add_argument('--version', required=True)
    args = parser.parse_args()
    try:
        certs = subprocess.check_output([str(args.build_tools / 'apksigner'), 'verify', '--print-certs', str(args.apk)], text=True)
        badging = subprocess.check_output([str(args.build_tools / 'aapt'), 'dump', 'badging', str(args.apk)], text=True)
        previous = json.loads(args.previous_manifest.read_text(encoding='utf-8'))
        validate(certs, badging, previous, args.build, args.version)
    except (ValueError, OSError, subprocess.CalledProcessError) as exc:
        parser.exit(1, f'Release blocked: {exc}\n')
    print(f'APK signature, package and upgrade version verified: {args.version} ({args.build}).')


if __name__ == '__main__':
    main()
