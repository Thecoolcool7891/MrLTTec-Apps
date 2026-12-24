#!/usr/bin/env bash
# Builds MrLTTec Cast with xtool (in WSL), uploads the IPA as a GitHub release and adds it to source.json.
# First raise CFBundleShortVersionString and CFBundleVersion in Info.plist, then: bash apps/Cast/publish.sh "What's new"
# The metadata is named xtool-app.json, not app.json, so the GitHub workflow doesn't try to build this app itself.
set -euo pipefail
NOTES="${1:?Say what is new, in quotes}"
cd "$(dirname "$0")/../.."
export GITHUB_REPOSITORY=Thecoolcool7891/MrLTTec-Apps
D=apps/Cast
plist() { python3 -c "import plistlib,sys; print(plistlib.load(open('$D/Info.plist','rb'))[sys.argv[1]])" "$1"; }
VERSION="$(plist CFBundleShortVersionString)"; BUILD="$(plist CFBundleVersion)"
TAG="Cast-v$VERSION"; IPA="MrLTTecCast-$VERSION.ipa"
git pull -q --rebase --autostash origin main
if gh release view "$TAG" -R "$GITHUB_REPOSITORY" >/dev/null 2>&1; then echo "$TAG is already published. Raise the version in Info.plist."; exit 1; fi

bash $D/Tests-linux/run.sh | tail -1
(cd $D && xtool dev build -c release --ipa)
cp $D/xtool/MrLTTecCast.ipa "/tmp/$IPA"
gh release create "$TAG" "/tmp/$IPA" -R "$GITHUB_REPOSITORY" --title "MrLTTec Cast $VERSION" --notes "$NOTES"

trap 'rm -f $D/app.json' EXIT
cp $D/xtool-app.json $D/app.json
python3 scripts/update_source.py Cast "$VERSION" "$BUILD" "/tmp/$IPA" "https://github.com/$GITHUB_REPOSITORY/releases/download/$TAG/$IPA" "$NOTES"
rm -f $D/app.json
git add $D source.json
git commit -q -m "MrLTTec Cast $VERSION: $NOTES" -m "${TRAILER:-}"
git push -q origin HEAD:main
gh release upload source source.json -R "$GITHUB_REPOSITORY" --clobber   # the uncached link Flare reads
echo "Published MrLTTec Cast $VERSION"
