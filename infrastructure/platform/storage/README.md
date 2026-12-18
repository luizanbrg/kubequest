# Stockage persistant sur l'EFS (StorageClass `efs`)

Les données de MySQL et ses sauvegardes sont rangées sur l'**EFS fourni au groupe**
(`fs-017b7f7344d19535f`, eu-central-1). Elles survivent au redémarrage, à la suppression du pod
et au changement de node.

## Choix

| Option | Retenue ? | Pourquoi |
|---|---|---|
| Driver EFS CSI (provisionnement automatique) | Non | Demande des droits IAM (`elasticfilesystem:*`) que notre rôle étudiant n'a pas |
| **PV statiques NFS vers l'EFS** | **Oui** | Natif Kubernetes, aucun composant à installer, l'EFS est un serveur NFS v4.1 |
| `hostPath` sur `/mnt/efs` (déjà monté sur les 3 nodes) | Secours | Marche aussi, mais dépend du montage fait sur chaque node hors Kubernetes |

- StorageClass `efs` sans provisioner : chaque volume est déclaré à la main.
- `reclaimPolicy: Retain` : supprimer un PVC ne supprime jamais les données.
- Chaque PV a un `claimRef` : il est réservé à un PVC précis, aucun autre pod ne peut le prendre.

## Volumes

| PV | Dossier sur l'EFS | Taille | Accès | Réservé au PVC (namespace `kubequest-app`) |
|---|---|---|---|---|
| `efs-mysql` | `/kubequest/mysql` | 2Gi | RWO | `data-kubequest-app-mysql-0` (créé par le StatefulSet Bitnami) |
| `efs-mysql-backups` | `/kubequest/backups` | 5Gi | RWX | `mysql-backups` (CronJob de backup) |

L'EFS est limité à **20 Go par groupe** (au-delà il passe en lecture seule) : 2 + 5 Gi laissent de la marge.
Sur NFS la taille n'est pas imposée : la rotation des sauvegardes la garde sous contrôle.

## Côté application

Dans les values AWS du chart :

```yaml
mysql:
  primary:
    persistence:
      storageClass: efs
```

## Installer

1. Préparer l'EFS (client NFS sur les nodes + dossiers au propriétaire 1001) :
   ```bash
   cd infrastructure/ansible && ansible-playbook platform-efs.yml
   ```
   Pourquoi 1001 : MySQL Bitnami tourne avec l'UID 1001 et Kubernetes n'applique pas `fsGroup` sur un volume NFS.
2. Créer la StorageClass et les PV :
   ```bash
   kubectl apply -k infrastructure/platform/storage/aws
   ```
3. Déployer MySQL (chart de l'app) : son PVC se lie tout seul à `efs-mysql`.

Vérifier :

```bash
kubectl get storageclass efs
kubectl get pv efs-mysql efs-mysql-backups
kubectl get pvc -n kubequest-app          # data-kubequest-app-mysql-0 : Bound / efs-mysql
```

## Test de persistance (preuve)

```bash
# 1. écrire une ligne
kubectl exec -n kubequest-app kubequest-app-mysql-0 -c mysql -- \
  mysql -uroot -p<mot-de-passe-root> -e "CREATE TABLE IF NOT EXISTS app_database.preuve (id INT PRIMARY KEY, txt VARCHAR(50)); REPLACE INTO app_database.preuve VALUES (1,'avant');"
# 2. supprimer le pod (le StatefulSet en recrée un, sur n'importe quel node)
kubectl delete pod -n kubequest-app kubequest-app-mysql-0
kubectl wait pod -n kubequest-app kubequest-app-mysql-0 --for=condition=Ready --timeout=240s
# 3. relire : la ligne est toujours là
kubectl exec -n kubequest-app kubequest-app-mysql-0 -c mysql -- \
  mysql -uroot -p<mot-de-passe-root> -e "SELECT * FROM app_database.preuve;"
```

Le compteur de l'app sert aussi de preuve : sa valeur doit rester la même après la suppression du pod MySQL.

## Résultats

| Test | Où | Résultat |
|---|---|---|
| PVC du StatefulSet lié au PV `efs-mysql` (StorageClass `efs`) | kind v1.37, overlay `local` (2026-12-18) | ✅ `Bound` |
| Ligne écrite, pod supprimé, ligne relue dans le nouveau pod | kind, overlay `local` | ✅ donnée conservée, fichiers au propriétaire 1001 |
| Même test sur l'EFS réel | AWS | à faire dès que le cluster AWS est monté |

## Tester en local

L'overlay `local` remplace le montage NFS par un dossier du node (pas d'EFS sur un PC) :

```bash
kind create cluster --name plateforme
docker exec plateforme-control-plane sh -c 'mkdir -p /var/efs/kubequest/mysql /var/efs/kubequest/backups && chown -R 1001:1001 /var/efs/kubequest'
kubectl apply -k infrastructure/platform/storage/local
```
