#!/bin/sh
# Processes the current signed IronGuard release into a PIR database and serves it.
# The release signature is verified by the pipeline/control plane; here we additionally
# check the pir_input.txtpb hash against manifest.json before processing.
set -eu
REL=/srv/releases
V=$(cat "$REL/CURRENT")
EXPECTED=$(sed -n 's/.*"pir_input.txtpb": {[^}]*"sha256": "\([0-9a-f]*\)".*/\1/p' "$REL/$V/manifest.json" | head -n1)
ACTUAL=$(sha256sum "$REL/$V/pir_input.txtpb" | cut -d' ' -f1)
[ -n "$EXPECTED" ] && [ "$EXPECTED" = "$ACTUAL" ] || { echo "pir_input hash mismatch"; exit 1; }
mkdir -p /srv/pir/data
cp "$REL/$V/pir_input.txtpb" /srv/pir/data/input.txtpb
sed "s#__USECASE__#${IG_PIR_USECASE:?bundle id + .url.filtering}#" /opt/pir/service-config.template.json > /srv/pir/service-config.json
cp /opt/pir/url-config.template.json /srv/pir/data/url-config.json
cd /srv/pir/data && PIRProcessDatabase url-config.json
exec PIRService --hostname 0.0.0.0 --port 8080 /srv/pir/service-config.json
