#!/usr/bin/env bash
# Rebuilds the images of the compose, asking which ones (the api, the web or
# both, built by build.sh from this repository as it is, its uncommitted
# changes included), then whether to recreate the containers of the project
# installed (see install.sh) with docker compose up -d --force-recreate.
#
#	deploy/docker/rebuild.sh [--dry-run] [/var/containers/infra-lens]
#	make docker-rebuild
#
# --dry-run asks the same, then prints the commands without running them.
set -euo pipefail

here="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
repo="$(cd "$here/../.." && pwd)"
dry=false
target=/var/containers/infra-lens
for arg in "$@"; do
	case "$arg" in
	--dry-run) dry=true ;;
	-h | --help)
		sed -n '2,10s/^# \{0,1\}//p' "$0"
		exit 0
		;;
	-*)
		echo "rebuild: unknown option $arg" >&2
		exit 2
		;;
	*) target="$arg" ;;
	esac
done

# run prints a command, then runs it, unless --dry-run
run() {
	printf '+ %s\n' "$*"
	if ! $dry; then
		"$@"
	fi
}

# image prints the image of the service in the compose, eg:
# infra-lens-api:1.0.0, as build.sh tags it
image() {
	sed -nE "s/^[[:space:]]*image:[[:space:]]*(infra-lens-$1:[^[:space:]]+).*/\1/p" "$here/docker-compose.yml" | head -1
}

# ask prints the question and reads the answer into the variable named $1
ask() {
	local -n answer="$1"
	if ! read -r -p "$2" answer; then
		echo
		echo "rebuild: no answer: stopped" >&2
		exit 1
	fi
}

branch="$(git -C "$repo" rev-parse --abbrev-ref HEAD 2>/dev/null || echo "?")"
commit="$(git -C "$repo" log -1 --format='%h %s' 2>/dev/null || echo "?")"
echo "Repository: $repo"
echo "Code: $branch @ $commit"
if [[ -n "$(git -C "$repo" status --porcelain 2>/dev/null)" ]]; then
	echo "Warning: there are uncommitted changes, and they go into the images."
fi
echo
echo "Images of the compose:"
echo "  1) api  $(image api)  API, collector and migrations"
echo "  2) web  $(image web)  web UI (nginx)"
echo "  3) both"
echo "  0) none: only recreate the compose"

services=()
while true; do
	ask choice "Which images to rebuild? [1, 2, 3 or 0; eg: 1 2]: "
	services=()
	valid=true
	for option in ${choice//,/ }; do
		case "$option" in
		1) services+=(api) ;;
		2) services+=(web) ;;
		3) services+=(api web) ;;
		0) ;;
		*) valid=false ;;
		esac
	done
	if $valid && [[ -n "${choice// /}" ]]; then
		break
	fi
	echo "Invalid answer: use 1, 2, 3 or 0."
done
# each image once, in the order of build.sh
mapfile -t services < <(printf '%s\n' "${services[@]}" | awk 'NF && !seen[$0]++')

if ((${#services[@]} > 0)); then
	echo
	run "$here/build.sh" "${services[@]}"
	if ! $dry; then
		for service in "${services[@]}"; do
			docker image ls --format '  {{.Repository}}:{{.Tag}}  {{.ID}}  {{.CreatedSince}}' "$(image "$service")"
		done
	fi
else
	echo "No image rebuilt."
fi

compose_file="$target/docker-compose.yml"
if [[ ! -f "$compose_file" ]]; then
	echo
	echo "No project installed in $target (no docker-compose.yml): nothing to recreate."
	echo "Install it with deploy/docker/install.sh, or pass the directory: rebuild.sh /another/directory"
	# the images built are no failure; asked to recreate only, it is
	((${#services[@]} > 0))
	exit
fi
compose=(docker compose -f "$compose_file" --project-directory "$target")

echo
echo "Recreating recreates every service of the project in $target (postgres, api and web):"
echo "the collection pauses while the api restarts, and the api applies the new migrations."
ask restart "Recreate now with 'docker compose up -d --force-recreate'? [y/N]: "
case "${restart,,}" in
y | yes | s | sim)
	run "${compose[@]}" up -d --force-recreate
	run "${compose[@]}" ps
	;;
*)
	echo "Compose not recreated. To apply later:"
	echo "  docker compose -f $compose_file --project-directory $target up -d --force-recreate"
	;;
esac
