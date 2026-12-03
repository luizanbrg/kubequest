# Phase 5 — Bootstrap GitOps with Argo CD

**Project:** KUBE — Kubernetes / AWS Infrastructure  
**Responsibility:** P1 — Argo CD and infrastructure GitOps  
**Environment:** macOS, Multipass, Ubuntu 24.04, Kubernetes v1.35  
**Automation:** Ansible  
**GitOps:** Argo CD, Kustomize, Helm rendering  
**Status:** Completed and validated

---

## 1. Objective

The objective of Phase 5 was to introduce GitOps into the Kubernetes infrastructure using Argo CD.

The cluster had previously been created and configured using Ansible during Phases 1–4.

Phase 5 introduces a declarative deployment model where Git becomes the source of truth for Kubernetes resources managed by Argo CD.

The implementation objectives were:

- Automate Argo CD installation using Ansible.
- Establish a GitOps repository structure.
- Implement the App of Apps pattern.
- Deploy Kubernetes resources automatically from Git.
- Configure automatic synchronization, pruning and self-healing.
- Integrate Kustomize using bases and environment-specific overlays.
- Enable Helm chart rendering through Kustomize.
- Validate the complete deployment process using a demonstration application.
- Prepare the infrastructure for future AWS deployment and integration with P2's Laravel application.

The application itself is not deployed during this phase. Its integration depends on Sealed Secrets, the application GitOps configuration and MySQL prerequisites.

---

## 2. Prerequisites

The following phases had already been completed:

| Phase | Description |
|---|---|
| Phase 1 | Multipass VMs and Ansible connectivity |
| Phase 2 | OS prerequisites, containerd and Kubernetes binaries |
| Phase 3 | Kubernetes cluster initialization using kubeadm |
| Phase 4 | Calico CNI and networking |
| Phase 5 | Argo CD and GitOps bootstrap |

### Existing infrastructure

| Node | IP address | Role |
|---|---|---|
| control-plane | 192.168.252.2 | Kubernetes control plane |
| worker-1 | 192.168.252.3 | Worker |
| worker-2 | 192.168.252.4 | Worker |

Additional characteristics:

- Kubernetes v1.35
- Ubuntu 24.04
- containerd
- Calico networking
- Pod CIDR: `10.244.0.0/16`
- Service CIDR: `10.96.0.0/12`
- Ansible execution from macOS
- Kubernetes API access through local kubeconfig

Before installation, cluster availability was verified:

```bash
kubectl get nodes
kubectl get pods -n kube-system
kubectl get pods -n calico-system
kubectl cluster-info
kubectl get --raw='/readyz'
```

The Kubernetes nodes were Ready, and the cluster networking and API were operational.

---

## 3. Architecture

### 3.1 Separation between Ansible and Argo CD

Ansible remains responsible for:

- VM and operating system configuration.
- Container runtime installation.
- Kubernetes cluster creation.
- Calico networking.
- Initial Argo CD installation and bootstrap.

Argo CD manages:

- Kubernetes resources declared in Git.
- Platform components.
- Applications and workloads.
- Synchronization between Git and the cluster.

Architecture:

```text
                    macOS
                      |
                    Ansible
                      |
                      v
              Kubernetes API
                      |
                      v
              Argo CD bootstrap
                      |
                      v
                  Argo CD
                      |
                      v
                 GitHub
                      |
              +-------+-------+
              |               |
              v               v
       Infrastructure     Application
           GitOps           GitOps
              |               |
              v               v
       Platform tools     Laravel + MySQL
```

The infrastructure path is already operational. The application path is prepared architecturally but awaits integration.

### 3.2 Bootstrap problem

Argo CD is supposed to deploy Kubernetes resources using Git.

However, Argo CD must first be installed before it can manage anything.

We resolve this dependency by using Ansible to install Argo CD and create the initial root Application.

Afterward, Argo CD manages the child Applications and their Kubernetes resources.

### 3.3 Repository separation

The project allows infrastructure and application GitOps configurations to be maintained in separate directories within the same GitHub repository.

The team agreed to the following organization:

```text
kubequest/
├── infrastructure/
│   ├── ansible/
│   └── gitops/
│       ├── bootstrap/
│       ├── applications/
│       └── workloads/
│
└── application/
    ├── src/
    ├── helm/
    └── gitops/             # P2 integration
        ├── base/
        └── overlays/
            ├── local/
            └── aws/
```

Responsibilities:

- P1 maintains infrastructure GitOps and the Argo CD configuration.
- P2 maintains the application's GitOps configuration, Helm chart and Kustomize overlays.
- P1 creates the Argo CD Application that references P2's configuration.

