# Phase 5 — Bootstrap GitOps with Argo CD

**Project:** KUBE — Kubernetes Infrastructure  
**Environment:** Local development with Multipass on macOS  
**Deployment method:** Ansible + Argo CD + GitHub  
**Status:** Completed and validated

---

## 1. Objective

The objective of Phase 5 was to introduce **GitOps** into our Kubernetes infrastructure by installing and configuring Argo CD.

During Phases 1–4, we provisioned and configured our Kubernetes cluster using Ansible.

Until this phase, infrastructure components were installed using Ansible playbooks and Kubernetes manifests applied through `kubectl`.

With GitOps, we introduce a declarative deployment model in which **Git becomes the source of truth for Kubernetes resources managed by Argo CD**.

The goals were to:

- Install Argo CD automatically using Ansible.
- Configure a GitHub repository as the GitOps configuration source.
- Implement the App of Apps pattern.
- Deploy Kubernetes workloads through Git.
- Enable automatic synchronization and self-healing.
- Validate the deployment using a test NGINX application.
- Keep the implementation portable for future AWS deployment.

Ansible remains responsible for provisioning the underlying infrastructure and bootstrapping Argo CD.

Argo CD becomes responsible for deploying and reconciling Kubernetes applications declared in Git.

---

## 2. Prerequisites

Phase 5 relies on the infrastructure configured in the previous phases.

| Phase | Component | Status |
|---|---|---|
| Phase 1 | Multipass VMs and Ansible connectivity | Completed |
| Phase 2 | OS preparation, containerd and Kubernetes binaries | Completed |
| Phase 3 | Kubernetes cluster initialization with kubeadm | Completed |
| Phase 4 | Calico CNI and Pod networking | Completed |
| Phase 5 | Argo CD and GitOps bootstrap | Completed |

### 2.1 Existing cluster

The local environment consists of three Ubuntu 24.04 VMs running through Multipass.

| Node | IP address | Role |
|---|---|---|
| control-plane | 192.168.252.2 | Kubernetes control plane |
| worker-1 | 192.168.252.3 | Worker |
| worker-2 | 192.168.252.4 | Worker |

Additional configuration:

- Kubernetes: v1.35
- Container runtime: containerd
- CNI: Calico
- Pod network: `10.244.0.0/16`
- Service network: `10.96.0.0/12`
- Provisioning and configuration: Ansible
- Kubernetes administration: kubectl on macOS

The Kubernetes API was already accessible from macOS using the local kubeconfig configured during Phase 3.

### 2.2 Prerequisite validation

Before proceeding, we verified cluster availability:

```bash
kubectl get nodes -o wide
kubectl get pods -n kube-system
kubectl get pods -n calico-system
kubectl get pods -n tigera-operator
kubectl cluster-info
kubectl get --raw='/readyz'
```

Expected results:

- All three Kubernetes nodes in `Ready` status.
- Kubernetes system Pods running.
- Calico networking components operational.
- Kubernetes API responding with `ok`.

This confirmed the cluster was ready to host Argo CD.

---

## 3. Architecture and design decisions

### 3.1 GitOps architecture

Our infrastructure management is divided into two layers.

**Layer 1 — Ansible**

Ansible manages:

- VM configuration.
- Operating system prerequisites.
- Container runtime.
- Kubernetes installation.
- Cluster initialization.
- Calico installation.
- Initial Argo CD installation.

**Layer 2 — Argo CD**

Argo CD manages:

- Kubernetes Applications declared in Git.
- Application Deployments.
- Services and namespaces.
- Future Kubernetes add-ons and platform services.
- Automatic reconciliation of managed resources.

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
             Bootstrap Argo CD
                      |
                      v
             +----------------+
             |    Argo CD     |
             +----------------+
                      |
                      | Reads configuration
                      v
             GitHub repository
                      |
                      v
             GitOps Applications
                      |
                      v
             Kubernetes resources
                      |
             +--------+--------+
             |                 |
          worker-1          worker-2
