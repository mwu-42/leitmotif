#!/bin/bash
# Builds build/leitmotif.app with the Xcode Command Line Tools (no Xcode project, as toyl and Oyl are
# built), installs it in ~/Applications and links the `leitmotif` command into ~/.local/bin.
# Usage: ./build.sh               build and install (but not over a running leitmotif)
#        ./build.sh --replace     build and install over a running leitmotif: it's quit, then reopened
#                                 behind your work
#        ./build.sh --update      take in the newest of this copy's branch (git pull), then build and install
#                                 it over a running leitmotif, as --replace does
#        ./build.sh --no-install  just build build/leitmotif.app
#        ./build.sh --without pc|oyl|pc,oyl   leave parts out of the app altogether: the PC page (its web
#                                 server), or the clusters' snapshot for Oyl (its file and command).
#                                 Remembered for later builds (in .leitmotif-build); --without none puts
#                                 everything back.
# It never opens leitmotif on its own: the first launch is the owner's.
set -euo pipefail
cd "$(dirname "$0")"

install=yes
replace=no
update=no
without=$(cat .leitmotif-build 2>/dev/null || true)
while [[ $# -gt 0 ]]; do
    case "$1" in
        --no-install) install=no ;;
        --replace) replace=yes ;;
        --update) update=yes ;;
        --without) shift; without="${1:-}"; [[ "$without" == "none" ]] && without=""; printf '%s' "$without" > .leitmotif-build ;;
        *) echo "build.sh: what's $1? (see the top of build.sh)" >&2; exit 2 ;;
    esac
    shift
done
# The newest first, then that newest build.sh builds it (which parts are left out is remembered).
if [[ $update == yes ]]; then
    git pull --ff-only
    exec ./build.sh --replace
fi
flags=()
sources=$(find Sources -name '*.swift' | sort)
case ",$without," in *,pc,*) flags+=(-D LEITMOTIF_NO_PC); sources=$(echo "$sources" | grep -v -E '^Sources/(App/)?PC/') ;; esac
case ",$without," in *,oyl,*) flags+=(-D LEITMOTIF_NO_OYL) ;; esac
[[ -n "$without" ]] && echo "Building without: $without"

APP=build/leitmotif.app
INSTALLED="$HOME/Applications/leitmotif.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Info.plist "$APP/Contents/Info.plist"
# Where it's built from and which commit, so it can say which build it is and look for updates (Updates.swift).
plutil -insert LeitmotifSource -string "$PWD" "$APP/Contents/Info.plist"
plutil -insert LeitmotifCommit -string "$(git rev-parse --short HEAD 2>/dev/null || echo unknown)" "$APP/Contents/Info.plist"
[[ -f Icon/leitmotif.icns && -f Icon/menubar.png ]] || Icon/make.sh
cp Icon/leitmotif.icns "$APP/Contents/Resources/leitmotif.icns"
cp Icon/menubar.png "$APP/Contents/Resources/menubar.png"

# shellcheck disable=SC2086
swiftc -O -j "$(sysctl -n hw.ncpu)" -swift-version 5 -parse-as-library \
    -target "$(uname -m)-apple-macos26.0" ${flags[@]+"${flags[@]}"} \
    $sources \
    -o "$APP/Contents/MacOS/leitmotif"

# Signed with a fixed local certificate rather than ad hoc, so macOS keeps leitmotif's permissions
# (Full Disk Access, Contacts, Messages' automation) across rebuilds; made once, in its own keychain
# (toyl's and Oyl's way of doing it).
KEYCHAIN="$HOME/Library/Keychains/leitmotif-signing.keychain-db"
KEYCHAIN_PASSWORD=leitmotif
IDENTITY="leitmotif local signing"
if [[ ! -f "$KEYCHAIN" ]]; then
    work=$(mktemp -d)
    trap 'rm -rf "$work"' EXIT
    cat > "$work/cert.cnf" <<CONFIG
