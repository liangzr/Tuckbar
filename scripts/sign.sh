#!/bin/bash
# Signs a bundle with, in order of preference: the identity named in
# $CODESIGN_IDENTITY, the maintainer's dedicated keychain, or ad hoc.
# macOS ties granted permissions to the signature, so an ad hoc build has to be
# granted them again after every rebuild.
#
# codesign only resolves identities from the keychain search list, so the
# dedicated keychain is appended for the duration of the call and then removed.
set -euo pipefail
DIR="$HOME/Library/Application Support/Tuckbar-signing"
KC="$DIR/signing.keychain-db"
if [ -n "${CODESIGN_IDENTITY:-}" ] || [ ! -f "$KC" ]; then
    [ -n "${CODESIGN_IDENTITY:-}" ] || echo "No signing identity: signing ad hoc. Permissions must be granted again after each rebuild." >&2
    exec codesign --force --options runtime --timestamp=none --sign "${CODESIGN_IDENTITY:--}" "$1"
fi
ORIG=()
while IFS= read -r line; do ORIG+=("$line"); done < <(security list-keychains -d user | sed -E 's/^ *"(.*)"$/\1/')
restore() { security list-keychains -d user -s "${ORIG[@]}"; }
trap restore EXIT
security unlock-keychain -p "$(cat "$DIR/pw")" "$KC"
security list-keychains -d user -s "${ORIG[@]}" "$KC"
codesign --force --options runtime --timestamp=none --sign "Tuckbar Local Signing" "$1"