```

### 3.2 Why Ansible installs Argo CD

GitOps introduces a bootstrap dependency:

If Argo CD is responsible for deploying Kubernetes resources from Git, something must first install Argo CD itself.

We resolved this using **Ansible as the bootstrap mechanism**.

Ansible installs Argo CD and creates the initial root Application.

Afterward, Argo CD retrieves the desired configuration from Git and manages the child Applications and their resources.

This prevents a circular dependency during cluster initialization.

### 3.3 Why Argo CD is installed from macOS

Unlike previous Ansible phases, the Phase 5 playbook runs locally.

The playbook uses:

```yaml
hosts: localhost
connection: local
```

The Kubernetes API is already reachable from macOS through `kubectl`.

Therefore, Ansible does not need to connect to the control-plane VM through SSH to install Argo CD.

The execution flow becomes:

```text
Mac
 |
 +-- Ansible
       |
       +-- kubectl
             |
             +-- Kubernetes API
                   |
                   +-- Argo CD resources
```

This also improves portability because the deployment depends on Kubernetes API connectivity rather than a specific control-plane VM address.

### 3.4 Why Calico remains managed by Ansible

Calico was deliberately kept outside Argo CD management at this stage.

Argo CD requires working cluster networking to communicate with Kubernetes services and repositories.

Since Calico provides this networking, managing its initial installation through Argo CD could introduce a dependency problem.

For our project:

- Ansible manages Kubernetes and Calico.
- Ansible bootstraps Argo CD.
- Argo CD manages subsequent Kubernetes workloads.

This separation can be revisited later if necessary.

---

## 4. Repository organization

The infrastructure repository was extended to include the new Argo CD Ansible role and GitOps configuration.

The relevant structure is:

```text
kube-ansible-local/
|
├── ansible/
│   |
│   ├── phase5-gitops.yml
│   |
│   ├── roles/
│   │   └── argocd/
│   │       ├── defaults/
│   │       │   └── main.yml
│   │       └── tasks/
│   │           └── main.yml
│   |
│   └── files/
│       └── argocd/
│           ├── install.yaml
│           └── root-app.yaml
│
├── gitops/
│   ├── bootstrap/
│   │   └── root-app.yaml
│   │
│   ├── applications/
│   │   └── demo-app.yaml
│   │
│   └── workloads/
│       └── demo/
│           ├── namespace.yaml
│           ├── deployment.yaml
│           └── service.yaml
│
└── ...
```

The structure distinguishes between two responsibilities.

**`ansible/`**

Contains the automation needed to install Argo CD and initialize GitOps.

**`gitops/`**

Contains the Kubernetes configuration that Argo CD retrieves from GitHub.

This means that after the initial bootstrap, most application changes can be performed through Git without rerunning Ansible.

### 4.1 Git repositories

The local infrastructure repository is:

`kube-ansible-local`

The GitHub repositories used in our project include:

- `luizanbrg/kube-local`
- `luizanbrg/kubequest`

The local working branch used during our final validation was `dev`.

The Argo CD root Application must reference the correct remote repository and branch containing the GitOps manifests.

For example, our project has used:

```yaml
repoURL: https://github.com/luizanbrg/kubequest.git
targetRevision: dev
path: infrastructure/gitops/applications
```

The exact path must match the directory layout in the selected remote repository.

Ansible does not automatically transfer the local files to GitHub. They must be committed and pushed before Argo CD can retrieve them.

---

## 5. Installing Argo CD

### 5.1 Installation manifest

We chose to install Argo CD using its official Kubernetes installation manifest, pinned to a specific release.

The manifest was stored locally at:

```text
ansible/files/argocd/install.yaml
```

This was done for reproducibility.

Using a locally stored versioned manifest ensures that multiple executions of our Ansible playbook use the same installation configuration instead of silently adopting a newer version.

The installation was designed around Argo CD v3.6.1.

The official manifest can be retrieved using:

```bash
curl -fL \
  https://raw.githubusercontent.com/argoproj/argo-cd/v3.6.1/manifests/install.yaml \
  -o ansible/files/argocd/install.yaml