The shared team repository is `luizanbrg/kubequest`, using the `dev` branch.

During local validation, the existing NGINX demo Application was configured to follow `luizanbrg/kube-local`, also on `dev`.

These two Git remotes must not be confused when integrating the team's application.

---

## 4. Argo CD installation using Ansible

### 4.1 Ansible role organization

The following files are used:

```text
infrastructure/
├── ansible/
│   ├── phase5-gitops.yml
│   ├── files/
│   │   └── argocd/
│   │       ├── install.yaml
│   │       └── root-app.yaml
│   └── roles/
│       └── argocd/
│           ├── defaults/
│           │   └── main.yml
│           └── tasks/
│               └── main.yml
│
└── gitops/
    ├── bootstrap/
    │   └── root-app.yaml
    └── applications/
        └── demo-app.yaml
```

Argo CD is installed using its official Kubernetes installation manifest, stored locally for reproducibility.

The installation uses server-side apply.

### 4.2 Role variables

File:

`infrastructure/ansible/roles/argocd/defaults/main.yml`

```yaml
---
argocd_namespace: argocd
argocd_manifest: "{{ playbook_dir }}/files/argocd/install.yaml"
argocd_root_application: "{{ playbook_dir }}/../gitops/bootstrap/root-app.yaml"
```

These variables define the namespace and manifest locations.

### 4.3 Playbook

File:

`infrastructure/ansible/phase5-gitops.yml`

```yaml
---
- name: Phase 5 - Bootstrap GitOps with Argo CD
  hosts: localhost
  connection: local
  gather_facts: false

  roles:
    - argocd
```

The playbook operates locally through the Kubernetes API instead of connecting to the Multipass nodes through SSH.

### 4.4 Ansible installation tasks

The Argo CD role now includes ten tasks:

1. Verify Kubernetes API connectivity.
2. Generate the Argo CD namespace manifest.
3. Apply the Argo CD namespace.
4. Install Argo CD using server-side apply.
5. Enable Helm rendering in Kustomize.
6. Wait for the Argo CD CRDs.
7. Wait for the Argo CD server.
8. Wait for the repository server.
9. Wait for the Application controller.
10. Bootstrap the root GitOps Application.

The fifth task was added after the initial installation to support P2's Helm/Kustomize integration.

---

## 5. App of Apps configuration

The App of Apps pattern was implemented to allow Argo CD to manage other Argo CD Applications.

```text
infra-root
    |
    v
infrastructure/gitops/applications/
    |
    +-- demo-app
    |
    +-- Future infrastructure Applications
    |
    +-- Future Laravel Application registration
```

The root Application reads child Application definitions from the GitHub repository.

A representative source configuration is:

```yaml
source:
  repoURL: https://github.com/luizanbrg/kube-local.git
  targetRevision: dev
  path: infrastructure/gitops/applications
```

The destination is the internal Kubernetes API:

```yaml
destination:
  server: https://kubernetes.default.svc
  namespace: argocd
```

Automatic synchronization was configured using:

```yaml
syncPolicy:
  automated:
    prune: true
    selfHeal: true
```

This enables Argo CD to reconcile the cluster automatically with Git.

The root Application was successfully bootstrapped and validated.

---

## 6. Kustomize integration

Kustomize was introduced to manage reusable Kubernetes manifests and environment-specific configurations.

The demonstration workload was organized as:

```text
infrastructure/gitops/workloads/demo/
├── base/
│   ├── kustomization.yaml
│   ├── namespace.yaml
│   ├── deployment.yaml
│   └── service.yaml
│
└── overlays/
    ├── local/
    │   └── kustomization.yaml
    └── aws/
        └── kustomization.yaml
```

### 6.1 Base configuration

The base contains the common Kubernetes resources:

```yaml
apiVersion: kustomize.config.k8s.io/v1beta1
kind: Kustomization

resources:
  - namespace.yaml
  - deployment.yaml
  - service.yaml
```

### 6.2 Local overlay

The local overlay customizes the base for our Multipass cluster.

Validated configuration:

```yaml
apiVersion: kustomize.config.k8s.io/v1beta1
kind: Kustomization

resources:
  - ../../base

replicas:
  - name: nginx-demo
    count: 3

commonAnnotations:
  environment: local
  managed-by: argocd-kustomize
```

### 6.3 AWS overlay

An additional AWS overlay was prepared for future deployment.

It allows the same application base to be reused with different replica counts, resource requests and environment-specific configuration.

The AWS overlay has not yet been deployed.

### 6.4 Argo CD application configuration

