# Application — Laravel + MySQL

> Partie P2 du projet Kube : migration de l'application fournie (docker-compose) vers Kubernetes.

## 1. L'application

- Framework : **Laravel (PHP 7.4)**, servi par Apache
- Conteneur : utilisateur **non-root** (`www-data`), Apache sur le port **8080**
- Base de données : **MySQL 8.0**
- Fonction : un compteur. Le bouton **+1** appelle `/api/counter/add` et enregistre la valeur en base.
- Code source : `application/src/`

## 2. Services du docker-compose d'origine

| Service | Rôle | Dans Kubernetes |
|---|---|---|
| `traefik` | Porte d'entrée web | Remplacé par l'Ingress controller du cluster |
| `app` | Site Laravel, port 8080 (80 à l'origine) | Chart Helm de l'application |
| `db` | MySQL 8.0, données dans `/var/lib/mysql` | Chart Helm officiel + volume persistant (EFS) |

## 3. Lancer l'application en local

Prérequis : Docker + Docker Compose. Le port 80 doit être libre.

Depuis la racine du dépôt :

```bash
cd application/src
cp .env.example .env          # puis remplir les valeurs vides
docker compose up -d --build
docker compose exec app php artisan migrate    # crée les tables
docker compose exec app php artisan db:seed    # données de test
```

Ouvrir : http://localhost:8081

Arrêter : `docker compose down` (ajouter `-v` pour effacer la base).

Générer une `APP_KEY` :
```bash
echo "base64:$(openssl rand -base64 32)"
```

## 4. Variables d'environnement

Toutes les variables sont listées dans `application/src/.env.example`.

| Variable | Type | Rôle |
|---|---|---|
| `APP_ENV`, `APP_DEBUG` | Configuration | Mode de l'app (`APP_DEBUG=false` en déploiement) |
| `APP_KEY` | 🔒 Secret | Clé de chiffrement Laravel |
| `DB_CONNECTION`, `DB_HOST`, `DB_PORT` | Configuration | Connexion à MySQL |
| `DB_DATABASE` | Configuration | Nom de la base (partagé app + MySQL) |
| `DB_USERNAME`, `DB_PASSWORD` | 🔒 Secret | Compte applicatif (partagé app + MySQL) |
| `MYSQL_ROOT_PASSWORD` | 🔒 Secret | Compte administrateur MySQL |

**Règle :** aucun secret dans Git. Les valeurs réelles sont dans `.env`, ignoré par Git.

## 5. Corrections apportées à l'application fournie

L'archive fournie ne contenait **aucun fichier caché** (fichiers commençant par un point). Résultat : l'app ne démarrait pas, puis l'API ne répondait pas.

| Problème constaté | Cause | Correction |
|---|---|---|
| Secrets en clair dans `docker-compose.yaml` (`APP_KEY`, mots de passe) | Valeurs écrites en dur | Remplacées par `${VARIABLE}`, lues depuis `.env` |
| Pas de modèle de `.env` | `.env.example` absent | `.env.example` créé, valeurs sensibles vides |
| Risque de commiter `.env` et `vendor/` | `.gitignore` absent | `.gitignore` Laravel recréé |
| Build en échec : `bootstrap/cache directory must be present and writable` | Dossiers vides perdus | Dossiers `bootstrap/cache` et `storage/...` recréés, avec un `.gitignore` chacun |
| Bouton +1 : `GET /api/counter/add 404` | `public/.htaccess` absent : Apache n'envoyait pas les URL à Laravel | `.htaccess` Laravel standard recréé |
| Doublon README / exemple de config | Variables listées dans le README | README renvoie vers `.env.example` |
| Processus principal Apache en root | Image `php:apache` par défaut | `USER www-data` + Apache sur le port 8080 (ports < 1024 réservés à root) |
| Droits trop larges : `www-data` pouvait modifier tout le code | `chown` + `chmod -R 755` sur tous les dossiers | `chown` limité à `storage` et `bootstrap/cache` (moindre privilège) |

## 6. Points de vigilance pour Kubernetes

- **PHP 7.4 n'est plus maintenu** (fin de support fin 2022, plus de correctifs de sécurité). Non mis à jour pour ne pas casser l'app → piste d'amélioration.
- Image : 1,07 Go sur disque / 256 Mo compressée → optimisation possible (bonus image légère).
- Port du conteneur : **8080** → à utiliser dans le chart Helm (`containerPort`, Service, probes).

- `APP_KEY` de l'archive d'origine considérée comme exposée → nouvelle clé générée.
- Migration (`php artisan migrate`) : à lancer **une seule fois**, via un Job, avant le démarrage de l'app.
- L'app ne stocke rien localement → plusieurs replicas possibles.
- Le compteur sert de preuve de persistance : sa valeur doit survivre au redémarrage du pod MySQL.

## 7. Déploiement sur Kubernetes (test local k3d)

### Base de données : chart officiel Bitnami

| Élément | Valeur | Pourquoi |
|---|---|---|
| Chart | `oci://registry-1.docker.io/bitnamicharts/mysql` **10.2.4** | Chart de référence pour MySQL, déclaré en dépendance du chart de l'app |
| MySQL | **8.0.37** | Même version majeure que le docker-compose d'origine (`mysql:8.0`) |
| Image | `bitnamilegacy/mysql:8.0.37-debian-12-r2` | Multi-arch (amd64 + arm64, nœuds AWS Graviton) |
| Authentification | `mysql_native_password` (défaut du chart) | Identique au docker-compose |
| Ressources | requests 100m / 384Mi, limits 500m / 768Mi | Nœuds t4g.medium (4 Go) : `performance_schema` désactivé pour tenir dans la limite |
| Stockage | PVC 2Gi, StorageClass par défaut | `local-path` en local ; StorageClass EFS sur AWS |

⚠️ **Limite connue** : depuis 2025, Bitnami ne publie plus gratuitement ses images à jour ; les anciennes
sont archivées dans `bitnamilegacy` et **ne reçoivent plus de correctifs**. Le chart reste disponible,
mais cette version ne sera plus mise à jour → à réévaluer (autre chart ou image maintenue).

Le Service MySQL s'appelle `<release>-mysql` : `DB_HOST` est calculé dans la ConfigMap (`{{ .Release.Name }}-mysql`).

### Secrets (jamais dans Git)

| Secret | Clés | Utilisé par |
|---|---|---|
| `kubequest-app-secrets` | `APP_KEY`, `DB_USERNAME`, `DB_PASSWORD` | l'app (`envFrom`) |
| `kubequest-mysql-secrets` | `mysql-password`, `mysql-root-password`, `mysql-replication-password` | MySQL (`auth.existingSecret`) |

`mysql-password` doit être **identique** à `DB_PASSWORD`, et `auth.username` (values.yaml) à `DB_USERNAME`.
Créés à la main en local ; SealedSecret sur le vrai cluster.

### Commandes

Depuis `application/helm/kubequest-app`, après avoir vérifié `kubectl config current-context` :

```bash
# 1. Télécharger le chart MySQL (crée Chart.lock, à commiter ; charts/ est ignoré)
helm dependency update

# 2. Secrets (namespace kubequest-app)
kubectl create namespace kubequest-app
kubectl -n kubequest-app create secret generic kubequest-app-secrets \
  --from-literal=APP_KEY="base64:$(openssl rand -base64 32)" \
  --from-literal=DB_USERNAME=app_user \
  --from-literal=DB_PASSWORD="$(openssl rand -base64 24)"
APP_PWD=$(kubectl -n kubequest-app get secret kubequest-app-secrets -o jsonpath='{.data.DB_PASSWORD}' | base64 -d)
kubectl -n kubequest-app create secret generic kubequest-mysql-secrets \
  --from-literal=mysql-password="$APP_PWD" \
  --from-literal=mysql-root-password="$(openssl rand -base64 24)" \
  --from-literal=mysql-replication-password="$(openssl rand -base64 24)"
unset APP_PWD

# 3. Installer (ou mettre à jour) l'app + MySQL
helm upgrade --install kubequest-app . -n kubequest-app

# 4. Créer les tables (une fois MySQL prêt)
kubectl -n kubequest-app exec deploy/kubequest-app -- php artisan migrate --force

# 5. Tester (le port 8080 local est pris par le load balancer k3d)
kubectl -n kubequest-app port-forward svc/kubequest-app 8090:80
curl -s localhost:8090/api/counter/add
curl -s localhost:8090/api/counter/count
```

### Test de persistance (2026-11-16)

Compteur à **6** → `kubectl -n kubequest-app delete pod kubequest-app-mysql-0` → pod recréé →
compteur toujours à **6** ✅ (même PVC `data-kubequest-app-mysql-0`).

## 8. À venir

- [x] Cluster local de test (k3d)
- [ ] Image dans le registry privé
- [x] Chart Helm de l'application
- [x] Base MySQL via chart officiel
- [ ] Deployment : replicas, anti-affinité, probes, resources (P2-08)
- [ ] Migrations via un Job (au lieu de `kubectl exec`)
- [ ] Déploiement GitOps (ArgoCD)