```

The manifest includes the Kubernetes resources required by Argo CD, including:

- CustomResourceDefinitions (CRDs).
- Deployments and StatefulSets.
- Services.
- ServiceAccounts.
- Roles and ClusterRoles.
- RoleBindings and ClusterRoleBindings.
- ConfigMaps and related configuration resources.

### 5.2 Ansible role variables

File:

`ansible/roles/argocd/defaults/main.yml`

```yaml
---
argocd_namespace: argocd

argocd_manifest: "{{ playbook_dir }}/files/argocd/install.yaml"

argocd_root_application: "{{ playbook_dir }}/files/argocd/root-app.yaml"
```

These variables define:

| Variable | Purpose |
|---|---|
| `argocd_namespace` | Namespace where Argo CD is installed |
| `argocd_manifest` | Local installation manifest |
| `argocd_root_application` | Root Application manifest used for bootstrap |

The Ansible variable `playbook_dir` ensures the files are resolved relative to the location of the playbook.

This avoids hardcoding an absolute path specific to one developer's computer.

### 5.3 Ansible role tasks

File:

`ansible/roles/argocd/tasks/main.yml`

The role performs nine tasks.

**Task 1 — Verify Kubernetes API connectivity**

```yaml
- name: Verify Kubernetes API connectivity
  ansible.builtin.command:
    argv:
      - kubectl
      - get
      - --raw=/readyz
  register: kubernetes_ready
  changed_when: false
```

This verifies that the local machine can communicate with the Kubernetes API.

**Task 2 — Generate the namespace manifest**

```yaml
- name: Create Argo CD namespace
  ansible.builtin.command:
    argv:
      - kubectl
      - create
      - namespace
      - "{{ argocd_namespace }}"
      - --dry-run=client
      - -o
      - yaml
  register: argocd_namespace_manifest
  changed_when: false
```

This command generates the namespace definition without immediately creating the resource.

**Task 3 — Apply the namespace**

```yaml
- name: Apply Argo CD namespace
  ansible.builtin.command:
    argv:
      - kubectl
      - apply
      - -f
      - -
  args:
    stdin: "{{ argocd_namespace_manifest.stdout }}"
  register: namespace_apply
  changed_when: >
    'created' in namespace_apply.stdout or
    'configured' in namespace_apply.stdout
```

The namespace is created only if it does not already exist, or updated if its configuration differs.

**Task 4 — Install Argo CD**

```yaml
- name: Install Argo CD
  ansible.builtin.command:
    argv:
      - kubectl
      - apply
      - --server-side
      - --field-manager=ansible-argocd-bootstrap
      - -n
      - "{{ argocd_namespace }}"
      - -f
      - "{{ argocd_manifest }}"
  register: argocd_install
  changed_when: >
    'created' in argocd_install.stdout or
    'configured' in argocd_install.stdout or
    'serverside-applied' in argocd_install.stdout
```

We use `kubectl apply --server-side` to install the Argo CD resources.

Server-side apply delegates the reconciliation of the declarative configuration to the Kubernetes API server.

It is particularly useful for the installation of CRDs containing large schemas.

**Task 5 — Wait for Argo CD CRDs**

```yaml
- name: Wait for Argo CD CRDs to become established
  ansible.builtin.command:
    argv:
      - kubectl
      - wait
      - --for=condition=Established
      - --timeout=180s
      - crd/applications.argoproj.io
      - crd/appprojects.argoproj.io
  changed_when: false
```

Argo CD introduces new Kubernetes resource types, including `Application` and `AppProject`.

Their CRDs must be established before we create the root Application.

**Task 6 — Wait for the Argo CD server**

```yaml
- name: Wait for Argo CD server
  ansible.builtin.command:
    argv:
      - kubectl
      - rollout
      - status
      - deployment/argocd-server
      - -n
      - "{{ argocd_namespace }}"
      - --timeout=300s
  changed_when: false
```

The Argo CD server provides the web interface and API.

**Task 7 — Wait for the repository server**

```yaml
- name: Wait for Argo CD repository server
  ansible.builtin.command:
    argv:
      - kubectl
      - rollout
      - status
      - deployment/argocd-repo-server
      - -n
      - "{{ argocd_namespace }}"
      - --timeout=300s
  changed_when: false
