#!/usr/bin/env python3
"""Writes the native settings that follow from env/*.json and the logo.

    python3 tool/native_config.py

Run it again after filling in the FIREBASE_*_APP_ID or GOOGLE_* values, or changing the logo.
Phone and Google sign-in return to the app through a URL scheme made from those ids; without it the
iOS Firebase SDK stops the app.
"""
import json
import plistlib
from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parent.parent
PLIST = ROOT / "ios/Runner/Info.plist"

schemes = set()
for path in sorted((ROOT / "env").glob("*.json")):
    env = json.loads(path.read_text())
    if app_id := env.get("FIREBASE_IOS_APP_ID"):
        schemes.add("app-" + app_id.replace(":", "-"))
    if client := env.get("GOOGLE_IOS_CLIENT_ID"):
        schemes.add(".".join(reversed(client.split("."))))

plist = plistlib.loads(PLIST.read_bytes())
plist.update({
    "CFBundleDisplayName": "Vaasal",
    "CFBundleName": "Vaasal",
    "CFBundleURLTypes": [{"CFBundleTypeRole": "Editor", "CFBundleURLSchemes": sorted(schemes)}],
    "NSCameraUsageDescription": "Take photos of bills, documents, repairs and rooms to use with your property.",
    "NSPhotoLibraryUsageDescription": "Choose photos of bills, documents, repairs and rooms to use with your property.",
    "NSPhotoLibraryAddUsageDescription": "Save your floor plans and room designs to Photos.",
    # Only localhost, for the Firebase emulators. Everything else must be https.
    "NSAppTransportSecurity": {"NSAllowsLocalNetworking": True},
    "ITSAppUsesNonExemptEncryption": False,
    "UISupportedInterfaceOrientations": ["UIInterfaceOrientationPortrait"],
})
PLIST.write_bytes(plistlib.dumps(plist, sort_keys=False))

logo = Image.open(ROOT / "assets/images/vaasal.png").convert("RGBA")
flat = Image.new("RGBA", logo.size, logo.getpixel((logo.width // 2, 6))[:3] + (255,))
flat.alpha_composite(logo)
flat = flat.convert("RGB")  # The App Store rejects icons with transparency.


def save(path: Path, px: int) -> None:
    flat.resize((px, px), Image.LANCZOS).save(path)


icons = ROOT / "ios/Runner/Assets.xcassets/AppIcon.appiconset"
for image in json.loads((icons / "Contents.json").read_text())["images"]:
    if name := image.get("filename"):
        save(icons / name, round(float(image["size"].split("x")[0]) * int(image["scale"][0])))
for density, px in {"mdpi": 48, "hdpi": 72, "xhdpi": 96, "xxhdpi": 144, "xxxhdpi": 192}.items():
    save(ROOT / f"android/app/src/main/res/mipmap-{density}/ic_launcher.png", px)
print("URL schemes:", ", ".join(sorted(schemes)))
