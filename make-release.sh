#!/bin/zsh
# 打包发布：生成 ../FrameInterp-版本.dmg（放在 framedoubler 文件夹）（里面有 App、"应用程序"快捷方式和安装说明）。用法：./make-release.sh
set -e
cd "$(dirname "$0")"
./make-app.sh
VER=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" FrameInterp.app/Contents/Info.plist)
STAGE=$(mktemp -d)
OUTDIR="$(cd .. && pwd)"
ditto FrameInterp.app "$STAGE/FrameInterp.app"
ln -s /Applications "$STAGE/应用程序"
cp release/安装说明.txt "$STAGE/安装说明.txt"
OUT="$OUTDIR/FrameInterp-$VER.dmg"
rm -f "$OUT"
hdiutil create -volname "FrameInterp $VER" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$OUT" > /dev/null
rm -rf "$STAGE"
echo "已生成 $OUT（$(du -h "$OUT" | cut -f1)）"
# 检查更新用的 latest.json：版本号改成这次的（说明 notes_zh / notes_en 要手动写），提交推送后用户的程序就会提示新版本
python3 - "$VER" <<'PY'
import json, sys
p = "latest.json"
d = json.load(open(p, encoding="utf-8"))
if d.get("version") != sys.argv[1]:
    d["version"] = sys.argv[1]
    json.dump(d, open(p, "w", encoding="utf-8"), ensure_ascii=False, indent=2)
    open(p, "a").write("\n")
    print(f"latest.json 版本改成 {sys.argv[1]}（记得改说明、提交推送）")
PY
