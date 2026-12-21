#!/usr/bin/env bash
# Test the submit-feedback Paperclip description round-trip snippet against the shipped text.
#
# Usage: .agents/scripts/test-submit-feedback-snippet.sh    (exit 0 = all pass)

set -uo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
SKILL="$ROOT/.agents/skills/submit-feedback/SKILL.md"

pass=0
fail=0
ok() { pass=$((pass + 1)); printf 'ok   %s\n' "$1"; }
no() { fail=$((fail + 1)); printf 'FAIL %s\n' "$1"; }

# The fence is identified by content, not position: ```bash blocks whose body
# round-trips a Paperclip task description through $BODY.
snip=$(awk '/^```bash$/{b="";f=1;next} /^```$/{if(f&&b~/paperclip update/&&b~/\$BODY/){printf "%s",b};f=0;next} f{b=b $0 "\n"}' "$SKILL")
[ -n "$snip" ] || { no "Paperclip description round-trip fence not found in submit-feedback/SKILL.md"; echo; echo "passed: $pass   failed: $fail"; exit 1; }
ok "round-trip fence extracted from shipped text"

# Exactly one round-trip fence may match so guards hold per fence (#214).
# Replaces legacy `--body-file "\$BODY"` GitHub check with Paperclip `paperclip update --desc`.
fences=$(awk '/^```bash$/{f=1;b="";next} /^```$/{if(f&&b~/paperclip update/&&b~/\$BODY/)c++;f=0;next} f{b=b $0 "\n"} END{print c+0}' "$SKILL")
if [ "$fences" -eq 1 ]; then
  ok "exactly one round-trip fence"
else
  no "expected 1 round-trip fence, found $fences (guards must hold per fence)"
fi

# Complete Paperclip cutover: no legacy gh issue commands in SKILL.md.
if grep -Fq -- "gh issue" "$SKILL"; then
  no "legacy gh issue command present in submit-feedback/SKILL.md"
else
  ok "no gh issue commands (100% Paperclip-only)"
fi

# Positive control: fetch existing description cleanly via paperclip get + non-empty jq filter.
if printf '%s' "$snip" | grep -Eq -- "paperclip get .* --json" \
  && printf '%s' "$snip" | grep -Fq -- "jq -er '.description | strings | select(length > 0)'" \
  && ! printf '%s' "$snip" | grep -Fq -- '// ""'; then
  ok "raw paperclip get + non-empty jq -er description filter present"
else
  no "missing or permissive paperclip get + jq -er description filter"
fi

# Functional check: execute the extracted jq filter against empty/null/valid JSON payloads.
if command -v jq >/dev/null 2>&1; then
  jq_expr=".description | strings | select(length > 0)"
  jq_ok=1
  for bad_json in '{}' '{"description":null}' '{"description":""}' '{"description":123}'; do
    out_bytes=$(printf '%s\n' "$bad_json" | jq -er "$jq_expr" 2>/dev/null | wc -c | tr -d '[:space:]')
    if printf '%s\n' "$bad_json" | jq -er "$jq_expr" >/dev/null 2>&1 || [ "$out_bytes" != "0" ]; then
      jq_ok=0
    fi
  done
  good_out=$(printf '%s\n' '{"description":"non-empty"}' | jq -er "$jq_expr" 2>/dev/null || true)
  if [ "$jq_ok" -eq 1 ] && [ "$good_out" = "non-empty" ]; then
    ok "jq description filter fails closed (0 bytes) on empty/null/non-string and passes valid string"
  else
    no "jq description filter failed negative or positive control test"
  fi
fi

# Non-empty guard prevents wiping a Paperclip task description on failed fetch.
if printf '%s' "$snip" | grep -Fq -- '[ -s "$BODY" ]'; then
  ok "non-empty guard present"
else
  no 'no non-empty guard ([ -s "$BODY" ])'
fi

# Cleanup trap prevents leaking repro text into /tmp on interruption (#213).
if printf '%s' "$snip" | grep -Fq -- "trap 'rm -f \"\$BODY\"' EXIT"; then
  ok "EXIT trap present"
else
  no "no EXIT trap on the body temp file"
fi

# Post-update read-back via paperclip get confirms persisted state.
after_update=$(printf '%s' "$snip" | sed -n '/paperclip update/,$p')
if printf '%s' "$after_update" | grep -Eq -- "paperclip get .* --json"; then
  ok "post-update paperclip get read-back present"
else
  no "no post-update paperclip get read-back"
fi

echo
echo "passed: $pass   failed: $fail"
[ "$fail" -eq 0 ]
