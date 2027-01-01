#!/bin/bash
# Starts Redis, migrates the database, creates the configuration on first
# start, then runs the Authgear server in the foreground.
#
# The configuration is in $CONFIG_SOURCE_DIRECTORY on the service volume:
# authgear.yaml and authgear.secrets.yaml from `authgear init`, with the
# SAML signing key added. service-authgear-admin rewrites the block after the
# "# mpd: saml" marker at the end of authgear.yaml; Authgear reloads the
# file when it changes.
set -euo pipefail

: "${CONFIG_SOURCE_DIRECTORY:?}" "${DATABASE_URL:?}" "${MPD_PUBLIC_ORIGIN:?}"
dir="$CONFIG_SOURCE_DIRECTORY"
mkdir -p "$dir/redis"

update-ca-certificates >/dev/null 2>&1 || true

redis-server --daemonize yes --bind 127.0.0.1 --port 6379 \
    --dir "$dir/redis" --save 60 1 --appendonly no --logfile "$dir/redis/redis.log"

# The shared database server may still be starting after a VM boot.
for attempt in $(seq 1 30); do
    if authgear database migrate up; then
        break
    fi
    [[ $attempt -lt 30 ]] || { echo "database migration failed" >&2; exit 1; }
    sleep 2
done

if [[ ! -f "$dir/authgear.yaml" ]]; then
    tmp="$(mktemp -d)"
    authgear init --interactive=false --purpose=project --app-id=mpd \
        --public-origin="$MPD_PUBLIC_ORIGIN" \
        --disable-email-verification \
        --search-implementation=none \
        --database-url="$DATABASE_URL" \
        --redis-url="$REDIS_URL" \
        --analytic-redis-url="${REDIS_URL%/*}/1" \
        -o "$tmp"

    # The SAML signing key, with its certificate, for every service provider.
    authgear internal saml generate-signing-key "$MPD_PUBLIC_ORIGIN" > "$tmp/saml-key.yaml"
    kid="$(sed -n 's/^  kid: //p' "$tmp/saml-key.yaml")"
    {
        echo "- key: saml.idp.signing"
        echo "  data:"
        echo "    certificates:"
        sed -e '1s/^/    - /' -e '2,$s/^/      /' "$tmp/saml-key.yaml"
    } >> "$tmp/authgear.secrets.yaml"

    {
        echo "# mpd: saml, rewritten by authgear-admin"
        echo "saml: {\"signing\": {\"key_id\": \"$kid\"}, \"service_providers\": []}"
    } >> "$tmp/authgear.yaml"

    chmod 0600 "$tmp/authgear.secrets.yaml"
    mv "$tmp/authgear.secrets.yaml" "$tmp/authgear.yaml" "$dir/"
    rm -rf "$tmp"
fi

cd "$dir"
exec authgear start
