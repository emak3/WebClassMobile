#!/usr/bin/env python3
"""ipa の中身を読み、AltStore Classic 用のソースに新しい版を加える。

使い方: make_source.py IPA OWNER/REPO TAG 出力先 [前のソース]
"""
import datetime
import json
import os
import plistlib
import re
import sys
import zipfile

ipa, repo, tag, output = sys.argv[1:5]
previous = sys.argv[5] if len(sys.argv) > 5 else None

with zipfile.ZipFile(ipa) as z:
    path = next(n for n in z.namelist() if re.fullmatch(r"Payload/[^/]+\.app/Info\.plist", n))
    info = plistlib.loads(z.read(path))

raw = f"https://raw.githubusercontent.com/{repo}/main/docs"
version = {
    "version": info["CFBundleShortVersionString"],
    "buildVersion": info["CFBundleVersion"],
    "date": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
    "localizedDescription": f"変更点: https://github.com/{repo}/releases/tag/{tag}",
    "downloadURL": f"https://github.com/{repo}/releases/download/{tag}/{os.path.basename(ipa)}",
    "size": os.path.getsize(ipa),
    "minOSVersion": info["MinimumOSVersion"],
}

# AltStore は並び順で新しさを決めるので、新しい版を先頭に置く
versions = [version]
if previous and os.path.exists(previous):
    with open(previous, encoding="utf-8") as f:
        versions += [v for v in json.load(f)["apps"][0]["versions"] if v["version"] != version["version"]]

app = {
    "name": "WebClass(非公式)",
    "bundleIdentifier": info["CFBundleIdentifier"],
    "developerName": repo.split("/")[0],
    "subtitle": "時間割と課題を見やすく",
    "localizedDescription": (
        "学校の WebClass を iPhone で使いやすくする、非公式のアプリです。\n"
        "時間割、課題、教材、レポートの提出、メッセージに対応しています。\n"
        "使うには、学校の WebClass のアドレスとアカウントが必要です。\n\n"
        "WebClass の開発元や学校とは関係ありません。大切な締切は WebClass でも確認してください。"
    ),
    "iconURL": f"{raw}/icon.png",
    "tintColor": "#1C66C7",
    "category": "other",
    "screenshots": [{"imageURL": f"{raw}/{n}.png", "width": 402, "height": 874} for n in ("today", "timetable", "tasks")],
    # 実際の権限と違うと AltStore がインストールを断るので、ipa から読む
    "appPermissions": {
        "entitlements": [],
        "privacy": {k: v for k, v in sorted(info.items()) if k.endswith("UsageDescription")},
    },
    "versions": versions,
}
source = {
    "name": "WebClass(非公式)",
    "subtitle": "WebClass を iPhone で使いやすく",
    "iconURL": f"{raw}/icon.png",
    "website": f"https://github.com/{repo}",
    "tintColor": "#1C66C7",
    "featuredApps": [app["bundleIdentifier"]],
    "apps": [app],
    "news": [],
}
with open(output, "w", encoding="utf-8") as f:
    json.dump(source, f, ensure_ascii=False, indent=2)
print(f"{version['version']} ({version['buildVersion']}) {version['size']} bytes, {len(versions)} versions")
