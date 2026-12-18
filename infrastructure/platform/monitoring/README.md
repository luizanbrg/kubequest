# Monitoring et alertes (kube-prometheus-stack)

Prometheus collecte les métriques du cluster et de l'app, **Alertmanager** reçoit les alertes,
**Grafana** les affiche. Installé par Argo CD (`infrastructure/gitops/applications/monitoring.yaml`)
dans le namespace `monitoring`.

## Choix : kube-prometheus-stack plutôt que VictoriaMetrics

| Critère | kube-prometheus-stack | VictoriaMetrics |
|---|---|---|
| Alertes et dashboards Kubernetes prêts à l'emploi | ✅ ~150 règles + dashboards | À importer |
| CRDs `ServiceMonitor` / `PrometheusRule` (utilisées par la plupart des charts) | ✅ natives | Compatibles via conversion |
| Mémoire | Plus gourmand | Plus léger |
| Documentation, standard de fait | ✅ | Moins répandu |

Le surcoût mémoire est maîtrisé par la rétention courte et des limits partout (voir « Ressources »).

## Contenu

| Fichier | Rôle |
|---|---|
| `values.yaml` | Réglages du chart officiel `kube-prometheus-stack` 96.7.0 |
| `rules/kubequest-alerts.yaml` | Alertes propres au projet (PrometheusRule) |
| `../../gitops/applications/monitoring.yaml` | Application Argo CD : chart + `values.yaml` + `rules/` |

Réglages importants :
- **Rétention 2 jours / 1 Go**, pas de volume : la TSDB de Prometheus sur NFS (EFS) est déconseillée.
- **etcd, controller-manager, scheduler, kube-proxy non surveillés** : avec kubeadm ils n'exposent leurs
  métriques que sur `127.0.0.1`, ce qui déclencherait des alertes « Down » permanentes et fausses.
- Prometheus lit les `ServiceMonitor` et `PrometheusRule` de **tous** les namespaces.
- Grafana : `https://grafana.3.120.212.20.sslip.io`, certificat Let's Encrypt (`letsencrypt-production`),
  mot de passe admin dans le Secret `grafana-admin` (SealedSecret sur AWS). OIDC via dex préparé,
  désactivé tant que dex n'est pas en ligne (`auth.generic_oauth.enabled`).

## Alertes du projet

| Alerte | Sévérité | Se déclenche quand |
|---|---|---|
| `KubequestAppDown` | critical | Aucun pod de l'app prêt depuis 2 min |
| `KubequestAppDegraded` | warning | Moins de replicas prêts que demandé depuis 10 min |
| `KubequestMysqlDown` | critical | MySQL pas prêt depuis 2 min |
| `KubequestPodRestarting` | warning | Plus de 3 redémarrages d'un conteneur en 15 min |
| `KubequestBackupFailed` | warning | Un Job de sauvegarde MySQL a échoué |
| `KubequestBackupTooOld` | warning | Aucune sauvegarde réussie depuis 26 h |

Plus les règles par défaut du chart : node à court de mémoire ou de disque, pod en CrashLoop, PVC plein, etc.

## Installer (hors Argo CD)

```bash
kubectl create namespace monitoring
kubectl create secret generic grafana-admin -n monitoring \
  --from-literal=admin-user=admin --from-literal=admin-password=<mot-de-passe>
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts
helm install monitoring prometheus-community/kube-prometheus-stack --version 96.7.0 \
  -n monitoring -f infrastructure/platform/monitoring/values.yaml
kubectl apply -k infrastructure/platform/monitoring/rules
```

## Vérifier / démontrer

```bash
kubectl get pods -n monitoring
# Règles du projet chargées
kubectl -n monitoring port-forward svc/monitoring-kube-prometheus-prometheus 9090:9090
#   -> http://localhost:9090/alerts  (groupes kubequest-app et kubequest-backup)
# Alertes reçues par Alertmanager
kubectl -n monitoring port-forward svc/monitoring-kube-prometheus-alertmanager 9093:9093
#   -> http://localhost:9093
```

Démo d'alerte : passer l'app à 0 replica prêt (ou déployer la v2 défaillante) → `KubequestAppDown`
passe *pending* puis *firing* au bout de 2 minutes et apparaît dans Alertmanager.

## Ressources (mesurées sur kind, au repos)

| Pod | Mémoire utilisée | Limit |
|---|---|---|
| Grafana (+ 2 sidecars) | ~250 Mi + 2 × ~80 Mi | 384 Mi + 2 × 192 Mi |
| Prometheus | ~220 Mi | 900 Mi |
| kube-state-metrics, Alertmanager, operator | ~35 Mi chacun | 96 / 64 / 128 Mi |
| node-exporter (1 par node) | ~15 Mi | 64 Mi |

## Résultats (kind v1.37, 3 nodes, 2026-12-18)

| Test | Résultat |
|---|---|
| Installation du chart avec ces valeurs | ✅ tous les pods `Running`, 22 cibles de scraping `up` |
| Règles `kubequest-*` chargées | ✅ 6 règles, santé `ok` |
| Fausse app jamais prête dans `kubequest-app` | ✅ `KubequestAppDown` firing et reçue par Alertmanager (critical) |
| Premier essai : sidecars Grafana à 96 Mi | ❌ OOMKilled → limits relevées à 192 Mi, 0 redémarrage ensuite |
| Grafana à 248 Mi pour une limit de 256 Mi | limit relevée à 384 Mi |
| Sur AWS (ARM64, 4 Go) | à vérifier quand le cluster AWS est monté |
