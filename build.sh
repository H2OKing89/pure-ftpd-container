#!/usr/bin/env bash
set -Eeuo pipefail

BUILD_CONTEXT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly BUILD_CONTEXT
readonly IMAGE_TAG="local/pure-ftpd:1.0.54-alpine3.22"

docker build --pull --tag "${IMAGE_TAG}" "${BUILD_CONTEXT}"
docker image inspect "${IMAGE_TAG}" \
    --format 'Built {{.RepoTags}} at {{.Created}} ({{.Id}})'
