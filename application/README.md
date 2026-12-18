# Application

Partie "application" du projet : migration d'une app docker-compose vers Kubernetes.

## Contenu

| Dossier | Rôle |
|---|---|
| `src/` | App fournie (Laravel + MySQL), Dockerfile et docker-compose d'origine |
| `helm/kubequest-app/` | Chart Helm de l'app |
| `gitops/` | Manifests de l'app lus par ArgoCD (Kustomize) et secrets chiffrés |

## Lancer l'app en local (docker-compose)

Depuis la racine du dépôt :

1. `cd application/src`
2. `cp .env.example .env` puis remplir les valeurs vides
3. `docker compose up -d`

## Sécurité

Aucun secret n'est commité en clair : en local, les valeurs sensibles sont dans `.env` (ignoré par Git) ;
pour Kubernetes, elles sont chiffrées (SealedSecrets).