```

The repository server retrieves and processes application configuration from Git repositories.

**Task 8 — Wait for the Application controller**

```yaml
- name: Wait for Argo CD application controller
  ansible.builtin.command:
    argv:
      - kubectl
      - rollout
      - status
      - statefulset/argocd-application-controller
      - -n
      - "{{ argocd_namespace }}"
      - --timeout=300s
  changed_when: false
```

The Application controller monitors the actual Kubernetes resources and reconciles them with the desired state defined in Git.

**Task 9 — Bootstrap the root Application**

```yaml
- name: Bootstrap root GitOps Application
  ansible.builtin.command:
    argv:
      - kubectl
      - apply
      - -n
      - "{{ argocd_namespace }}"
      - -f
      - "{{ argocd_root_application }}"
  register: root_application_apply
  changed_when: >
    'created' in root_application_apply.stdout or
    'configured' in root_application_apply.stdout
```

This is the actual GitOps bootstrap step.

Ansible creates the first Argo CD Application, which points to the Git directory containing all child Application definitions.

Afterward, Argo CD takes over management of those child Applications.

---

## 6. Phase 5 Ansible playbook

File:

`ansible/phase5-gitops.yml`

```yaml
---
- name: Phase 5 - Bootstrap GitOps with Argo CD
  hosts: localhost
  connection: local
  gather_facts: false

  roles:
    - argocd
```

Unlike previous phases, this playbook is executed against `localhost`.

This is because the installation uses `kubectl` and the existing kubeconfig on macOS.

The playbook does not require the Multipass SSH inventory.

### 6.1 Syntax verification

Before executing the playbook:

```bash
cd ansible

ansible-playbook --syntax-check phase5-gitops.yml
```

### 6.2 Execution

```bash
ansible-playbook phase5-gitops.yml
```

This performs the entire bootstrap process automatically.

---

## 7. Configuring the root GitOps Application

We implemented the **App of Apps** pattern.

Instead of creating every Argo CD Application manually, we created one root Application that manages other Applications.

The architecture is:

```text
Argo CD
   |
   +-- infra-root
          |
          +-- demo-app
                 |
                 +-- Namespace
                 +-- Deployment
                 +-- Service
```

### 7.1 Root Application

File:

`gitops/bootstrap/root-app.yaml`

Representative configuration:

```yaml
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
  name: infra-root
  namespace: argocd

spec:
  project: default

  source:
    repoURL: https://github.com/luizanbrg/kubequest.git
    targetRevision: dev
    path: infrastructure/gitops/applications

  destination:
    server: https://kubernetes.default.svc
    namespace: argocd

  syncPolicy:
    automated:
      prune: true
      selfHeal: true
    syncOptions:
      - CreateNamespace=true
```

The configuration defines:

| Field | Description |
|---|---|
| `repoURL` | GitHub repository containing GitOps manifests |
| `targetRevision` | Git branch followed by Argo CD |
| `path` | Directory containing child Application definitions |
| `destination.server` | Kubernetes API address |
| `destination.namespace` | Namespace for Application resources |
| `automated` | Enables automatic synchronization |
| `prune` | Removes managed resources deleted from Git |
| `selfHeal` | Reconciles changes made directly to Kubernetes |

The address:

```text
https://kubernetes.default.svc
```

refers to the Kubernetes API Service inside the cluster.

It allows the Application configuration to work without hardcoding the local control-plane IP address.

### 7.2 Bootstrap manifest copy

The root Application was also stored at:

```text
ansible/files/argocd/root-app.yaml
```

This copy is used by Ansible during installation.

The GitOps copy is stored in:

```text
gitops/bootstrap/root-app.yaml
```

Both must remain consistent.

For the initial implementation, the copy can be created with:

```bash
cp gitops/bootstrap/root-app.yaml \
   ansible/files/argocd/root-app.yaml
```

---

## 8. Creating the child Application

File:

`gitops/applications/demo-app.yaml`

Representative configuration:

```yaml
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
  name: demo-app
  namespace: argocd
  finalizers:
    - resources-finalizer.argocd.argoproj.io

