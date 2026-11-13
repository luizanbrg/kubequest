# Infrastructure KubeQuest

- `ansible/` : provisioning du cluster (P1).
- [`ingress/`](ingress/README.md) : Traefik en NodePort et application de test (P3).
- [`dns/`](dns/README.md) : convention des noms publics sslip.io et validation DNS (P3).

Namespaces convenus : `kubequest-app`, `argocd`, `sealed-secrets`, `ingress`,
`cert-manager`, `auth`, `monitoring`, `headlamp`.
Le namespace temporaire `ingress-test` sert uniquement a valider le routage P3.
