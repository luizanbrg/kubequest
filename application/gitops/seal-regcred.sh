#!/usr/bin/env bash
# Ask for a READ-ONLY GitHub token and write it ENCRYPTED (SealedSecret "regcred")
# in an overlay. The cluster uses it to pull our private images.
# The token is never shown on screen nor written in clear text.
#
# Usage:   ./seal-regcred.sh <public-certificate.pem> <overlay>
# Example: ./seal-regcred.sh ../../infrastructure/gitops/sealed-secrets/certificates/local-public.pem local
#
# Token: classic, scope "read:packages" ONLY, with "Configure SSO" for the school.
# Run it again to replace an expired token.
set -euo pipefail

cert="${1:?missing public certificate (.pem)}"
overlay="${2:?missing overlay name (local or aws)}"
out="$(cd "$(dirname "$0")" && pwd)/overlays/$overlay"

[[ -f "$cert" ]] || { echo "Certificate not found: $cert" >&2; exit 1; }
[[ -d "$out" ]] || { echo "Overlay not found: $out" >&2; exit 1; }

read -rp "GitHub username: " username
read -rsp "Token (read:packages, hidden): " token
echo
[[ -n "$username" && -n "$token" ]] || { echo "Empty username or token" >&2; exit 1; }

auth="$(printf '%s:%s' "$username" "$token" | base64 -w0)"
sealed="$(printf '{"auths":{"ghcr.io":{"auth":"%s"}}}' "$auth" |
  kubectl create secret generic regcred --namespace kubequest-app \
    --type=kubernetes.io/dockerconfigjson \
    --from-file=.dockerconfigjson=/dev/stdin --dry-run=client -o yaml |
  kubeseal --cert "$cert" --format yaml)"

printf '%s\n' "$sealed" > "$out/sealed-regcred.yaml"
echo "Encrypted file written: $out/sealed-regcred.yaml"