The demonstration Application follows:

```yaml
source:
  repoURL: https://github.com/luizanbrg/kube-local.git
  targetRevision: dev
  path: infrastructure/gitops/workloads/demo/overlays/local
```

Argo CD automatically detects the `kustomization.yaml` file.

The following verification was executed:

```bash
kubectl get application demo-app -n argocd \
  -o jsonpath='{.status.sourceType}{"\n"}'
```

Actual result:

```text
Kustomize
```

This confirmed that the application was rendered through Kustomize.

### 6.5 Final Kustomize validation

The following command was executed:

```bash
kubectl get deployment nginx-demo -n gitops-demo \
  -o jsonpath='{.spec.replicas}{" replicas, environment="}{.metadata.annotations.environment}{"\n"}'
```

Actual result:

```text
3 replicas, environment=local
```

The Deployment had three replicas and the annotation generated by the local Kustomize overlay.

This confirmed that the Kustomize configuration was successfully deployed by Argo CD.

---

## 7. Enable Helm rendering inside Kustomize

### 7.1 Context

P2 is responsible for converting the school's Laravel application from Docker Compose to Kubernetes.

A Helm chart has already been developed and tested independently.

The selected integration approach uses Kustomize's `helmCharts` feature to render this chart.

For this functionality, Argo CD must allow Kustomize to execute Helm rendering.

By default, this functionality is not enabled.

### 7.2 Required Argo CD configuration

The following entry must exist in the `argocd-cm` ConfigMap:

```yaml
data:
  kustomize.buildOptions: --enable-helm
```

This allows Argo CD's Kustomize integration to process Helm chart references.

### 7.3 Ansible implementation

File:

`infrastructure/ansible/roles/argocd/tasks/main.yml`

The following task was added immediately after the Argo CD installation task:

```yaml
- name: Enable Helm rendering in Argo CD Kustomize
  ansible.builtin.command:
    argv:
      - kubectl
      - patch
      - configmap
      - argocd-cm
      - -n
      - "{{ argocd_namespace }}"
      - --type=merge
      - -p
      - '{"data":{"kustomize.buildOptions":"--enable-helm"}}'
  register: argocd_kustomize_config
  changed_when: "'(no change)' not in argocd_kustomize_config.stdout"
```

This updates the existing Argo CD ConfigMap without overwriting unrelated configuration entries.

The patch can be reapplied during subsequent Ansible executions.

### 7.4 Execute the updated playbook

```bash
cd infrastructure/ansible

ansible-playbook phase5-gitops.yml
```

Actual final result:

```text
PLAY RECAP

localhost : ok=10 changed=1 unreachable=0 failed=0
```

All ten tasks completed successfully.

The `Install Argo CD` task continued reporting `changed` because the current change-detection condition also matches normal server-side apply output.

This does not by itself indicate that resources were recreated.

### 7.5 Verify the ConfigMap

```bash
kubectl get configmap argocd-cm -n argocd \
  -o go-template='{{index .data "kustomize.buildOptions"}}{{"\n"}}'
```

Actual result:

```text
--enable-helm
```

This confirms that the configuration is present in Argo CD.

### 7.6 Restart the repository server

The repository server was restarted to ensure it used the updated configuration.

```bash
kubectl rollout restart deployment/argocd-repo-server -n argocd

kubectl rollout status deployment/argocd-repo-server -n argocd
```

Actual result:

```text
deployment.apps/argocd-repo-server restarted

deployment "argocd-repo-server" successfully rolled out
```

A second ConfigMap verification returned:

```text
--enable-helm
```

The restart succeeded and the setting remained configured.

### 7.7 Result and limitations

Helm rendering is now enabled for Kustomize through Argo CD.

This prepares the platform for the application's future `helmCharts` configuration.

However, the actual Laravel chart and its MySQL dependency have not yet been validated through Argo CD.

In particular, the OCI dependency retrieval and chart-rendering behavior must be tested when P2's application GitOps configuration is integrated.

The option also applies globally to Kustomize builds using the default Argo CD configuration, so access to GitOps configuration must remain controlled.

---

## 8. Final GitOps validation

The following command was used:

```bash
kubectl get applications -n argocd
```

Actual result:

```text
NAME        SYNC STATUS   HEALTH STATUS
demo-app    Synced        Healthy
infra-root  Synced        Healthy
```

Both applications were synchronized and healthy.

Additional checks established that:

- The root Application was operating correctly.
- The demo Application was deployed through Kustomize.
- The local overlay was correctly applied.
- The NGINX Deployment had three replicas.
- The repository server restarted successfully.
- The Argo CD ConfigMap contained `--enable-helm`.
- The extended Ansible playbook executed without failures.

