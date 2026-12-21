import unittest
from verify_release import CERT_SHA256, validate

CERT = f'Signer #1 certificate SHA-256 digest: {CERT_SHA256}\n'
BADGING = "package: name='com.studentpulse.studentpulse' versionCode='121' versionName='1.3.1' platformBuildVersionName='35'\n"


class ReleaseGuardTests(unittest.TestCase):
    def check(self, cert=CERT, badging=BADGING, previous=None, build=121, version='1.3.1'):
        validate(cert, badging, {'build': 120} if previous is None else previous, build, version)

    def test_valid_upgrade(self):
        self.check()

    def test_new_sdk_scheme_label(self):
        self.check(cert=f'V2 Signer: certificate SHA-256 digest: {CERT_SHA256}\n')

    def test_new_sdk_multiple_schemes_same_certificate(self):
        self.check(cert=''.join(f'{scheme} Signer: certificate SHA-256 digest: {CERT_SHA256}\n' for scheme in ('V2', 'V3.0')))

    def test_new_sdk_different_scheme_certificate(self):
        cert = f'V2 Signer: certificate SHA-256 digest: {CERT_SHA256}\nV3.0 Signer: certificate SHA-256 digest: {"0" * 64}\n'
        with self.assertRaises(ValueError):
            self.check(cert=cert)

    def test_new_sdk_extra_signer_same_scheme(self):
        cert = ''.join(f'V2 Signer #{n}: certificate SHA-256 digest: {CERT_SHA256}\n' for n in (1, 2))
        with self.assertRaises(ValueError):
            self.check(cert=cert)

    def test_wrong_certificate(self):
        with self.assertRaises(ValueError):
            self.check(cert=CERT.replace(CERT_SHA256, '0' * 64))

    def test_missing_certificate(self):
        with self.assertRaises(ValueError):
            self.check(cert='')

    def test_extra_signer(self):
        with self.assertRaises(ValueError):
            self.check(cert=CERT + CERT.replace('#1', '#2'))

    def test_wrong_package(self):
        with self.assertRaises(ValueError):
            self.check(badging=BADGING.replace('studentpulse.studentpulse', 'studentpulse.debug'))

    def test_version_code_mismatch(self):
        with self.assertRaises(ValueError):
            self.check(build=122)

    def test_version_name_mismatch(self):
        with self.assertRaises(ValueError):
            self.check(version='1.3.2')

    def test_same_or_older_build(self):
        for last in (121, 122):
            with self.subTest(last=last), self.assertRaises(ValueError):
                self.check(previous={'build': last})

    def test_invalid_previous_manifest(self):
        for last in ({}, {'build': '120'}, {'build': True}, {'build': 119}, []):
            with self.subTest(last=last), self.assertRaises(ValueError):
                self.check(previous=last)


if __name__ == '__main__':
    unittest.main()