spec:
  project: default

  source:
    repoURL: https://github.com/luizanbrg/kubequest.git
    targetRevision: dev
    path: infrastructure/gitops/workloads/demo

  destination:
    server: https://kubernetes.default.svc
    namespace: gitops-demo

  syncPolicy:
    automated:
      prune: true
      selfHeal: true
    syncOptions:
      - CreateNamespace=true
```

This child Application is responsible for deploying the resources in the demo workload directory.

It is not created manually with `kubectl`.

Instead:

1. Ansible creates `infra-root`.
2. Argo CD reads the root Application's Git directory.
3. Argo CD discovers `demo-app.yaml`.
4. Argo CD creates the child Application.
5. The child Application deploys the workload manifests.

This is the central mechanism of the App of Apps pattern.

---

## 9. Creating the demonstration workload

To validate GitOps, we used a simple NGINX application.

It includes a Namespace, Deployment and Service.

### 9.1 Namespace

File:

`gitops/workloads/demo/namespace.yaml`

```yaml
apiVersion: v1
kind: Namespace
metadata:
  name: gitops-demo
  labels:
    app.kubernetes.io/part-of: gitops-demo
```

This provides an isolated namespace for our demonstration resources.

### 9.2 Deployment

File:

`gitops/workloads/demo/deployment.yaml`

Initial configuration:

```yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  name: nginx-demo
  namespace: gitops-demo

spec:
  replicas: 2

  selector:
    matchLabels:
      app: nginx-demo

  template:
    metadata:
      labels:
        app: nginx-demo

    spec:
      containers:
        - name: nginx
          image: nginx:1.28.0

          ports:
            - containerPort: 80

          resources:
            requests:
              cpu: 50m
              memory: 64Mi
            limits:
              cpu: 250m
              memory: 128Mi
```

The Deployment initially requests two NGINX replicas.

Kubernetes schedules and manages the Pods using its normal Deployment controller.

Argo CD is responsible for keeping the Deployment configuration synchronized with Git.

### 9.3 Service

File:

`gitops/workloads/demo/service.yaml`

```yaml
apiVersion: v1
kind: Service
metadata:
  name: nginx-demo
  namespace: gitops-demo

spec:
  type: ClusterIP

  selector:
    app: nginx-demo

  ports:
    - port: 80
      targetPort: 80
      protocol: TCP
```

The Service provides a stable internal endpoint for NGINX.

Using `ClusterIP` avoids exposing the demonstration application publicly.

---

## 10. Git repository synchronization

Argo CD retrieves manifests from the GitHub repository specified in its Application configuration.

Therefore, the manifests must exist in the remote repository before synchronization succeeds.

The general workflow is:

```text
Local development
       |
       v
Modify YAML manifests
       |
       v
Validate changes
       |
       v
Git commit
       |
       v
Git push
       |
       v
GitHub repository
       |
       v
Argo CD detects changes
       |
       v
Kubernetes reconciliation
```

### 10.1 YAML validation

A local Kubernetes dry run can be performed using:

```bash
kubectl apply \
  --dry-run=client \
  --validate=false \
  -f gitops/workloads/demo/
```

This checks local processing of the manifests without creating resources.

Because `--validate=false` disables schema validation, additional validation is useful when modifying complex manifests.

### 10.2 Git commits

Our infrastructure uses a local development repository with multiple Git remotes.

During the project, we established separate workflows for publishing changes to `kube-local` and `kubequest`.

The active local development branch during the final Phase 5 verification was `dev`.

When publishing GitOps manifests, it is essential to ensure that:

- The correct remote repository receives the changes.
- The branch referenced by Argo CD contains the latest manifests.
- The remote directory matches the Application `path`.
- No credentials or sensitive configuration are committed.

A successful local commit alone is not sufficient. Argo CD reads the remote Git repository, not the developer's local files.

---

## 11. Accessing Argo CD

### 11.1 Verify Argo CD resources

```bash
kubectl get pods -n argocd
```

The installation contains multiple components, including:

- `argocd-server`
- `argocd-repo-server`
- `argocd-application-controller`
- `argocd-applicationset-controller`
- `argocd-dex-server`
- `argocd-redis`

The Pods should be Running and Ready.

### 11.2 Verify the Service

```bash
kubectl get svc -n argocd
```

### 11.3 Access the dashboard

We use Kubernetes port forwarding:

```bash
kubectl port-forward \
  svc/argocd-server \
  -n argocd \
  8080:443
