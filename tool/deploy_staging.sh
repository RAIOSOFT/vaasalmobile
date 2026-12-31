#!/bin/sh
# Puts the web app's database rules, and Vaasal staging's own indexes and file rules, in Vaasal staging.
#   tool/deploy_staging.sh [path-to-web-repo]
# Only the vaasal-staging database and bucket are named in tool/staging/firebase.json. The rest of the
# project belongs to other products and is not touched.
set -e
cd "$(dirname "$0")/.."
web=${1:-../gbot}
mkdir -p build/staging
cp tool/staging/* build/staging/
cp "$web/firestore.rules" build/staging/
cd build/staging
exec firebase deploy --only firestore:vaasal-staging,storage --project house-bot-b4eb3 --non-interactive