[req]
distinguished_name = name
x509_extensions = extensions
prompt = no
[name]
CN = $IDENTITY
[extensions]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
CONFIG
    openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$work/cert.cnf" \
        -keyout "$work/key.pem" -out "$work/cert.pem" 2>/dev/null
    openssl pkcs12 -export -inkey "$work/key.pem" -in "$work/cert.pem" -name "$IDENTITY" \
        -passout pass:"$KEYCHAIN_PASSWORD" -out "$work/identity.p12" 2>/dev/null \
        || openssl pkcs12 -export -legacy -inkey "$work/key.pem" -in "$work/cert.pem" -name "$IDENTITY" \
            -passout pass:"$KEYCHAIN_PASSWORD" -out "$work/identity.p12"
    # create-keychain adds itself to the search list; put the list back as it was.
    searchList=$(security list-keychains -d user | xargs)
    security create-keychain -p "$KEYCHAIN_PASSWORD" "$KEYCHAIN"
    # shellcheck disable=SC2086
    security list-keychains -d user -s $searchList
    security set-keychain-settings "$KEYCHAIN"
    security unlock-keychain -p "$KEYCHAIN_PASSWORD" "$KEYCHAIN"
    security import "$work/identity.p12" -k "$KEYCHAIN" -P "$KEYCHAIN_PASSWORD" -T /usr/bin/codesign >/dev/null
    security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$KEYCHAIN_PASSWORD" "$KEYCHAIN" >/dev/null
fi
security unlock-keychain -p "$KEYCHAIN_PASSWORD" "$KEYCHAIN"
# codesign only finds identities in the search list, so add the keychain for this step only.
searchList=$(security list-keychains -d user | xargs)
# shellcheck disable=SC2086
security list-keychains -d user -s $searchList "$KEYCHAIN"
status=0
codesign --force --sign "$IDENTITY" "$APP" || status=$?
# shellcheck disable=SC2086
security list-keychains -d user -s $searchList
[[ $status -eq 0 ]] || exit "$status"
echo "Built $APP"

[[ $install == no ]] && exit 0

# The app (not a command-line leitmotif, which runs with a subcommand).
running=0
if pgrep -f 'leitmotif\.app/Contents/MacOS/leitmotif$' >/dev/null; then
    if [[ $replace == no ]]; then
        echo "leitmotif is running, so it's left as it is: built $APP only. ./build.sh --replace quits it and installs this."
        exit 0
    fi
    running=1
    osascript -e 'quit app id "local.leitmotif"' >/dev/null 2>&1 || true
    for _ in $(seq 1 50); do pgrep -f 'leitmotif\.app/Contents/MacOS/leitmotif$' >/dev/null || break; sleep 0.1; done
    pkill -TERM -f 'leitmotif\.app/Contents/MacOS/leitmotif$' 2>/dev/null || true
fi
mkdir -p "$HOME/Applications"
rm -rf "$INSTALLED"
cp -R "$APP" "$INSTALLED"
mkdir -p "$HOME/.local/bin"
ln -sfn "$INSTALLED/Contents/MacOS/leitmotif" "$HOME/.local/bin/leitmotif"
# Only one leitmotif on the Mac: the build copy goes once it's installed.
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
"$LSREGISTER" -u "$APP" >/dev/null 2>&1 || true
rm -rf "$APP"
"$LSREGISTER" -f "$INSTALLED" >/dev/null 2>&1 || true
echo "Installed $INSTALLED (and the leitmotif command in ~/.local/bin)"

# Back as it was if it was open: behind what you're doing, never taking the focus.
# Never with a scratch world's settings (LEITMOTIF_HOME, LEITMOTIF_CHATDB) from this shell: `open` passes them
# on, and the app would show that world instead of the owner's clusters.
[[ $running -eq 1 ]] && env -u LEITMOTIF_HOME -u LEITMOTIF_CHATDB open -g "$INSTALLED"
exit 0
