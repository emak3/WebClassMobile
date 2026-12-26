#!/usr/bin/env python3
"""設定で選べるアプリアイコンを作る: python3 scripts/make_app_icons.py

標準のアイコン(AppIcon.icon)は Icon Composer で編集する。ここで作る色違いと形違いは手で編集しない。
選ぶ画面に出す見本も、Icon Composer に付属する ictool で書き出す。
"""
import json, math, pathlib, shutil, subprocess

root = pathlib.Path(__file__).resolve().parent.parent
app = root / "WebClassMobile"
base = app / "AppIcon.icon"
previews = app / "Assets.xcassets/IconPreviews"
standard = json.loads((base / "icon.json").read_text())
left, right = [(base / "Assets" / n).read_text() for n in ("left.svg", "right.svg")]
NIGHT = "system-dark"  # Apple が用意している、ダークモード用の黒
made = ["AppIcon"]


def paint(colors):
    """1色ならべた塗り、2色なら上から下へのグラデーション。"""
    if colors == NIGHT: return colors
    if isinstance(colors, str): colors = (colors,)
    values = ["srgb:" + ",".join(f"{int(c[i:i + 2], 16) / 255:.5f}" for i in (0, 2, 4)) + ",1.00000" for c in colors]
    if len(values) == 1: return {"solid": values[0]}
    return {"linear-gradient": values, "orientation": {"start": {"x": 0.5, "y": 0}, "stop": {"x": 0.5, "y": 1}}}


def pair(light, dark): return [{"value": paint(light)}, {"appearance": "dark", "value": paint(dark)}]


def layer(name, art, light=None, dark=None, opacity=None, glass=True):
    """light を省くと、SVG に書いた色のまま使う。"""
    result = {"image-name": f"{name}.svg", "name": name, "glass": glass}
    if light: result["fill-specializations"] = pair(light, dark or light)
    if opacity: result["opacity"] = opacity
    return result, art


def group(*layers, scale=1, move=(0, 0), clear=False):
    return ({"layers": [l[0] for l in layers], "position": {"scale": scale, "translation-in-points": list(move)},
             "shadow": {"kind": "neutral", "opacity": 0.5}, "translucency": {"enabled": clear, "value": 0.4}},
            {l[0]["image-name"]: l[1] for l in layers})


def write(name, light, dark, *groups):
    package = app / f"{name}.icon"
    shutil.rmtree(package, ignore_errors=True)
    (package / "Assets").mkdir(parents=True)
    for _, files in groups:
        for file, art in files.items(): (package / "Assets" / file).write_text(art)
    document = {"fill-specializations": pair(light, dark), "groups": [g[0] for g in groups],
                "supported-platforms": standard["supported-platforms"]}
    (package / "icon.json").write_text(json.dumps(document, ensure_ascii=False, indent=2) + "\n")
    made.append(name)


def svg(body): return f'<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">{body}</svg>\n'


def book(light, dark, scale=1.12, move=(9, 4)):
    """標準と同じ、開いた本。"""
    return group(layer("left", left, light, dark), layer("right", right, light, dark, opacity=0.75),
                 scale=scale, move=move, clear=True)


# 色違い。明るい外観では地に、暗い外観では本に色を付ける。明るい外観の色は StickerStudio とそろえる。
yellow = ("FFDA3D", "FFB300")
for name, colors in [
    ("Yellow", ("FFCC1F", "FF9A00")), ("Red", ("FF8A73", "EE3F33")), ("Pink", ("FF9DC2", "FF5C95")),
    ("Purple", ("B9A0FF", "7C59EE")), ("Blue", ("6CC8FF", "1F86F5")), ("Green", ("7BE0AC", "1EB06F")),
]:
    write("AppIcon" + name, colors, NIGHT, book("FFFFFF", yellow if name == "Yellow" else colors))
write("AppIconWhite", ("FFFFFF", "ECECF0"), ("F5F5F7", "D8D8DE"), book(yellow, yellow))
write("AppIconBlack", ("2C2C2E", "0A0A0C"), NIGHT, book("FFFFFF", "F2F2F7"))

# ハート。本の表紙にハートを付ける。
points = [(562 + 12.6 * 16 * math.sin(t) ** 3, 500 - 12.6 * (13 * math.cos(t) - 5 * math.cos(2 * t) - 2 * math.cos(3 * t) - math.cos(4 * t)))
          for t in (math.tau * i / 240 for i in range(240))]
heart = svg('<path d="M' + "L".join(f"{x:.1f} {y:.1f}" for x, y in points) + 'Z"/>')
cover = svg('<rect x="236" y="170" width="552" height="684" rx="76"/>')
spine = svg('<path d="M312 170H336V854H312A76 76 0 0 1 236 778V246A76 76 0 0 1 312 170Z"/>')
write("AppIconHeart", ("FFE3EC", "FFC2D6"), NIGHT,
      group(layer("3-heart", heart, "FFFFFF")),
      group(layer("2-spine", spine, "D42A5B", glass=False), layer("1-cover", cover, ("FF6E9C", "F23B6C"), ("FF7BA6", "F23B6C"))))