**Phase 5 validation status: Successful.**

---

## 9. Important technical decisions

### 9.1 Infrastructure and application separation

The team will maintain two distinct GitOps directories within the same repository.

P1 owns the infrastructure GitOps deployment mechanism.

P2 owns the application GitOps manifests.

### 9.2 Reuse the existing Helm chart

P2 has already implemented a Helm chart for Laravel and MySQL.

The future application Kustomize configuration will use the existing chart rather than duplicate its logic unnecessarily.

### 9.3 Avoid conflicting deployment tools

The same application must not be independently deployed through Helm and Argo CD into the same environment without a clear resource-ownership strategy.

For GitOps deployment, Argo CD will reconcile the desired manifests generated using Kustomize and Helm.

### 9.4 Keep the bootstrap reproducible

The Argo CD installation and Helm-rendering configuration are integrated into Ansible.

The bootstrap should be reproducible when creating a new cluster, including the future AWS environment.

### 9.5 Future AWS deployment

The shared AWS infrastructure consists of three EC2 `t4g.medium` instances using ARM64 processors and Amazon Linux.

The existing local automation must be adapted to this operating system and environment before deployment.

Application images must support ARM64.

---

## 10. Phase 5 results

The following objectives have been completed:

- [x] Argo CD installation automated through Ansible.
- [x] Root Application created.
- [x] App of Apps architecture configured.
- [x] Infrastructure GitOps synchronization validated.
- [x] Automatic sync, pruning and self-healing configured.
- [x] Kustomize base and overlays implemented for the demo.
- [x] Argo CD Kustomize detection verified.
- [x] NGINX Kustomize deployment validated.
- [x] Helm rendering enabled through `argocd-cm`.
- [x] Updated Ansible playbook executed successfully.
- [x] Repository server restarted and verified.
- [x] Existing Argo CD Applications confirmed Synced and Healthy.

---

## 11. Next phase — Phase 5.1: Sealed Secrets

The next phase will focus on managing Kubernetes Secrets securely through GitOps.

P1 is responsible for:

1. Installing the Sealed Secrets controller in the `sealed-secrets` namespace.
2. Integrating the controller into infrastructure GitOps.
3. Installing and validating the `kubeseal` client.
4. Testing secret encryption and automatic decryption.
5. Automating secure backup of the controller's sealing private keys using Ansible.
6. Protecting backup material using an approved encryption mechanism.
7. Validating restoration of the original key on a recreated controller.
8. Documenting the procedure for AWS cluster reconstruction.

The private sealing keys must never be committed to Git in plaintext.

This phase will enable P2 to store encrypted application secrets safely in the shared GitOps repository.

---

## 12. Application integration after Phase 5.1

After Sealed Secrets is operational, P1 and P2 can integrate the actual application.

### P2 responsibilities

- Finalize `application/gitops/` using Kustomize bases and local/AWS overlays.
- Reuse the existing Helm chart through `helmCharts`.
- Prepare application and MySQL SealedSecrets.
- Complete automatic Laravel database migrations.
- Prepare application and MySQL images in the private GHCR registry.
- Validate MySQL persistence and application configuration.

### P1 responsibilities

- Create the Argo CD Application pointing to `application/gitops/`.
- Integrate the Application definition into the existing App of Apps.
- Confirm that Kustomize can render the Helm chart and its MySQL dependency.
- Coordinate the required Secret and storage prerequisites.
- Validate synchronization and health through Argo CD.
- Support testing of the application deployment in the local Kubernetes cluster.
- Reproduce the integration on AWS after the cluster is ready.

### Required application deployment sequence

```text
Argo CD available
       |
       v
Sealed Secrets controller
       |
       v
Application secrets available
       |
       v
MySQL storage + database
       |
       v
Database migration Job
       |
       v
Laravel application
       |
       v
GitOps sync and health verification
```

Dependencies and application readiness must be explicitly tested; this sequence is the intended installation order, not a guarantee of synchronization ordering by itself.

The local integration should be validated before the AWS migration whenever possible.

---

## 13. Conclusion

Phase 5 established a functional and reproducible GitOps foundation using Ansible, Argo CD and Kustomize.

It also extended Argo CD to support rendering Helm charts from Kustomize, as required for the Laravel application's integration.

The infrastructure is now capable of managing Kubernetes resources declaratively through Git and is prepared for the next security and application integration stages.

**Phase 5 — Completed and validated.**

**Next: Phase 5.1 — Sealed Secrets controller, secure key backup and restoration.**
