#!/usr/bin/env bash
# Generate new random passwords and write them ENCRYPTED (SealedSecrets) in an overlay.
# Nothing is written in clear text: not on disk, not on screen, not in Git.
#
# Usage:   ./seal-secrets.sh <public-certificate.pem> <overlay>
# Example: ./seal-secrets.sh ../../infrastructure/gitops/sealed-secrets/certificates/local-public.pem local
#
# Warning: each run creates NEW passwords. MySQL only reads its password when its
# volume is created: never run it again for a cluster that already has a database.
set -euo pipefail

cert="${1:?missing public certificate (.pem)}"
overlay="${2:?missing overlay name (local or aws)}"
namespace=kubequest-app
out="$(cd "$(dirname "$0")" && pwd)/overlays/$overlay"

[[ -f "$cert" ]] || { echo "Certificate not found: $cert" >&2; exit 1; }
[[ -d "$out" ]] || { echo "Overlay not found: $out" >&2; exit 1; }
for file in "$out/sealed-app-secrets.yaml" "$out/sealed-mysql-secrets.yaml"; do
  [[ ! -e "$file" ]] || { echo "Already exists, nothing changed: $file" >&2; exit 1; }
done

# Encrypt the key=value lines read on stdin as the Secret "$1"
seal() {
  kubectl create secret generic "$1" --namespace "$namespace" \
    --from-env-file=/dev/stdin --dry-run=client -o yaml |
    kubeseal --cert "$cert" --format yaml
}

app_key="base64:$(openssl rand -base64 32)"
# Same password on both sides: the app connects to MySQL with it
db_password="$(openssl rand -hex 24)"
root_password="$(openssl rand -hex 24)"
replication_password="$(openssl rand -hex 24)"

# Names and keys expected by the Helm chart (see values.yaml)
app_sealed="$(printf '%s\n' \
  "APP_KEY=$app_key" \
  "DB_USERNAME=app_user" \
  "DB_PASSWORD=$db_password" | seal kubequest-app-secrets)"
mysql_sealed="$(printf '%s\n' \
  "mysql-password=$db_password" \
  "mysql-root-password=$root_password" \
  "mysql-replication-password=$replication_password" | seal kubequest-mysql-secrets)"

printf '%s\n' "$app_sealed" > "$out/sealed-app-secrets.yaml"
printf '%s\n' "$mysql_sealed" > "$out/sealed-mysql-secrets.yaml"
echo "Encrypted files written in $out"
