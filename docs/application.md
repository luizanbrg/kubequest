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

## 7. À venir

- [ ] Cluster local de test (k3d)
- [ ] Image dans le registry privé
- [ ] Chart Helm de l'application
- [ ] Base MySQL via chart officiel
- [ ] Déploiement GitOps (ArgoCD)
