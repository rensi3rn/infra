#!/usr/bin/env bash
set -euo pipefail

# Ejecuta Terraform dentro del contenedor "terraform-cli"
# Uso: ./bin/tf.sh init | plan | apply | destroy | <cualquier comando tf>

docker compose run --rm terraform "$@"
