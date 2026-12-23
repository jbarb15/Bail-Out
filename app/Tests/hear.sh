#!/bin/bash
# Real speech through Apple's engine, on a Mac. Shows what is heard and how soon.
set -euo pipefail
cd "$(dirname "$0")/.."
dir=$(mktemp -d); n=0; files=()
while IFS= read -r line; do
  n=$((n+1)); f="$dir/$(printf %02d $n).wav"
  say -o "$f" --data-format=LEF32@48000 "$line"; files+=("$f")
done <<'L'
Open OneNote.
Make a new page called biology notes.
Write a short paragraph about the water cycle, and then make the title bold.
Scroll down.
Stop.
Look up the weather in Chicago.
Yes, go ahead.
What is twelve times twelve?
L
swiftc -swift-version 5 App/Logic/*.swift App/Transcript.swift Tests/hear/main.swift -o "$dir/hear"
"$dir/hear" "${files[@]}"
