# Logs centralisés (Loki + Alloy)

**Alloy** lit les logs de tous les pods du cluster et les envoie à **Loki**, qui les stocke 72 h.
On les cherche dans **Grafana** (datasource « Loki », ajoutée automatiquement), par namespace, pod,
conteneur, application ou node. Installé par Argo CD (`infrastructure/gitops/applications/logging.yaml`)
dans le namespace `monitoring`, à côté de Grafana.

## Choix

| Composant | Choix | Pourquoi |
|---|---|---|
| Stockage des logs | Loki, mode **SingleBinary** | Imposé par le sujet ; un seul pod au lieu de 6+ en mode distribué (nodes à 4 Go) |
| Collecte | **Grafana Alloy** (Deployment, 1 pod) | Remplaçant officiel de Promtail ; lit les logs via l'API Kubernetes : ni root ni `hostPath` |
| Stockage Loki | `emptyDir` 2 Gi, rétention 72 h | Loki sur NFS (EFS) est déconseillé ; perdre les logs au redémarrage du pod est acceptable ici |
| Caches memcached, gateway, canary | Désactivés | Trop gourmands pour le besoin |
| Multi-tenant | Désactivé | Une seule équipe (bonus possible : kube-rbac-proxy) |

L'app envoie déjà ses logs sur stderr (`LOG_CHANNEL: stderr`) : Alloy les récupère sans rien changer à l'app.

## Contenu

| Fichier | Rôle |
|---|---|
| `loki-values.yaml` | Chart officiel `grafana/loki` 7.7.0 |
| `alloy-values.yaml` | Chart officiel `grafana/alloy` 1.17.0, avec sa configuration de collecte |
| `grafana-datasource.yaml` | ConfigMap lue par le sidecar de Grafana (label `grafana_datasource: "1"`) |
| `../../gitops/applications/logging.yaml` | Application Argo CD : les 2 charts + ce dossier |

Labels ajoutés à chaque ligne de log : `namespace`, `pod`, `container`, `app` (= `app.kubernetes.io/name`), `node`.

## Chercher des logs (Grafana → Explore → Loki)

| Besoin | Requête LogQL |
|---|---|
| Tous les logs de l'app | `{namespace="kubequest-app"}` |
| Seulement les pods Laravel | `{namespace="kubequest-app", app="kubequest-app"}` |
| Les erreurs | `{namespace="kubequest-app"} \|= "ERROR"` |
| Les sauvegardes MySQL | `{namespace="kubequest-app", app="mysql-backup"}` |
| Un node précis | `{node="kube-2"}` |

## Installer (hors Argo CD)

Prérequis : le monitoring (Grafana) est installé dans `monitoring`.

```bash
helm repo add grafana https://grafana.github.io/helm-charts
helm install loki grafana/loki --version 7.7.0 -n monitoring -f infrastructure/platform/logging/loki-values.yaml
helm install alloy grafana/alloy --version 1.17.0 -n monitoring -f infrastructure/platform/logging/alloy-values.yaml
kubectl apply -k infrastructure/platform/logging
```

## Vérifier

```bash
kubectl get pods -n monitoring | grep -E 'loki|alloy'
kubectl -n monitoring port-forward svc/loki 3100:3100
curl -s localhost:3100/loki/api/v1/label/namespace/values          # namespaces vus par Loki
curl -sG localhost:3100/loki/api/v1/query_range --data-urlencode 'query={namespace="kubequest-app"}' --data-urlencode limit=5
```

## Résultats (kind v1.37, 3 nodes, 2026-12-18)

| Test | Résultat |
|---|---|
| Loki et Alloy installés avec ces valeurs | ✅ `Running`, 0 redémarrage |
| Namespaces reçus par Loki | ✅ `kube-system`, `kubequest-app`, `local-path-storage`, `monitoring` |
| Recherche `{namespace="kubequest-app"}` | ✅ lignes de l'app de test renvoyées, avec le nom du pod |
| Datasource Loki dans Grafana | ✅ présente, « Data source successfully connected » |
| Mémoire au repos | Loki ~140 Mi (limit 512 Mi), Alloy ~60 Mi (limit 256 Mi) |
| Sur AWS (ARM64, 4 Go) | à vérifier quand le cluster AWS est monté |
