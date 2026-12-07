#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
out="/tmp/bookcraft-benchmark"
if [[ $# -gt 0 ]]; then out="$1"; fi
mkdir -p "$out"
swift build -c release --product bookcraft
cli="$(swift build -c release --show-bin-path)/bookcraft"
cat > "$work/plan.json" <<'JSON'
{"detectChapters":true,"trimTrailingWhitespace":false,"collapseBlankLines":false,"joinWrappedLines":false,"replacements":[],"script":"none"}
JSON
python3 - "$work" "$out" <<'PY'
import pathlib,sys,json,platform
work=pathlib.Path(sys.argv[1]);out=pathlib.Path(sys.argv[2])
for label,chars,chapters in [('1m',1000000,1000),('10m',10000000,5000)]:
    with (work/(label+'.txt')).open('w',encoding='utf-8',newline='\n') as f:
        for i in range(chapters):
            f.write(f'第{i+1}章\n')
            n=chars//chapters
            for j in range(0,n,100):f.write('山'*min(100,n-j)+'。\n')
(out/'environment.json').write_text(json.dumps({'platform':platform.platform(),'machine':platform.machine(),'scope':'synthetic Chinese text; CLI, not iPhone UI; cold process; targets not claims'},indent=2))
PY
for sample in 1m 10m; do
  if [[ "$(uname -s)" == Darwin ]]; then
    /usr/bin/time -l "$cli" "$work/$sample.txt" "$work/$sample.epub" --plan="$work/plan.json" --confirm-changes > "$out/$sample.stdout.txt" 2> "$out/$sample.metrics.txt"
  else
    /usr/bin/time -v "$cli" "$work/$sample.txt" "$work/$sample.epub" --plan="$work/plan.json" --confirm-changes > "$out/$sample.stdout.txt" 2> "$out/$sample.metrics.txt"
  fi
  wc -c "$work/$sample.txt" "$work/$sample.epub" | tee "$out/$sample.sizes.txt"
  if [[ "$(uname -s)" == Darwin ]]; then
    /usr/bin/time -l "$cli" --inspect-index "$work/$sample.epub" > "$out/$sample.index.txt" 2> "$out/$sample.index.metrics.txt"
  else
    /usr/bin/time -v "$cli" --inspect-index "$work/$sample.epub" > "$out/$sample.index.txt" 2> "$out/$sample.index.metrics.txt"
  fi
  cat "$out/$sample.metrics.txt" "$out/$sample.index.txt" "$out/$sample.index.metrics.txt"
done
for count in 100 1000; do
  "$cli" --catalog-benchmark "$count" | tee "$out/catalog-$count.txt"
done
echo "Benchmark logs: $out"
