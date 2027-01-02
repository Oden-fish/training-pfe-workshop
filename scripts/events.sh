#!/usr/bin/env bash
# make events が使う。event-viewer のログ(標準入力)から、イベントごとに「時刻 種類 対象」を 1 行で表示する
set -euo pipefail

awk '
  function flush() { if (type != "") printf "%-20s  %-52s  %s\n", substr(time, 1, 19) "Z", type, subject; time = type = subject = "" }
  /^Context Attributes,/ { flush(); attrs = 1; next }
  /^(Extensions|Data),/  { attrs = 0; next }
  attrs && $1 == "time:"    { time = $2 }
  attrs && $1 == "type:"    { type = $2 }
  attrs && $1 == "source:"  { if (subject == "") subject = $2 }
  attrs && $1 == "subject:" { subject = $2 }
  END { flush() }
'