# ネコ。開いた本の向こうから顔を出す。
cat = svg('<path d="M262 560C262 470 262 330 286 214C290 192 312 186 330 200L424 272C480 258 544 258 600 272L694 200C712 186 734 192 738 214'
          'C762 330 762 470 762 560V640H262Z"/>')
back = svg('<path d="M488 341H536V786H488Z"/>')
face = svg('<ellipse cx="404" cy="372" rx="31" ry="42"/><ellipse cx="620" cy="372" rx="31" ry="42"/>'
           '<path d="M452 420A30 30 0 0 0 512 420A30 30 0 0 0 572 420" fill="none" stroke="#000" stroke-width="28" stroke-linecap="round" stroke-linejoin="round"/>')
write("AppIconCat", ("8ED8D0", "35A79C"), NIGHT,
      group(layer("left", left, "1F7F76", "FFFFFF"), layer("right", right, "2B958B", "E3F7F4"), layer("spine", back, "17665F", "BFDDD9", glass=False),
            scale=0.94, move=(0, 128)),
      group(layer("2-face", face, "0C3B37", glass=False), layer("1-cat", cat, "FFFFFF", ("9BE3DB", "3DB3A7")), move=(0, -8)))

# ノート。リングで綴じた課題のチェックリスト。
rows = (238, 420, 604, 786)
page = svg('<path fill-rule="evenodd" d="M250 118H852A56 56 0 0 1 908 174V850A56 56 0 0 1 852 906H250Z' +
           "".join(f"M296 {y}a24 24 0 1 0 48 0a24 24 0 1 0 -48 0Z" for y in rows) + '"/>')
rings = svg("".join(f'<rect x="158" y="{y - 20}" width="178" height="40" rx="20"/>' for y in rows))
checks = svg('<g fill="none" stroke="#000" stroke-width="42" stroke-linecap="round" stroke-linejoin="round">' +
             "".join(f'<path d="M426 {y}L462 {y + 36}L528 {y - 38}"/>' for y in (318, 512)) + "</g>")
lines = svg("".join(f'<rect x="596" y="{y - 21}" width="{w}" height="42" rx="21"/>' for y, w in ((318, 210), (512, 210), (706, 150))) +
            '<circle cx="476" cy="706" r="44" fill="none" stroke="#000" stroke-width="30"/>')
write("AppIconNote", yellow, NIGHT,
      group(layer("4-checks", checks, "1F86F5", glass=False), layer("3-lines", lines, "C4C6CF", glass=False)),
      group(layer("2-rings", rings, "DCDDE3")), group(layer("1-page", page, "FFFFFF", "F2F2F7")))

# ホログラム
def shine(art, x1, x2):
    stops = "".join(f'<stop offset="{o}" stop-color="#{c}"/>' for o, c in
                    ((0, "8FE3FF"), (.25, "B9A6FF"), (.5, "FF9FD6"), (.72, "FFE79A"), (1, "8DF0C4")))
    defs = f'<defs><linearGradient id="g" gradientUnits="userSpaceOnUse" x1="{x1}" y1="250" x2="{x2}" y2="790">{stops}</linearGradient></defs>'
    return art.replace("<path", defs + "<path").replace('fill="#fff"', 'fill="url(#g)"')
write("AppIconHologram", ("3B3560", "17142B"), ("2A2647", "0E0C1C"),
      group(layer("left", shine(left, 192, 832)), layer("right", shine(right, 192, 832), opacity=0.88), scale=1.12, move=(9, 4)))

# 見本
developer = pathlib.Path(subprocess.check_output(["xcode-select", "-p"], text=True).strip())
tool = developer.parent / "Applications/Icon Composer.app/Contents/Executables/ictool"
shutil.rmtree(previews, ignore_errors=True)
previews.mkdir(parents=True)
info = {"info": {"author": "xcode", "version": 1}}
(previews / "Contents.json").write_text(json.dumps(info) + "\n")
jobs = []
for name in made:
    folder = previews / f"{name}Preview.imageset"
    folder.mkdir()
    images = []
    for look, extra in (("Default", {}), ("Dark", {"appearances": [{"appearance": "luminosity", "value": "dark"}]})):
        file = f"{look.lower()}@3x.png"
        jobs.append(subprocess.Popen([tool, app / f"{name}.icon", "--export-image", "--output-file", folder / file, "--platform", "iOS",
                                      "--rendition", look, "--width", "64", "--height", "64", "--scale", "3"], stdout=subprocess.DEVNULL))
        images.append({"idiom": "universal", "scale": "3x", "filename": file} | extra)
    (folder / "Contents.json").write_text(json.dumps({"images": images} | info, indent=2) + "\n")
if any(job.wait() for job in jobs): raise SystemExit("見本を書き出せませんでした")
print(f"{len(made)} 種類")
