#!/bin/sh
# Runs the Firebase emulators with the web app's security rules. Nothing touches a real project.
#   tool/emulators.sh [path-to-web-repo] [command to run, then stop]
set -e
cd "$(dirname "$0")/.."
web=${1:-../gbot}
[ $# -gt 0 ] && shift
if ! /usr/libexec/java_home >/dev/null 2>&1 && [ -z "$JAVA_HOME" ]; then
  export JAVA_HOME="/Applications/Android Studio.app/Contents/jbr/Contents/Home"
fi
[ -n "$JAVA_HOME" ] && export PATH="$JAVA_HOME/bin:$PATH"
mkdir -p build/emulators/tmp
# Emulators of another project clear the shared temporary folder when they start.
export TMPDIR="$PWD/build/emulators/tmp"
cp "$web/firestore.rules" "$web/storage.rules" build/emulators/
cat > build/emulators/firebase.json <<'JSON'
{
  "firestore": {"rules": "firestore.rules"},
  "storage": {"rules": "storage.rules"},
  "emulators": {"auth": {"port": 9099}, "firestore": {"port": 8080}, "storage": {"port": 9199}, "ui": {"enabled": false}, "singleProjectMode": true}
}
JSON
root=$PWD
cd build/emulators
if [ $# -gt 0 ]; then
  exec firebase emulators:exec --project demo-vaasal "cd '$root' && $*"
fi
exec firebase emulators:start --project demo-vaasal
