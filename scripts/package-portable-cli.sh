#!/usr/bin/env bash
# CLI/MCP only. This script does not stage Flutter or an emulator SDK.
set -euo pipefail

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
cd "$root"
want=$(sed -nE 's/^toolchain[[:space:]]+(go[^[:space:]]+).*/\1/p' go.mod)
if [[ -z "$want" || "$(go env GOVERSION)" != "$want" ]]; then
  echo "Use the Go version pinned in go.mod ($want)." >&2
  exit 1
fi
case "$(go env GOHOSTOS)/$(go env GOHOSTARCH)" in
  linux/amd64) target=linux-x64; abi=amd64; daemon=modavd-proxyd; cgo=0 ;;
  darwin/arm64) target=macos-arm64; abi=arm64; daemon=modavd-proxyd-arm64; cgo=1 ;;
  *) echo 'This packager requires a native Linux x64 or Apple Silicon runner.' >&2; exit 1 ;;
esac

destination=${1:-"$root/out/portable-cli"}
mkdir -p "$destination"
destination=$(cd "$destination" && pwd)
stage=$(mktemp -d)
trap 'rm -rf -- "$stage"' EXIT
package="ModAVD-CLI-$target"
mkdir -p "$stage/$package/tools"

GOTOOLCHAIN=local go mod verify
GOTOOLCHAIN=local GOOS=linux GOARCH="$abi" CGO_ENABLED=0 \
  go build -trimpath -buildvcs=false -ldflags='-s -w' \
  -o "internal/guest/proxyd/$daemon" ./cmd/modavd-proxyd
GOTOOLCHAIN=local GOOS="$(go env GOHOSTOS)" GOARCH="$abi" CGO_ENABLED="$cgo" \
  go build -trimpath -buildvcs=false -o "$stage/$package/tools/modavd" .
cp LICENSE NOTICE "$stage/$package/"
cat > "$stage/$package/README.txt" <<'EOF'
Experimental CI package: ModAVD CLI and MCP server only.
Includes no FlutterUI desktop app, emulator, Android SDK, or system image.
Run tools/modavd version --json to check the CLI.
Using commands that manage instances requires a separate compatible ModAVD root.
EOF
tar -C "$stage" -czf "$destination/$package.tar.gz" "$package"

# Verify the actual archive and native executable, not just go build's exit code.
mkdir "$stage/extracted"
tar -C "$stage/extracted" -xzf "$destination/$package.tar.gz"
"$stage/extracted/$package/tools/modavd" version --json > "$stage/version.json"
python3 - "$stage/version.json" <<'PY'
import json
import pathlib
import sys

result = json.loads(pathlib.Path(sys.argv[1]).read_text(encoding="utf-8"))
assert result["ok"] is True, result
data = result["data"]
assert isinstance(data["protocol"], int) and data["protocol"] > 0, data
assert isinstance(data["version"], str) and data["version"], data
PY
(
  cd "$destination"
  if command -v sha256sum > /dev/null; then
    sha256sum "$package.tar.gz" > SHA256SUMS.txt
    sha256sum -c SHA256SUMS.txt
  else
    shasum -a 256 "$package.tar.gz" > SHA256SUMS.txt
    shasum -a 256 -c SHA256SUMS.txt
  fi
)
