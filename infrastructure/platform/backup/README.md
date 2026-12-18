# CronJob de sauvegarde MySQL

Chaque jour à **13h (heure de Paris)**, un Job fait un `mysqldump` de la base `app_database`,
le compresse et le range sur l'**EFS** (`/kubequest/backups`). Les sauvegardes de plus de 7 jours sont supprimées.

## Le besoin

Le volume persistant de MySQL (voir `../storage`) protège contre la perte d'un pod ou d'un node.
Il ne protège pas contre une **erreur** : table supprimée, migration ratée, données écrasées.
Le volume garde alors fidèlement l'erreur. Un dump daté permet de revenir à l'état d'un jour précis.

## Fonctionnement

| Réglage | Valeur | Pourquoi |
|---|---|---|
| `schedule` | `0 13 * * *`, `timeZone: Europe/Paris` | Les VM AWS sont éteintes chaque soir à 21h : une sauvegarde de nuit ne tournerait jamais |
| `startingDeadlineSeconds` | 21600 (6 h) | Si le cluster démarre après 13h, la sauvegarde manquée est lancée quand même |
| `concurrencyPolicy` | `Forbid` | Jamais deux sauvegardes en même temps |
| `mysqldump --single-transaction` | | Sauvegarde cohérente sans bloquer l'app |
| Fichier `.tmp` puis `gzip -t` puis renommage | | Un dump coupé ou corrompu n'est jamais pris pour une vraie sauvegarde |
| `KEEP_DAYS` | 7 | L'EFS est limité à 20 Go par groupe |
| Mot de passe | `MYSQL_PWD` depuis le Secret `kubequest-mysql-secrets` | Jamais dans Git ni dans la ligne de commande |
| Image | MySQL Bitnami copiée dans notre GHCR, même version que la base | `mysqldump` de la même version ; respecte la policy 03 |

Le CronJob respecte les 5 admission policies : non-root (UID 1001), `allowPrivilegeEscalation: false`,
requests/limits, image GHCR avec tag, labels. Pas de readinessProbe : la règle 05 ne vise que les
Deployments et StatefulSets.

## Prérequis

1. Stockage : `kubectl apply -k infrastructure/platform/storage/aws` (PV `efs-mysql-backups`)
2. MySQL déployé par le chart de l'app (Service `kubequest-app-mysql`, Secret `kubequest-mysql-secrets`)
3. Image copiée dans GHCR (toutes architectures, nos nodes sont ARM64) :
   ```bash
   docker buildx imagetools create \
     -t ghcr.io/epitechmscpropromo2027/t-clo-901-nce-9-1-kube-4/mysql:8.0.37-debian-12-r2 \
     docker.io/bitnamilegacy/mysql:8.0.37-debian-12-r2
   ```
4. Secret `regcred` dans `kubequest-app` (voir `../registry`)

## Installer et vérifier

```bash
kubectl apply -k infrastructure/platform/backup/aws
kubectl get cronjob -n kubequest-app mysql-backup

# Lancer une sauvegarde tout de suite, sans attendre 13h
kubectl create job -n kubequest-app --from=cronjob/mysql-backup backup-manuel
kubectl logs -n kubequest-app job/backup-manuel -f
```

Log attendu :

```
Sauvegarde de app_database depuis kubequest-app-mysql -> /backups/app_database_2026-12-18_1016.sql.gz
OK : 817 octets
Rotation : suppression des sauvegardes de plus de 7 jours
Sauvegardes présentes :
-rw-r--r-- 1 1001 1001 817 Dec 18 10:16 app_database_2026-12-18_1016.sql.gz
```

## Restaurer

`restore-job.yaml` (jamais appliqué automatiquement) : mettre le nom du fichier dans `BACKUP_FILE`, puis

```bash
kubectl apply -f infrastructure/platform/backup/restore-job.yaml
kubectl logs -n kubequest-app job/mysql-restore -f
kubectl delete job -n kubequest-app mysql-restore
```

## Résultats (kind v1.37, overlay `local`, 2026-12-18)

| Test | Résultat |
|---|---|
| Version AWS contrôlée par les 5 policies (`--dry-run=server`) | ✅ acceptée |
| Image publique (overlay local) contrôlée par la policy 03 | ✅ refusée, comme prévu |
| Job lancé depuis le CronJob | ✅ dump de 817 octets écrit sur le volume, propriétaire 1001 |
| Table supprimée puis `restore-job.yaml` | ✅ table et données revenues |
| Fichier vieux de 10 jours et fichier de 3 jours | ✅ seul celui de 10 jours est supprimé |
| Exécution planifiée à 13h sur AWS | à vérifier quand le cluster AWS est monté |

L'overlay `local` remplace seulement l'image par `docker.io/bitnamilegacy/mysql` (pas de GHCR sur un PC) :
il n'est accepté que si la policy 03 n'est pas installée.
