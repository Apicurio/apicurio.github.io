#!/bin/sh
set -eu

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/site preview"
cp ./_serve.sh "$tmp/site preview/"
cd "$tmp/site preview"
export PATH="$tmp:$PATH"

# Capture the engine and each argument separately, without starting containers.
cat > "$tmp/docker" <<'ENGINE'
#!/bin/sh
printf '%s\n' "${0##*/}" "$@" >> calls
if [ "$1" = build ]; then exit "${BUILD_STATUS:-0}"; fi
ENGINE
chmod +x "$tmp/docker"
cp "$tmp/docker" "$tmp/podman"

unset DOCKER_CMD BUILD_STATUS
for engine in docker podman; do
    if [ "$engine" = podman ]; then export DOCKER_CMD=podman; fi
    : > calls
    ./_serve.sh
    printf '%s\n' "$engine" build -t apicurio/website-dev . \
        "$engine" run -it -p 8180:8080 -v "$PWD:/site:Z" apicurio/website-dev | diff -u - calls
done

: > calls
status=0
BUILD_STATUS=17 ./_serve.sh || status=$?
[ "$status" -eq 17 ]
printf '%s\n' podman build -t apicurio/website-dev . | diff -u - calls