```

The dashboard is available at:

`https://localhost:8080`

The default local installation uses a self-signed certificate, so the browser may display a certificate warning.

### 11.4 Retrieve the initial administrator password

```bash
kubectl -n argocd get secret argocd-initial-admin-secret \
  -o jsonpath='{.data.password}' | base64 --decode

echo
```

The initial username is:

```text
admin
```

For the final platform, this local authentication mechanism will be replaced or integrated with the required OIDC authentication.

Administrator passwords must never be stored in the GitOps repository.

---

## 12. Validating Argo CD synchronization

### 12.1 Check the Applications

```bash
kubectl get applications -n argocd
```

The expected result is:

```text
NAME        SYNC STATUS   HEALTH STATUS
infra-root  Synced        Healthy
demo-app    Synced        Healthy
```

These two statuses have different meanings.

**Synced**

The resource configuration deployed in Kubernetes matches the desired configuration defined in Git.

**Healthy**

The Application resources are in an operational state according to Argo CD's health assessment.

An Application can be Healthy without being Synced, or Synced without being Healthy.

For our completed Phase 5 validation, both states were checked successfully.

### 12.2 Check the demonstration workload

```bash
kubectl get all -n gitops-demo
```

We expect to find:

- NGINX Pods.
- An NGINX Deployment.
- An NGINX Service.
- A ReplicaSet.

Verify the Deployment:

```bash
kubectl rollout status \
  deployment/nginx-demo \
  -n gitops-demo
```

### 12.3 Test NGINX

```bash
kubectl port-forward \
  -n gitops-demo \
  svc/nginx-demo \
  8081:80
```

Open:

`http://localhost:8081`

The NGINX welcome page confirms that the Service can route traffic to the running application.

---

## 13. Testing GitOps reconciliation

Two mechanisms were included in our GitOps configuration: automatic synchronization and self-healing.

### 13.1 Automatic synchronization

The NGINX Deployment initially declared:

```yaml
replicas: 2
```

To test GitOps, the desired replica count can be changed to:

```yaml
replicas: 3
```

After committing and pushing this modification to the branch monitored by Argo CD, the controller detects the change and updates the Deployment.

Verification:

```bash
kubectl get deployment nginx-demo \
  -n gitops-demo
```

Expected result:

```text
NAME         READY   UP-TO-DATE   AVAILABLE
nginx-demo   3/3     3            3
```

No manual `kubectl apply` is required.

This demonstrates the principal GitOps workflow: changes are made in Git and reconciled into Kubernetes automatically.

### 13.2 Self-healing

The root and child Applications are configured with:

```yaml
syncPolicy:
  automated:
    prune: true
    selfHeal: true
```

Self-healing allows Argo CD to correct configuration drift.

For example, if the desired Git configuration specifies three replicas, we can intentionally modify the live Deployment:

```bash
kubectl scale deployment nginx-demo \
  --replicas=1 \
  -n gitops-demo
```

Argo CD eventually detects the drift and restores the desired number of replicas.

This demonstrates that manually changing Kubernetes resources does not permanently override the desired configuration stored in Git.

### 13.3 Automatic pruning

The `prune: true` setting enables automatic deletion of managed resources removed from Git.

This is useful for keeping the cluster aligned with its desired configuration.

However, pruning must be used carefully with sensitive resources such as:

- PersistentVolumeClaims.
- Databases.
- Stateful applications.
- Critical infrastructure components.

For our demonstration workload, automatic pruning is acceptable.

---

## 14. Idempotency and Ansible validation

An important part of Phase 5 was verifying that the Ansible playbook could be executed repeatedly.

After the initial installation, we executed:

```bash
ansible-playbook phase5-gitops.yml
```

The final reported result was:

```text
PLAY RECAP

localhost : ok=9 changed=1 unreachable=0 failed=0
```

### 14.1 Interpretation

