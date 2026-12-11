#!/usr/bin/env bash
# Installs the project in the directory of the containers of the server,
# /var/containers/infra-lens by default: the compose, and the directories of
# its services, keeping what is there already (the .env, the data, the
# config). The .env of each service comes from its .env.example, and its
# secrets are generated once, the same where each is needed: the password
# of the database (postgres and api) and the master key (api).
#
#	sudo deploy/docker/install.sh [/var/containers/infra-lens]
set -euo pipefail

here="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
target="${1:-/var/containers/infra-lens}"

# set_env file key value sets a variable of an env file
set_env() {
	local file="$1" key="$2" value="$3"
	if grep -qE "^$key=" "$file"; then
		sed -i "s|^$key=.*|$key=$value|" "$file"
	else
		printf '%s=%s\n' "$key" "$value" >>"$file"
	fi
}

# get_env file key prints the value of a variable of an env file, if any
get_env() {
	sed -n "s/^$2=//p" "$1" | head -1
}

mkdir -p "$target"
if [[ -f "$target/docker-compose.yml" ]] && ! cmp -s "$here/docker-compose.yml" "$target/docker-compose.yml"; then
	cp "$target/docker-compose.yml" "$target/docker-compose.yml.bak"
	echo "install: the previous docker-compose.yml kept as docker-compose.yml.bak"
fi
install -m 644 "$here/docker-compose.yml" "$target/docker-compose.yml"

for service in api web postgres; do
	mkdir -p "$target/services/$service"
	if [[ ! -f "$target/services/$service/.env" ]]; then
		install -m 600 "$here/services/$service/.env.example" "$target/services/$service/.env"
		echo "install: services/$service/.env created"
	fi
done
mkdir -p "$target/services/postgres/data"
# the user postgres of its container goes through the volume to its data,
# which the entrypoint creates in it and keeps to itself (0700): a volume of
# 0700, eg: of a umask of 077, stops postgres from starting
chmod 755 "$target/services/postgres/data"
# the configuration: the one there already kept
mkdir -p "$target/services/api/config"
if [[ ! -f "$target/services/api/config/config.yml" ]]; then
	install -m 644 "$here/services/api/config/config.yml" "$target/services/api/config/config.yml"
fi
env_of() { printf '%s' "$target/services/$1/.env"; }

# the password of the database: the one of postgres, else of the api, else a
# new one of hex characters (safe in the DSN, a URL)
password="$(get_env "$(env_of postgres)" POSTGRES_PASSWORD)"
[[ -n "$password" ]] || password="$(get_env "$(env_of api)" INFRALENS_DB_PASSWORD)"
[[ -n "$password" ]] || password="$(head -c 24 /dev/urandom | od -An -tx1 | tr -d ' \n')"
set_env "$(env_of postgres)" POSTGRES_PASSWORD "$password"
set_env "$(env_of api)" INFRALENS_DB_PASSWORD "$password"

# the master key: the one of the api, else a new one of 32 bytes in base64
key="$(get_env "$(env_of api)" INFRALENS_MASTER_KEY)"
if [[ -z "$key" ]]; then
	key="$(head -c 32 /dev/urandom | base64)"
	set_env "$(env_of api)" INFRALENS_MASTER_KEY "$key"
	echo "install: a master key generated: keep a copy of services/api/.env"
fi

# the variables an older .env may lack, with the values of the example
for variable in INFRALENS_PUBLIC_URL INFRALENS_COOKIE_SECURE; do
	if [[ -z "$(get_env "$(env_of api)" "$variable")" ]]; then
		set_env "$(env_of api)" "$variable" "$(get_env "$here/services/api/.env.example" "$variable")"
	fi
done

url="$(get_env "$(env_of api)" INFRALENS_PUBLIC_URL)"
echo "install: $target ready; then: cd $target && docker compose up -d"
echo "install: the web on $url (INFRALENS_PUBLIC_URL of services/api/.env), PostgreSQL on 127.0.0.1:5434,"
echo "both on the loopback of this host only: from another machine, through an SSH tunnel (see deploy/docker/README.md)"
echo "install: no SSO in services/api/config/config.yml means every visitor is the default administrator"
