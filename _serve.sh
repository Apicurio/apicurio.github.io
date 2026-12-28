#!/bin/sh
set -e

DOCKER_CMD="${DOCKER_CMD:-docker}"

echo "Using container command: $DOCKER_CMD"

echo "Building container image to use for Apicurio Website development."
"$DOCKER_CMD" build -t apicurio/website-dev .
echo "Starting the Apicurio Website development container image."
"$DOCKER_CMD" run -it -p 8180:8080 -v "$PWD:/site:Z" apicurio/website-dev