| Result | Value | Meaning |
|---|---|---|
| `ok` | 9 | All tasks completed successfully |
| `changed` | 1 | One task reported a change |
| `unreachable` | 0 | No connectivity issues |
| `failed` | 0 | No execution failures |
| `skipped` | 0 | No tasks skipped |

The following tasks reported `ok`:

```text
Verify Kubernetes API connectivity
Create Argo CD namespace
Apply Argo CD namespace
Wait for Argo CD CRDs to become established
Wait for Argo CD server
Wait for Argo CD repository server
Wait for Argo CD application controller
Bootstrap root GitOps Application
```

The only task that reported `changed` was:

```text
Install Argo CD
```

### 14.2 Why Argo CD installation reports `changed`

The installation task uses:

```bash
kubectl apply --server-side
```

The Ansible task also contains:

```yaml
changed_when: >
  'created' in argocd_install.stdout or
  'configured' in argocd_install.stdout or
  'serverside-applied' in argocd_install.stdout
```

Server-side apply can return `serverside-applied` even when the submitted manifest does not introduce a meaningful configuration change.

Consequently, Ansible reports the task as changed.

This is a limitation of the current `changed_when` detection rather than evidence that resources were unnecessarily recreated.

### 14.3 Idempotency conclusion

The playbook was successfully rerun without errors.

The repeated execution did not fail or require a new cluster installation.

The observed result confirms that the bootstrap process is **safely rerunnable under the tested conditions**.

However, Ansible's change reporting is not perfectly idempotent because it does not accurately distinguish all no-op server-side apply operations.

Improving change detection is a possible future enhancement, but it is not required for the current phase.

---

## 15. Troubleshooting reference

### 15.1 Argo CD Application remains `Unknown`

Command:

```bash
kubectl get applications -n argocd
```

Possible output:

```text
NAME         SYNC STATUS   HEALTH STATUS
infra-root   Unknown       Healthy
```

This generally means Argo CD cannot determine whether the live state matches Git.

Possible causes include:

- Repository connectivity problems.
- Incorrect repository URL.
- Incorrect Git branch.
- Incorrect manifest path.
- Repository authentication problems.
- Repository server errors.

Inspect:

```bash
kubectl describe application infra-root -n argocd
```

Check the repository server:

```bash
kubectl logs \
  -n argocd \
  deployment/argocd-repo-server \
  --tail=100
```

### 15.2 GitHub TLS handshake timeout

A problem encountered during our project was a TLS handshake timeout when Argo CD attempted to access GitHub.

This differs from an authentication error.

A TLS handshake timeout generally indicates a connectivity or TLS negotiation problem.

Potential causes include:

- DNS resolution issues.
- Network routing problems.
- Firewall restrictions.
- Proxy configuration problems.
- TLS connectivity failures.

Useful diagnostics:

```bash
kubectl get pods -n argocd -o wide

kubectl logs \
  -n argocd \
  deployment/argocd-repo-server \
  --tail=100
```

The repository server's ability to reach GitHub is essential because Argo CD retrieves the desired configuration directly from the remote repository.

### 15.3 Incorrect repository path

An Application can point to the correct repository while still referencing a nonexistent directory.

For example:

```yaml
path: infrastructure/gitops/applications
```

Argo CD expects this exact path to exist within the selected Git revision.

The correct path depends on the structure that was actually pushed to GitHub, not the local path on macOS.

### 15.4 Incorrect Git branch

The field:

```yaml
targetRevision: dev
```

tells Argo CD to follow the `dev` branch.

If the manifests were only pushed to another branch, Argo CD will not see those changes.

This is particularly important because our project uses multiple remotes and feature branches.

### 15.5 Argo CD Pods are not ready

Check:

```bash
kubectl get pods -n argocd
kubectl get events -n argocd --sort-by=.lastTimestamp
```

For more details:

```bash
kubectl describe pod <pod-name> -n argocd
```

Potential causes include resource shortages, failed container image pulls, Pod scheduling issues and networking problems.

---

## 16. AWS portability

Although Phase 5 was implemented locally, the configuration was designed for future deployment on AWS EC2 instances.

The same overall architecture can be reused:

