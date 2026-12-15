"""Run from the project root after `flutter create . --platforms=ios`.
Usage: python3 tool/ios/patch_ios.py plist     (before building)
       python3 tool/ios/patch_ios.py podfile   (after `flutter build ios --config-only`)
"""
import pathlib
import plistlib
import re
import sys


def patch_plist() -> None:
    p = pathlib.Path('ios/Runner/Info.plist')
    d = plistlib.loads(p.read_bytes())
    d['CFBundleDisplayName'] = 'Sseddume Labs'
    d['CFBundleName'] = 'Sseddume Labs'
    d['NSCameraUsageDescription'] = 'Sseddume Labs uses the camera to scan product barcodes.'
    # lets the app check and open WhatsApp, phone and SMS links
    d['LSApplicationQueriesSchemes'] = sorted(set(d.get('LSApplicationQueriesSchemes', [])) | {'whatsapp', 'tel', 'sms', 'https', 'http'})
    # no special encryption: saves answering the export questions on every upload
    d['ITSAppUsesNonExemptEncryption'] = False
    p.write_bytes(plistlib.dumps(d))
    print('Info.plist patched')


def patch_podfile() -> None:
    p = pathlib.Path('ios/Podfile')
    if not p.exists():
        print('WARNING: ios/Podfile not found; camera permission switch not added')
        return
    s = p.read_text()
    s = re.sub(r"^#\s*platform :ios, '[^']*'", "platform :ios, '13.0'", s, count=1, flags=re.M)
    if 'PERMISSION_CAMERA' not in s:
        hook = 'flutter_additional_ios_build_settings(target)'
        if hook not in s:
            print('WARNING: Podfile hook not found; camera permission switch not added')
        else:
            s = s.replace(
                hook,
                hook + "\n    target.build_configurations.each do |config|\n"
                "      config.build_settings['GCC_PREPROCESSOR_DEFINITIONS'] ||= ['$(inherited)']\n"
                "      config.build_settings['GCC_PREPROCESSOR_DEFINITIONS'] << 'PERMISSION_CAMERA=1'\n"
                "    end",
                1,
            )
    p.write_text(s)
    print('Podfile patched')


if __name__ == '__main__':
    {'plist': patch_plist, 'podfile': patch_podfile}[sys.argv[1]]()
