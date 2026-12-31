#!/bin/sh
# 檢查 README.md 存在，且第一行是專案標題。
cd "$(dirname "$0")" || exit 1

if [ ! -f README.md ]; then
  echo "FAIL: README.md not found" >&2
  exit 1
fi

if [ "$(head -n 1 README.md)" != "# poteto-like" ]; then
  echo "FAIL: unexpected README.md title" >&2
  exit 1
fi

echo "PASS: README.md looks good"
