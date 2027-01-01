#!/usr/bin/env bash
# Resolve the current digest of every Alexandria image tag in values.yaml and write it back.
# Needs: docker (buildx) and network access to ghcr.io. Usage: kubernetes/scripts/pin-digests.sh
set -euo pipefail
values="$(cd "$(dirname "$0")/../alexandria" && pwd)/values.yaml"

digest() { docker buildx imagetools inspect "$1" --format '{{.Manifest.Digest}}' 2>/dev/null \
  || docker buildx imagetools inspect "$1" | awk '/^Digest:/ {print $2; exit}'; }

pin() { # repo tag name
  local d; d="$(digest "$1:$2")"
  [[ "$d" =~ ^sha256:[0-9a-f]{64}$ ]] || { echo "cannot resolve $1:$2" >&2; exit 1; }
  echo "$3 -> $d"
  python3 -I - "$values" "$3" "$d" <<'PY'
import re, sys
path, name, dig = sys.argv[1:]
s = open(path).read()
# services: "  name: {image: {tag: main, digest: "..."}"
pat_svc = re.compile(r'(^  %s: \{image: \{tag: [^,]+, digest: )"[^"]*"' % re.escape(name), re.M)
# blocks with repository: "  key:\n    image: {repository: ..., digest: "..."}"
pat_blk = re.compile(r'(^%s:\n  image: \{repository: [^,]+, tag: [^,]+, digest: )"[^"]*"' % re.escape(name), re.M)
s, n1 = pat_svc.subn(r'\1"%s"' % dig, s)
s, n2 = pat_blk.subn(r'\1"%s"' % dig, s)
assert n1 + n2 == 1, f"{name}: matched {n1+n2} places"
open(path, 'w').write(s)
PY
}

pin ghcr.io/projectalexandria/config-server main configServer
pin ghcr.io/fabcelhaft/operaton-config-server-ready main workflowEngine
for s in filesystem-initiator github-initiator gitlab-initiator module-identification dockerfile-analyzer \
         maven-analyzer maven-license npm-analyzer npm-license cleanup; do
  pin "ghcr.io/projectalexandria/$s" main "$s"
done
