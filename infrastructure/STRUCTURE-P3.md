# Organisation des configurations P3

Les dossiers ont la meme signification pour chaque composant :

- `base/` : configuration commune, reutilisable entre environnements.
- `local/` : configuration ou tests pour le PC / k3d.
- `aws/` : configuration publique pour kube-1 et les domaines du projet.

On ne cree un dossier que s'il contient des fichiers utiles. Par exemple, le DNS
n'a pas de serveur commun a installer.

```text
infrastructure/
  ingress/
    base/                 valeurs Helm communes + application whoami
    local/                cluster k3d + Ingress avec 127.0.0.1
    aws/                  Ingress avec l'IP publique de kube-1
  dns/
    aws/                  route temporaire app vers whoami
  cert-manager/
    base/                 valeurs Helm communes
    local/                certificat auto-signe + resultats du test
    aws/
      issuers/            Let's Encrypt staging et production
      staging/            exemple whoami avec certificat staging
      production/         variante Kustomize production du meme exemple
  auth/keycloak/
    base/                 Keycloak, PostgreSQL, realm et regles reseau
    local/                hostname local, stockage k3d et certificat auto-signe
    aws/                  base + Ingress HTTPS public
```

Le nom du dossier ne choisit pas le cluster. Le kubeconfig et le contexte kubectl
determinent la cible. Ne pas appliquer recursivement tout `infrastructure/` :
cela melangerait les environnements et les deux variantes ACME.

## Valeurs a transmettre a P1

| Composant | Fichiers a utiliser |
| --- | --- |
| Traefik | `infrastructure/ingress/base/values.yaml`, chart officiel 42.1.3 |
| cert-manager | `infrastructure/cert-manager/base/values.yaml`, chart officiel v1.21.3 |
| Issuers AWS | `infrastructure/cert-manager/aws/issuers/` |
| Keycloak AWS | `kubectl apply -k infrastructure/auth/keycloak/aws` (stockage et Secrets prealables) |

Les anciennes valeurs `ingress/values.yaml` et `cert-manager/values.yaml` sont
maintenant dans leurs sous-dossiers `base/`. Les commandes des guides ont ete
mises a jour. Aucun parametre de deploiement n'est change par ce rangement.

Guides : [Ingress](ingress/DEPLOIEMENT.md), [local k3d](ingress/local/README.md),
[DNS](dns/README.md), [cert-manager](cert-manager/README.md),
[Keycloak](auth/keycloak/README.md).
