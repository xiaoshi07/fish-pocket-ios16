#!/bin/bash
# Vendors KuroCat's skin renderer and its format description at the commits pinned below.
#
#   app/DshIOS/KuroWorkshopRenderer/{spec.js,renderer.js,LICENSE}
#       from chanke17/KuroCat-Workshop: the validator and the 2.5D renderer the workshop site
#       draws skins with. renderer.js gets scripts/kurocat/renderer.patch (our desk pet's
#       motions) on top.
#   engine/skills/desk-pet/references/skin-format.md
#       from chanke17/KuroCat: the `.kurocat` format at the same level, for the agent when it
#       cannot reach GitHub.
#
# engine/skills/desk-pet/references/keyboard-format.md is not fetched: the workshop describes the
# `.kurokb` keyboard format only in its submission guide (index.html, 投稿键盘), so that file is
# written out by hand from it. When WORKSHOP_COMMIT moves, read that section again, update the
# file and the commit in its first line (engine/test/desk-pet.test.mjs checks the commit).
#
# To move to a newer KuroCat: change the two commits, run this, fix the patch if it no longer
# applies (see the message), check a few workshop skins in the simulator (-dshOpen deskpet),
# and update THIRD_PARTY_NOTICES.md and the supported version in engine/skills/desk-pet/SKILL.md
# (engine/test/desk-pet.test.mjs checks the latter against spec.js).
set -euo pipefail

WORKSHOP_COMMIT=b6e313ed8df72815e14e2df3bc54cc81c9fa121e # chanke17/KuroCat-Workshop
KUROCAT_COMMIT=d1a556621a9bdb2995ada2719768720c3c18227b  # chanke17/KuroCat

root=$(cd "$(dirname "$0")/.." && pwd)
renderer="$root/app/DshIOS/KuroWorkshopRenderer"
references="$root/engine/skills/desk-pet/references"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

fetch() { curl -fsSL --retry 3 -o "$tmp/$2" "https://raw.githubusercontent.com/chanke17/$1"; }
fetch "KuroCat-Workshop/$WORKSHOP_COMMIT/spec.js" spec.js
fetch "KuroCat-Workshop/$WORKSHOP_COMMIT/renderer.js" renderer.js
fetch "KuroCat-Workshop/$WORKSHOP_COMMIT/LICENSE" LICENSE
fetch "KuroCat/$KUROCAT_COMMIT/docs/skin-format.en.md" skin-format.md

if ! patch -s --no-backup-if-mismatch -d "$tmp" renderer.js < "$root/scripts/kurocat/renderer.patch"; then
  cat >&2 <<EOF
scripts/kurocat/renderer.patch no longer applies to KuroCat-Workshop $WORKSHOP_COMMIT.
Merge it by hand: take the upstream renderer.js our copy came from, our copy, and the new one,
three-way merge (git merge-file), then regenerate the patch with
  diff -u --label renderer.js.orig --label renderer.js <new upstream> <merged> > scripts/kurocat/renderer.patch
EOF
  exit 1
fi

cp "$tmp/spec.js" "$tmp/renderer.js" "$tmp/LICENSE" "$renderer/"

# Relative links in the document point into the KuroCat repository.
blob="https://github.com/chanke17/KuroCat/blob/$KUROCAT_COMMIT/docs"
raw="https://raw.githubusercontent.com/chanke17/KuroCat/$KUROCAT_COMMIT/docs"
mkdir -p "$references"
{
  echo "<!-- Copied by scripts/update-kurocat.sh from chanke17/KuroCat docs/skin-format.en.md at $KUROCAT_COMMIT (MIT, Copyright (c) 2026 chanke17). -->"
  echo
  echo "> A copy of the format description at the level this app draws, for when GitHub cannot be reached. The latest one: https://github.com/chanke17/KuroCat/blob/main/docs/skin-format.en.md"
  echo
  sed -E \
    -e "s#\]\((skin-format-parts\.png|screenshots/[^)]+)\)#](${raw}/\1)#g" \
    -e "s#\]\((skin-format[^)]*\.md)\)#](${blob}/\1)#g" \
    "$tmp/skin-format.md"
} > "$references/skin-format.md"

echo "KuroCat-Workshop $WORKSHOP_COMMIT and KuroCat $KUROCAT_COMMIT vendored."
