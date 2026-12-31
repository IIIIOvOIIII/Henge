#!/usr/bin/env python3
"""Check a re-signed Henge IPA on macOS without printing provisioned devices or developer IDs."""
import plistlib
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path


def plist(*args):
    return plistlib.loads(subprocess.check_output(args, stderr=subprocess.DEVNULL))


def check(ipa):
    issues = []
    with tempfile.TemporaryDirectory() as directory, zipfile.ZipFile(ipa) as archive:
        archive.extractall(directory)
        app, = (Path(directory) / 'Payload').glob('*.app')
        subprocess.run(['codesign', '--verify', '--strict', '--deep', app], check=True)
        helpers = [p for p in (app / 'PlugIns').glob('*.appex')
                   if plistlib.loads((p / 'Info.plist').read_bytes()).get('NSExtension', {})
                   .get('NSExtensionPrincipalClass') == 'HengeJITHelperHandler']
        if len(helpers) != 1:
            issues.append('Keep exactly one Henge JIT helper when signing.')
            helpers = []
        teams = set()
        for bundle in [app, *helpers]:
            name = bundle.name
            identifier = plistlib.loads((bundle / 'Info.plist').read_bytes())['CFBundleIdentifier']
            profile = bundle / 'embedded.mobileprovision'
            if not profile.is_file():
                issues.append(f'{name} has no provisioning profile. Check the exported IPA after signing.')
                continue
            signature = plist('codesign', '-d', '--entitlements', '-', '--xml', bundle)
            permissions = plist('security', 'cms', '-D', '-i', profile)['Entitlements']
            if bundle == app:
                for source, values in [('signature', signature), ('profile', permissions)]:
                    if values.get('get-task-allow') is not True:
                        issues.append(f'{name} {source} does not allow debugging (get-task-allow).')
            signed_id = signature.get('application-identifier', '')
            allowed = permissions.get('application-identifier', '')
            if signed_id.partition('.')[2] != identifier:
                issues.append(f'{name} signed App ID does not match its bundle identifier.')
            if not (signed_id.startswith(allowed[:-1]) if allowed.endswith('*') else signed_id == allowed):
                issues.append(f'{name} profile does not cover the signed App ID.')
            team = signature.get('com.apple.developer.team-identifier')
            if not team or team != permissions.get('com.apple.developer.team-identifier'):
                issues.append(f'{name} team does not match its profile.')
            teams.add(team)
        if len(teams) > 1:
            issues.append('Sign Henge and the helper with the same developer team.')
    return issues


if __name__ == '__main__':
    if len(sys.argv) != 2:
        sys.exit('Usage: python3 ios/scripts/check_jit_signing.py signed.ipa')
    try:
        problems = check(sys.argv[1])
    except (OSError, ValueError, KeyError, zipfile.BadZipFile, subprocess.CalledProcessError, plistlib.InvalidFileException):
        sys.exit('Could not verify Henge. Check the IPA structure and code signatures.')
    if problems:
        sys.exit('\n'.join(problems))
    print('Built-in JIT signing checks passed. Verify Enable JIT on the device.')
