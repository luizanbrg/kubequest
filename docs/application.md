# Application — Laravel + MySQL

> Partie « application » du projet Kube : migration de l'application fournie (docker-compose) vers Kubernetes.

## Sommaire

1. [L'application](#1-lapplication)
2. [Services du docker-compose d'origine](#2-services-du-docker-compose-dorigine)
3. [Lancer l'application en local](#3-lancer-lapplication-en-local)
4. [Variables d'environnement](#4-variables-denvironnement)
5. [Corrections apportées à l'application fournie](#5-corrections-apportées-à-lapplication-fournie)
6. [Points de vigilance pour Kubernetes](#6-points-de-vigilance-pour-kubernetes)
7. [Déploiement sur Kubernetes (test local k3d)](#7-déploiement-sur-kubernetes-test-local-k3d)
   - [Vue d'ensemble](#vue-densemble)
   - [Base de données : chart officiel Bitnami](#base-de-données--chart-officiel-bitnami)
   - [Secrets (jamais dans Git)](#secrets-jamais-dans-git)
   - [Commandes](#commandes)
   - [Test de persistance](#test-de-persistance-2026-11-16)
   - [Bonnes pratiques du Deployment](#bonnes-pratiques-du-deployment)
   - [Mise à jour progressive (RollingUpdate)](#mise-à-jour-progressive-rollingupdate)
   - [Tests réalisés](#tests-réalisés-k3d)
   - [Déploiement GitOps (ArgoCD)](#déploiement-gitops-argocd)
8. [Dépannage](#8-dépannage)
   - [Les 5 commandes de diagnostic](#les-5-commandes-de-diagnostic)
   - [Problèmes fréquents](#problèmes-fréquents)
9. [À venir](#9-à-venir)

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
- Migration (`php artisan migrate`) : lancée automatiquement par un **Job** à chaque installation / mise à jour (voir [Création automatique des tables](#création-automatique-des-tables-job-de-migration)).
- L'app ne stocke rien localement → plusieurs replicas possibles.
- Le compteur sert de preuve de persistance : sa valeur doit survivre au redémarrage du pod MySQL.

## 7. Déploiement sur Kubernetes (test local k3d)

### Vue d'ensemble

```mermaid
flowchart LR
    user(["Navigateur"]) -->|"port-forward (Ingress HTTPS plus tard)"| svc["Service kubequest-app<br/>port 80"]
    subgraph ns["Namespace kubequest-app"]
        svc --> pod1["Pod app n°1<br/>Apache + Laravel, port 8080"]
        svc --> pod2["Pod app n°2<br/>Apache + Laravel, port 8080"]
        cm[("ConfigMap<br/>kubequest-app-config")] -.->|"configuration"| pod1
        cm -.-> pod2
        sec[("Secret<br/>kubequest-app-secrets")] -.->|"mots de passe"| pod1
        sec -.-> pod2
        pod1 --> svcdb["Service kubequest-app-mysql<br/>port 3306"]
        pod2 --> svcdb
        svcdb --> db["Pod MySQL<br/>StatefulSet, 1 replica"]
        secdb[("Secret<br/>kubequest-mysql-secrets")] -.-> db
        db --> pvc[("Volume persistant 2Gi<br/>local-path en local, EFS sur AWS")]
        job["Job kubequest-app-migrate<br/>crée les tables puis s'arrête"] -->|"php artisan migrate"| svcdb
    end
```

- **Service** : l'adresse stable de l'app dans le cluster ; il répartit les visiteurs entre les pods **prêts**.
- **2 pods de l'app**, **sur 2 nodes différents** (anti-affinité) : si un pod ou une machine tombe, l'autre continue de servir.
- **ConfigMap / Secrets** : la configuration et les mots de passe sont **hors de l'image**.
- **MySQL** : chart officiel Bitnami ; ses données sont sur un **volume persistant** qui survit aux redémarrages.
- **Job de migration** : crée les tables de la base tout seul, puis s'arrête (`Completed`).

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
- **Test avec Helm seul** : Secrets créés à la main (commandes ci-dessous).
- **Déploiement GitOps** : mots de passe **chiffrés** dans Git, voir [Secrets chiffrés (SealedSecrets)](#secrets-chiffrés-sealedsecrets).

### Commandes

Depuis `application/helm/kubequest-app`, après avoir vérifié `kubectl config current-context` :

```bash
# 1. Le chart MySQL est déjà dans Git (charts/mysql-10.2.4.tgz).
#    Seulement pour changer sa version : helm dependency update, puis commiter Chart.lock et charts/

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

# 3. Installer (ou mettre à jour) l'app + MySQL.
#    Les tables sont créées automatiquement par le Job de migration :
#    la commande attend la fin du Job (1 à 2 min à la première installation).
helm upgrade --install kubequest-app . -n kubequest-app

# 4. Tester (le port 8080 local est pris par le load balancer k3d)
kubectl -n kubequest-app port-forward svc/kubequest-app 8090:80
curl -s localhost:8090/api/counter/add
curl -s localhost:8090/api/counter/count
```

### Création automatique des tables (Job de migration)

L'application a besoin de ses tables MySQL (dont `counters`). Elles sont créées par un **Job** :
un pod qui fait **une tâche puis s'arrête**, au lieu de tourner en continu.

| Question | Réponse |
|---|---|
| Que fait-il ? | `php artisan migrate --force` : crée les tables **manquantes** (relancer ne casse rien) |
| Quand ? | Après chaque `helm install` / `helm upgrade` (hook Helm), et pendant chaque synchronisation ArgoCD |
| Et si MySQL démarre encore ? | Il réessaie toutes les 5 s ; il abandonne au bout de 5 min |
| Quelle image ? | Celle de l'app : elle contient déjà Laravel et ses migrations |
| Le Service lui envoie-t-il des visiteurs ? | Non : son label `app.kubernetes.io/name` est `kubequest-app-migrate`, différent de celui de l'app |
| Règles du cluster ? | Mêmes règles que l'app : non-root (uid 33), requests/limits, labels |

Pourquoi pendant la synchronisation ArgoCD, et pas après ? « Après » signifie qu'ArgoCD attend que l'app soit prête.
Or l'app n'est prête qu'une fois les tables créées : ArgoCD attendrait sans fin.

```bash
kubectl -n kubequest-app get jobs                          # COMPLETIONS 1/1 = tables à jour
kubectl -n kubequest-app logs job/kubequest-app-migrate    # ce que le Job a fait
```

Réglages dans `values.yaml`, bloc `migration:` (`enabled`, délai maximum, CPU / mémoire).

### Test de persistance (2026-11-16)

Compteur à **6** → `kubectl -n kubequest-app delete pod kubequest-app-mysql-0` → pod recréé →
compteur toujours à **6** ✅ (même PVC `data-kubequest-app-mysql-0`).

### Bonnes pratiques du Deployment

| Réglage | Valeur | Pourquoi |
|---|---|---|
| Replicas | **2** | Si un pod tombe, l'autre continue de servir |
| Anti-affinité | `required`, `topologyKey: kubernetes.io/hostname` | Jamais 2 pods de l'app sur la même machine : l'app survit à la perte d'un **node**, pas seulement d'un pod |
| Ressources | requests 100m / 128Mi, limits 500m / 256Mi | Réserver le nécessaire, ne jamais prendre la place des autres (nœuds de 4 Go partagés) |
| Liveness probe | `GET /robots.txt` | « Le pod est-il vivant ? » : fichier statique servi par Apache, **sans** Laravel ni MySQL |
| Readiness probe | `GET /` | « Le pod peut-il servir ? » : la page lit le compteur en base |
| Utilisateur | non-root, `runAsUser: 33` (www-data) | Moindre privilège. Valeur **numérique** obligatoire : l'image déclare `USER www-data` (un nom), que Kubernetes ne sait pas vérifier |
| Droits | `allowPrivilegeEscalation: false`, `capabilities: drop ALL`, seccomp `RuntimeDefault` | L'app ne peut pas gagner de droits supplémentaires |
| Token Kubernetes | non monté (`automount: false`) | L'app n'appelle jamais l'API Kubernetes |
| Labels | `app.kubernetes.io/*` + `part-of: kubequest` | Recommandations Kubernetes + policy 04 |
| Annotation `checksum/config` | empreinte de la ConfigMap | Les pods redémarrent automatiquement quand la configuration change |

**Pourquoi la liveness n'est pas sur `/`** : si MySQL tombe, `/` répond 500. Avec une liveness sur `/`,
Kubernetes redémarrerait tous les pods de l'app en boucle (`CrashLoopBackOff`), sans rien réparer.
Avec la séparation liveness / readiness, les pods restent vivants et sont seulement retirés du trafic.
C'est aussi ce qui empêchera une version défaillante de recevoir du trafic (démo du déploiement progressif).

```mermaid
flowchart TD
    k["Kubernetes (kubelet)<br/>interroge chaque pod"] -->|"toutes les 10 s"| live{"Liveness<br/>GET /robots.txt<br/>« Es-tu vivant ? »"}
    k -->|"toutes les 5 s"| ready{"Readiness<br/>GET /<br/>« Es-tu prêt ? »"}
    live -->|"répond"| l_ok["Rien à faire"]
    live -->|"3 échecs de suite"| l_ko["Le conteneur est redémarré"]
    ready -->|"répond"| r_ok["Le pod reçoit des visiteurs"]
    ready -->|"3 échecs de suite"| r_ko["Le pod est retiré du Service<br/>mais n'est PAS redémarré"]
```

Exemple vécu lors du test de coupure de MySQL : `/robots.txt` répond toujours (liveness ✅, pas de
redémarrage), `/` répond 500 (readiness ❌, plus de trafic) → dès que MySQL revient, `/` répond à
nouveau et les pods reçoivent de nouveau des visiteurs, **sans aucun redémarrage**.

### Mise à jour progressive (RollingUpdate)

Quand une nouvelle version est déployée, Kubernetes remplace les pods **un par un**, sans jamais
réduire le nombre de pods prêts.

| Réglage | Valeur | Pourquoi |
|---|---|---|
| `strategy.type` | `RollingUpdate` | Remplacement progressif, pod par pod |
| `maxSurge` | `1` | Un pod de la nouvelle version est créé **en plus** (3 pods pendant la mise à jour ; 3 nodes → compatible avec l'anti-affinité) |
| `maxUnavailable` | `0` | Un ancien pod n'est supprimé **qu'une fois le nouveau prêt** : jamais moins de 2 pods qui servent |
| `minReadySeconds` | `10` | Le nouveau pod doit rester prêt 10 s avant d'être jugé fiable |
| `progressDeadlineSeconds` | `180` | Si la nouvelle version n'est pas prête en 3 min, la mise à jour est déclarée en échec (`ProgressDeadlineExceeded`) ; les anciens pods continuent de servir |

```mermaid
sequenceDiagram
    participant K as Kubernetes
    participant V1 as Pods v1 (x2)
    participant V2 as Pod v2
    K->>V2: crée 1 pod de la nouvelle version (maxSurge: 1)
    Note over V1: les 2 pods v1 servent toujours le trafic
    alt v2 devient prêt (readiness OK pendant 10 s)
        K->>V1: supprime 1 pod v1, puis recommence pour le suivant
        Note over V2: au final : 2 pods v2, aucune coupure
    else v2 n'est jamais prêt (version défaillante)
        Note over K,V2: aucun pod v1 supprimé (maxUnavailable: 0)
        K-->>K: après 3 min : ProgressDeadlineExceeded
        Note over V1: v1 continue de servir → helm rollback pour nettoyer
    end
```

**C'est ce qui empêche une version défaillante de prendre la place** : sa readiness échoue, elle ne
reçoit jamais de trafic, et l'ancienne version reste en service jusqu'au retour en arrière.

### Tests réalisés (k3d)

| Test | Commande | Résultat |
|---|---|---|
| Admission policies appliquées en local (01, 02, 04, 05) | `kubectl apply -f 01-non-root.yaml -f 02-resources.yaml -f 04-labels.yaml -f 05-readiness-probe.yaml` | Chart accepté ✅ |
| Coupure de MySQL | `kubectl -n kubequest-app scale statefulset kubequest-app-mysql --replicas=0` puis `=1` | Pods de l'app en `0/1` puis `1/1`, **0 restart** ✅ |
| Test Helm | `helm test kubequest-app -n kubequest-app` | `Phase: Succeeded` ✅ |
| Pod non conforme | `kubectl -n kubequest-app run pirate --image=nginx:1.27` | **Refusé** par `kubequest-non-root` ✅ |
| Anti-affinité (3 nodes) | `kubectl -n kubequest-app scale deployment kubequest-app --replicas=4` | 3 pods `Running` (1 par node) + 1 pod `Pending` : `3 node(s) didn't match pod anti-affinity rules` ✅ |
| Mise à jour sans coupure | `kubectl -n kubequest-app rollout restart deployment kubequest-app`, avec un pod de test qui appelle le Service toutes les 0,5 s | Pods remplacés un par un ; **aucune requête en erreur** ✅ |
| Version défaillante | `helm upgrade kubequest-app . -n kubequest-app --set readinessProbe.httpGet.path=/page-qui-nexiste-pas` | Nouveau pod bloqué en `0/1`, les 2 anciens restent `1/1` ; après 3 min : `ProgressDeadlineExceeded` ✅ |
| Trafic pendant les 2 tests ci-dessus | Pod de test, ~10 min | **895 requêtes, 895 réponses `200`**, zéro erreur ✅ |
| Retour en arrière | `helm rollback kubequest-app 6 -n kubequest-app` | Pod défaillant supprimé, nouvelle révision 8 « Rollback to 6 » ✅ |
| Installation de zéro (base vide), sans `kubectl exec` | `helm uninstall`, suppression du PVC MySQL, puis `helm upgrade --install` | Job `Complete 1/1` en 30 s : il attend MySQL, puis crée les 5 tables ; app `1/1`, `helm test` réussi ✅ |
| Nouvelle mise à jour | `helm upgrade kubequest-app . -n kubequest-app` | Job relancé : `Nothing to migrate.` ✅ |

La policy 03 (images GHCR uniquement) n'est pas appliquée sur k3d, où l'on utilise l'image construite sur le poste.
Le déploiement GitOps, lui, utilise les images du registry privé (voir [Images dans le registry privé](#images-dans-le-registry-privé-ghcr)).

### Déploiement GitOps (ArgoCD)

Git décrit ce qu'on veut ; ArgoCD fait en sorte que le cluster y ressemble.

```
application/gitops/
├── base/                 commun à tous les clusters : namespace, chart à utiliser, nombre de pods, version
├── overlays/local/       cluster de test : base + secrets chiffrés pour ce cluster
├── overlays/aws/         cluster AWS : base + secrets chiffrés + MySQL sur l'EFS (HTTPS à ajouter)
├── seal-secrets.sh       crée les secrets chiffrés d'un cluster
└── seal-regcred.sh       chiffre le token qui permet au cluster de télécharger nos images
```

| Question | Réponse |
|---|---|
| Que doit lire ArgoCD ? | `application/gitops/overlays/local` (ou `aws`), namespace `kubequest-app` |
| Le chart est-il recopié ? | Non : Kustomize réutilise `application/helm/kubequest-app` (`helmCharts`, option `--enable-helm`) |
| Comment livrer une nouvelle version ? | Changer `image.tag` dans `base/values.yaml`, puis commit et merge |
| Pourquoi le chart MySQL est-il dans Git ? | Kustomize ne télécharge pas les dépendances d'un chart : sans `charts/mysql-10.2.4.tgz`, le rendu échoue. Ce fichier est public et ne contient aucun mot de passe |

Voir ce qui sera déployé, sans toucher au cluster (depuis la racine du dépôt) :

```bash
kubectl kustomize --enable-helm application/gitops/overlays/local
```

Sur AWS, MySQL range ses données sur l'EFS partagé : l'overlay ajoute `storageClassName: efs` au volume de MySQL
(retouche du rendu du chart, `patches` dans `overlays/aws/kustomization.yaml`). Le volume `efs-mysql` (2Gi) est
décrit dans [la documentation du stockage](../infrastructure/platform/storage/README.md).

État : ArgoCD lit le dossier et les secrets de l'app et de MySQL sont déchiffrés ; démarrage de l'app
avec les images du registry **pas encore testé**.

#### Secrets chiffrés (SealedSecrets)

Un SealedSecret est un coffre fermé : tout le monde peut le fermer avec le **certificat public** du cluster,
seul ce cluster peut l'ouvrir avec sa **clé privée**. Le coffre peut donc aller dans Git.

```bash
cd application/gitops
./seal-secrets.sh ../../infrastructure/gitops/sealed-secrets/certificates/local-public.pem local
```

Le script génère des mots de passe aléatoires, les chiffre et écrit `sealed-app-secrets.yaml` et
`sealed-mysql-secrets.yaml` dans l'overlay. Rien n'est écrit en clair, ni affiché.

- **Un coffre ne s'ouvre qu'avec la clé qui l'a fermé.** Le cluster AWS reprend la clé sauvegardée du cluster local :
  `overlays/aws/` contient donc une **copie** des 3 fichiers de `overlays/local/`.
  Si AWS a un jour sa propre clé : relancer `seal-secrets.sh` et `seal-regcred.sh` avec le certificat d'AWS et `aws`.
- **Ne pas renommer** le Secret ni changer son namespace : le coffre ne s'ouvrirait plus.
- ⚠️ **Ne pas régénérer** les secrets d'un cluster qui a déjà une base : MySQL garde le mot de passe enregistré à la création de son volume.

#### Images dans le registry privé (GHCR)

Le cluster ne peut pas utiliser les images d'un poste : il les télécharge depuis GHCR. Elles existent en `amd64`
(nos postes) et en `arm64` (nœuds AWS Graviton), sous le même nom.

| Image | Adresse |
|---|---|
| App | `ghcr.io/epitechmscpropromo2027/t-clo-901-nce-9-1-kube-4/kubequest-app:0.1.0` |
| MySQL | `ghcr.io/epitechmscpropromo2027/t-clo-901-nce-9-1-kube-4/mysql:8.0.37-debian-12-r2` (copie de l'image Bitnami) |

Publier une nouvelle version (depuis la racine du dépôt, après `docker login ghcr.io`) :

```bash
docker buildx build --platform linux/amd64,linux/arm64 \
  -t ghcr.io/epitechmscpropromo2027/t-clo-901-nce-9-1-kube-4/kubequest-app:<tag> \
  --push application/src
```

Puis changer `image.tag` dans `application/gitops/base/values.yaml`. Ne jamais réutiliser un tag déjà publié.

Construire pour ARM depuis un poste `amd64` demande `docker-buildx` et `qemu-user-binfmt` (Ubuntu 26.04).

Le registry est privé : le cluster s'y connecte avec le Secret `regcred`, un token GitHub en **lecture seule**
(`read:packages`), chiffré comme les autres secrets :

```bash
cd application/gitops
./seal-regcred.sh ../../infrastructure/gitops/sealed-secrets/certificates/local-public.pem local
```

⚠️ Ce token **expire** : sans renouvellement, un nœud qui n'a pas encore l'image ne peut plus la télécharger. Créer un nouveau token, relancer le script, puis commit et merge.

Droits des tokens et copie d'une image publique : [documentation du registry](../infrastructure/platform/registry/README.md).

## 8. Dépannage

### Les 5 commandes de diagnostic

À lancer dans cet ordre quand quelque chose ne va pas (après avoir vérifié `kubectl config current-context`) :

```bash
kubectl -n kubequest-app get pods                         # 1. état des pods (READY, STATUS, RESTARTS)
kubectl -n kubequest-app describe pod <nom-du-pod>        # 2. section "Events" en bas : pourquoi il ne démarre pas
kubectl -n kubequest-app logs <nom-du-pod>                # 3. ce que l'app affiche (erreurs Laravel / MySQL)
kubectl -n kubequest-app logs <nom-du-pod> --previous     # 4. logs du conteneur AVANT son dernier redémarrage
kubectl -n kubequest-app get events --sort-by=.lastTimestamp   # 5. tout ce qui s'est passé récemment dans le namespace
```

Lire un `STATUS` :

| STATUS | Signification |
|---|---|
| `Running` + `1/1` | Tout va bien |
| `Running` + `0/1` | Le conteneur tourne mais n'est **pas prêt** (readiness en échec) : il ne reçoit pas de trafic |
| `CrashLoopBackOff` | Le conteneur plante ou est tué en boucle ; Kubernetes attend de plus en plus longtemps avant de réessayer (jusqu'à 5 min) |
| `ImagePullBackOff` / `ErrImagePull` | L'image ne peut pas être téléchargée (nom, tag ou accès au registry) |
| `Pending` | Aucun node ne peut accueillir le pod (ressources insuffisantes, volume non disponible…) |

### Problèmes fréquents

✅ = rencontré pendant nos tests.

| Symptôme | Cause | Solution |
|---|---|---|
| ✅ Logs : `getaddrinfo for mysql failed` | L'app ne trouve pas MySQL : base absente ou `DB_HOST` incorrect | Vérifier que le pod `kubequest-app-mysql-0` existe et que `DB_HOST` vaut `<release>-mysql` |
| ✅ Logs : `SQLSTATE[42S02] Table 'app_database.counters' doesn't exist` | Le Job de migration n'a pas (encore) réussi | `kubectl -n kubequest-app logs job/kubequest-app-migrate`. Dépannage manuel : `kubectl -n kubequest-app exec deploy/kubequest-app -- php artisan migrate --force` |
| ✅ Logs du Job : `SQLSTATE[HY000] [2002] Connection refused` puis `MySQL is not ready yet` | MySQL démarre encore | Normal : le Job réessaie toutes les 5 s, jusqu'à `Migrated` |
| Job en échec : `DeadlineExceeded`, ou `helm upgrade` bloqué puis en erreur | MySQL n'a pas répondu en 5 min | Vérifier `kubequest-app-mysql-0` (`describe pod`, `logs`), puis relancer `helm upgrade` : un nouveau Job remplace l'ancien |
| ✅ `helm upgrade` : `chart file "…" is larger than the maximum file size` | Commande lancée depuis le mauvais dossier : `.` désigne le dossier courant | `cd application/helm/kubequest-app`, vérifier avec `ls` (`Chart.yaml` doit apparaître), relancer |
| Logs : `SQLSTATE[HY000] [1045] Access denied for user` | Le mot de passe de l'app (`DB_PASSWORD`) est différent de celui de MySQL (`mysql-password`) | Remettre la même valeur dans les deux Secrets. ⚠️ MySQL n'enregistre le mot de passe **qu'à la première création du volume** : changer le Secret ensuite ne change pas le mot de passe en base |
| ✅ `kubectl exec` échoue : `container not found` | Le pod est en `CrashLoopBackOff`, aucun conteneur ne tourne au moment de la commande | `kubectl -n kubequest-app rollout restart deployment kubequest-app`, puis relancer la commande dès que le pod est `Running` |
| ✅ `port-forward` : `bind: address already in use` | Le port local est déjà pris (en local, `8080` est utilisé par le load balancer k3d) | Utiliser un autre port : `port-forward svc/kubequest-app 8090:80` |
| ✅ Pods de l'app en `0/1` après un redémarrage de MySQL | MySQL met 30 à 60 s à redémarrer ; tant qu'il n'est pas prêt, `/` répond 500 | Attendre : les pods redeviennent `1/1` seuls, sans redémarrage. Vérifier que `kubequest-app-mysql-0` est bien `1/1` |
| ✅ Refus : `ValidatingAdmissionPolicy 'kubequest-…' denied request` | La ressource ne respecte pas une règle du cluster ; le nom de la policy et le message indiquent laquelle | `non-root` → `runAsNonRoot` / `allowPrivilegeEscalation: false` · `resources` → requests + limits CPU et mémoire · `labels` → `app.kubernetes.io/name`, `instance`, `part-of: kubequest` · `readiness-probe` → readinessProbe · `allowed-images` → image du registry privé avec un tag explicite |
| Pod bloqué : `image has non-numeric user (www-data), cannot verify user is non-root` | `runAsNonRoot: true` avec une image qui déclare un **nom** d'utilisateur | Indiquer l'uid numérique : `runAsUser: 33` (déjà fait dans `values.yaml`) |
| ✅ Pod de l'app en `Pending` : `didn't match pod anti-affinity rules` | Chaque node a déjà un pod de l'app (anti-affinité) : il y a plus de replicas que de nodes | Normal si `replicas` > nombre de nodes. Réduire les replicas ou ajouter un node |
| ✅ MySQL en `Pending` au redémarrage du cluster : `didn't match PersistentVolume's node affinity` | En local, le volume `local-path` est sur le disque d'**une seule** machine : MySQL ne peut démarrer que là, et attend qu'elle soit prête | Attendre que le node soit `Ready`. Sur AWS, le volume EFS est **partagé** entre les machines : le problème disparaît |
| ✅ `rollout status` : `exceeded its progress deadline` / un nouveau pod reste en `0/1` | La nouvelle version n'est jamais prête (readiness en échec) : la mise à jour est bloquée, l'ancienne version sert toujours | `describe pod` du nouveau pod (section Events) pour voir pourquoi ; corriger, ou revenir en arrière : `helm history` puis `helm rollback kubequest-app <révision> -n kubequest-app` |
| ✅ `kubectl logs -f` : `failed to create fsnotify watcher: too many open files` | Limite Linux `inotify` atteinte sur le poste (WSL / k3d) ; le pod, lui, fonctionne | Sans suivi en direct : `kubectl logs <pod> --tail=20`. Durable : `sudo sysctl fs.inotify.max_user_instances=512` (et l'ajouter dans `/etc/sysctl.d/`) |
| ✅ La ConfigMap a changé mais l'app garde les anciennes valeurs | Les variables d'environnement ne sont lues qu'au démarrage du pod | Automatique grâce à l'annotation `checksum/config` ; sinon `kubectl -n kubequest-app rollout restart deployment kubequest-app` |
| ✅ `helm lint` : `chart directory is missing these dependencies: mysql` | Le fichier `charts/mysql-10.2.4.tgz` est absent | Le récupérer depuis Git, ou `helm dependency update` dans `application/helm/kubequest-app` |
| Pod en `CreateContainerConfigError` : `secret "kubequest-app-secrets" not found` | Le SealedSecret n'a pas été ouvert (controller absent, ou chiffré pour un autre cluster) | `kubectl -n kubequest-app describe sealedsecret kubequest-app-secrets` (section Events) ; si besoin, rechiffrer avec le certificat de ce cluster |
| `ImagePullBackOff` sur l'app | Image introuvable dans le cluster (local) ou Secret `regcred` absent, ou token expiré (registry privé) | En local : importer l'image dans k3d (`k3d image import kubequest-app:<tag> -c <cluster>`). Avec GHCR : vérifier `imagePullSecrets` et le Secret `regcred` ; token expiré → relancer `seal-regcred.sh` |
| ✅ `kubectl` : `connection refused` | Le cluster local est arrêté, ou le mauvais contexte est sélectionné | `kubectl config current-context`, puis `k3d cluster start <cluster>` |

## 9. À venir

- [x] Cluster local de test (k3d)
- [x] Images de l'app et de MySQL dans le registry privé (amd64 + arm64)
- [x] Chart Helm de l'application
- [x] Base MySQL via chart officiel
- [x] Deployment : replicas, probes, resources, labels, non-root
- [x] Anti-affinité : replicas sur des nodes différents
- [x] Stratégie RollingUpdate (mise à jour sans coupure, version défaillante bloquée)
- [x] Migrations via un Job (au lieu de `kubectl exec`)
- [x] Manifests GitOps (Kustomize) et secrets chiffrés pour le cluster local
- [ ] Déploiement par ArgoCD
