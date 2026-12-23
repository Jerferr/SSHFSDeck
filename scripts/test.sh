#!/bin/bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

MODULE_CACHE="$TMP_DIR/module-cache"
mkdir -p "$MODULE_CACHE"

# Work around duplicate SwiftBridging modulemap in upgraded CommandLineTools without modifying system files.
SWIFT_VFS_FLAGS=()
CLT_SWIFT_INC="/Library/Developer/CommandLineTools/usr/include/swift"
if [ -f "$CLT_SWIFT_INC/module.modulemap" ] && [ -f "$CLT_SWIFT_INC/bridging.modulemap" ]; then
  if grep -q "module SwiftBridging" "$CLT_SWIFT_INC/module.modulemap" 2>/dev/null && grep -q "module SwiftBridging" "$CLT_SWIFT_INC/bridging.modulemap" 2>/dev/null; then
    printf '// Shadow duplicate modulemap defining SwiftBridging\n' > "$TMP_DIR/empty.modulemap"
    cat > "$TMP_DIR/overlay.json" <<VFSJSON
{
  "version": 0,
  "use-external-names": false,
  "roots": [
    {
      "type": "directory",
      "name": "$CLT_SWIFT_INC",
      "contents": [
        {
          "type": "file",
          "name": "module.modulemap",
          "external-contents": "$TMP_DIR/empty.modulemap"
        }
      ]
    }
  ]
}
VFSJSON
    SWIFT_VFS_FLAGS=(-vfsoverlay "$TMP_DIR/overlay.json")
  fi
fi

swiftc \
  -parse-as-library \
  -module-cache-path "$MODULE_CACHE" \
  "${SWIFT_VFS_FLAGS[@]}" \
  -target arm64-apple-macosx14.0 \
  -framework Foundation \
  "$PROJECT_DIR/Sources/SSHFSDeck/Models.swift" \
  "$PROJECT_DIR/Sources/SSHFSDeck/MountPath.swift" \
  "$PROJECT_DIR/Sources/SSHFSDeck/SSHConfigParser.swift" \
  "$PROJECT_DIR/Sources/SSHFSDeck/MountEngine.swift" \
  "$PROJECT_DIR/tests/test_parser.swift" \
  -o "$TMP_DIR/sshfsdeck_tests"

"$TMP_DIR/sshfsdeck_tests"
