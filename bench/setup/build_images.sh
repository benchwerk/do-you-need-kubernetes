#!/usr/bin/env bash
# Build the app image (v1, v2) and fetch the other images once, on x86-vm-c (the client; it has Docker for this only).
# Docker runs through sudo (the docker group is not active until the next login). Writes ~/bw/images/*.tar and
# ~/bw/images/images.json (digests). The same tar files are loaded on every setup.
#   bash setup/build_images.sh
set -euo pipefail
cd "$(dirname "$0")/.."
source versions.env
out=~/bw/images
mkdir -p "$out"

sudo docker pull -q "$PYTHON_IMAGE"
py_digest=$(sudo docker inspect -f '{{index .RepoDigests 0}}' "$PYTHON_IMAGE")
for v in v1 v2; do
    sudo docker build -q -t "bw/app:$v" --build-arg "PYTHON_IMAGE=$py_digest" --build-arg "PSYCOPG_VERSION=$PSYCOPG_VERSION" \
        --build-arg "APP_VERSION=$v" app
done
sudo docker pull -q "$POSTGRES_IMAGE"
sudo docker pull -q "$TRAEFIK_IMAGE"

sudo docker save bw/app:v1 bw/app:v2 -o "$out/app.tar"
sudo docker save "$POSTGRES_IMAGE" -o "$out/postgres.tar"
sudo docker save "$TRAEFIK_IMAGE" -o "$out/traefik.tar"

python3 - "$out/images.json" <<EOF
import json, subprocess, sys
def insp(ref, fmt): return subprocess.check_output(["sudo", "docker", "inspect", "-f", fmt, ref], text=True).strip()
rec = {
  "python_base": "$py_digest",
  "psycopg": "$PSYCOPG_VERSION",
  "app_v1_id": insp("bw/app:v1", "{{.Id}}"),
  "app_v2_id": insp("bw/app:v2", "{{.Id}}"),
  "postgres": insp("$POSTGRES_IMAGE", "{{index .RepoDigests 0}}"),
  "traefik": insp("$TRAEFIK_IMAGE", "{{index .RepoDigests 0}}"),
  "app_sha256": subprocess.check_output(["sha256sum", "app/app.py"], text=True).split()[0],
}
json.dump(rec, open(sys.argv[1], "w"), indent=1)
print(json.dumps(rec, indent=1))
EOF
sudo chown bench: "$out"/*.tar
(cd "$out" && sha256sum *.tar > SHA256SUMS)   # relative names: checked again in /tmp/bw-images on each VM
