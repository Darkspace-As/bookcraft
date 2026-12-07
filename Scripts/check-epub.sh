#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ -n "${EPUBCHECK_JAR:-}" ]]; then
  checker=(java -jar "$EPUBCHECK_JAR")
elif command -v epubcheck >/dev/null 2>&1; then
  checker=(epubcheck)
else
  echo 'EPUBCheck not installed; independent EPUB validation cannot run.' >&2
  exit 1
fi
"${checker[@]}" --version
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
printf '第一章\n山间 & <雨>。\n第二章\n正文。\n第三章\n结束。\n' > "$tmp/input.txt"
printf '{"chaptersPerVolume":2,"detectChapters":true,"trimTrailingWhitespace":false,"collapseBlankLines":false,"joinWrappedLines":false,"replacements":[],"script":"none"}' > "$tmp/plan.json"
printf '{"typography":{"indent":2,"lineHeight":1.8,"paragraphSpacing":0.6},"frontPages":[{"theme":"classic","subtitle":"原创测试","imprint":"BookCraft","foreground":"#223344","background":"#F6EFE1","sealText":"原创典藏","sealColor":"#A44236","componentSpacing":0.8}],"infoPage":{"synopsis":"测试简介","edition":"测试版","showChapterCount":true}}' > "$tmp/design.json"
swift build --product bookcraft
cli="$(swift build --show-bin-path)/bookcraft"
"$cli" "$tmp/input.txt" "$tmp/basic.epub"
"$cli" "$tmp/input.txt" "$tmp/volumes.epub" --plan="$tmp/plan.json" --confirm-changes
"$cli" "$tmp/input.txt" "$tmp/designed.epub" --plan="$tmp/plan.json" --confirm-changes --design="$tmp/design.json"
"$cli" "$tmp/designed.epub" "$tmp/preserved.epub"
cmp "$tmp/designed.epub" "$tmp/preserved.epub"
python3 Scripts/fixture-epub.py make "$tmp/basic.epub" "$tmp/notes.epub"
"$cli" "$tmp/notes.epub" "$tmp/notes-designed.epub" --design="$tmp/design.json"
python3 Scripts/fixture-epub.py verify "$tmp/notes.epub" "$tmp/notes-designed.epub"
python3 - "$tmp/components.json" <<'PY'
import json,sys,uuid
def value(field="custom",text="",fallback="",prefix="",suffix=""):
    return dict(field=field,text=text,fallback=fallback,prefix=prefix,suffix=suffix)
def block(kind,name,**kw):
    b=dict(id=str(uuid.uuid4()),kind=kind,name=name,enabled=True,value=value(),secondary=value(),items=[],columns=3,alignment="center",font="sansSerif",size=1,secondarySize=.75,weight=400,top=0,bottom=.6,width=100,radius=0,height=1,rule="dashed",border=False,shadow=False)
    b.update(kw);return b
def item(field,caption):
    return dict(id=str(uuid.uuid4()),value=value(field,fallback="未知"),caption=value(text=caption))
png="iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jX2cAAAAASUVORK5CYII="
blocks=[block("cover","封面",width=44,value=value(text="封面")),block("text","书名",value=value("title"),size=1.55,weight=700),block("grid","信息",items=[item("category","类型"),item("listedDate","上架"),item("wordCountWan","万字")]),block("divider","分割线"),block("image","自定义图片",image=png,width=30,value=value(text="原创测试图")),block("text","声明",value=value(text="原创 & 测试"))]
json.dump(dict(coverImage=png,frontPages=[dict(theme="minimal",blocks=blocks,verticalPadding=10,horizontalPadding=10)]),open(sys.argv[1],"w"),ensure_ascii=False)
PY
"$cli" "$tmp/input.txt" "$tmp/components.epub" --design="$tmp/components.json"
for file in basic volumes designed preserved notes notes-designed components; do
  echo "Checking $file.epub"
  "${checker[@]}" "$tmp/$file.epub"
done
