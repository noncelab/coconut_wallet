#!/bin/sh
# iOS 27은 문자열 테이블이 8바이트로 정렬되지 않은 라이브러리를 열지 않음
# usage: check_library_alignment.sh <Frameworks directory>
set -eu

frameworks_dir="$1"
failed=0

for framework in "$frameworks_dir"/*.framework; do
  binary="$framework/$(basename "$framework" .framework)"
  [ -f "$binary" ] || continue
  if ! otool -l "$binary" | awk '/ stroff /{ if ($2 % 8 != 0) bad = 1 } END { exit bad }'; then
    echo "error: $(basename "$framework") has a misaligned string table, so iOS 27 cannot load it. Run 'flutter clean' and build again. See the payjoin section in README.md."
    failed=1
  fi
done

exit $failed
