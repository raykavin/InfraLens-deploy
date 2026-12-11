#!/usr/bin/env bash
# Builds the images of the compose from this repository: infra-lens-api (the
# context backend/) and infra-lens-web (the context frontend/), tagged as
# docker-compose.yml names them, its image: being the version of each (bump
# it there for a new one).
#
#	deploy/docker/build.sh              # both
#	deploy/docker/build.sh api          # one
set -euo pipefail

here="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
repo="$(cd "$here/../.." && pwd)"

# the name of the project in the images: the binary, the user and the home
# of the api (/usr/local/bin/infra-lens, /infra-lens, see the entrypoint of
# the compose)
project=infra-lens

# image prints the image of the service in the compose, eg: infra-lens-api:1.0.0
image() {
	sed -nE "s/^[[:space:]]*image:[[:space:]]*($project-$1:[^[:space:]]+).*/\1/p" "$here/docker-compose.yml" | head -1
}

services=("$@")
[[ ${#services[@]} -gt 0 ]] || services=(api web)
for service in "${services[@]}"; do
	context="" args=()
	case "$service" in
	api)
		context="$repo/backend"
		args=(--build-arg "APP_NAME=$project")
		;;
	web)
		context="$repo/frontend"
		# empty: the SPA calls /api on its own origin, proxied by nginx
		args=(--build-arg "PROJECT_NAME=$project" --build-arg "VITE_API_BASE_URL=")
		;;
	esac
	tag="$(image "$service")"
	if [[ -z "$tag" || -z "$context" || ! -f "$context/Dockerfile" ]]; then
		echo "build: no image of the service $service" >&2
		exit 1
	fi
	echo "build: $tag"
	DOCKER_BUILDKIT=1 docker build -f "$context/Dockerfile" "${args[@]}" -t "$tag" "$context"
done
