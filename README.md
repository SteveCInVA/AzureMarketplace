# Azure Marketplace Solution Template

Sample solution template for publishing as an Azure Application offer (private plan) and deploying from Private Microsoft Marketplace.

## Resources

The root template composes one Bicep module per service and provisions AKS hosting infrastructure without an application image or Kubernetes workload.

| Resource | Initial configuration |
|---|---|
| AKS | AKS Automatic in Azure public cloud; AKS Standard fallback in Azure Government |
| Azure Container Registry | Basic by default; Standard and Premium available; admin credentials disabled |
| PostgreSQL Flexible Server | PostgreSQL 16, Burstable Standard_B1ms, 32 GiB storage, seven-day backups, no HA; UTF8 `deeplynx` database and `vector` extension allowlisted |
| Key Vault | Standard tier, Azure RBAC, soft delete and purge protection with 90-day retention |
| Storage account | StorageV2, HTTPS and TLS 1.2 required |
| Observability | Container Insights and control-plane logs by default; None or Full (Managed Prometheus + Managed Grafana) selectable |

All resources share the selected location and tags. AKS uses a Standard SLA tier, Microsoft Entra integration, Azure RBAC, OIDC, Workload Identity, disabled local accounts, Azure Policy, and managed-identity ACR pulls.

The `solutionPrefix` parameter accepts 3-10 lowercase letters or numbers, starting with a letter. Deterministic suffixes based on the resource group ID are appended to resource names. Outputs expose resource IDs and endpoints, never credentials.

These are starter settings, not a workload sizing or regional availability guarantee. Confirm AKS, VM, Managed Grafana, managed Prometheus, and supporting-service availability and quota before deployment.

## AKS selection

The template selects the AKS implementation from the active Azure cloud:

| Cloud | AKS implementation | Capacity |
|---|---|---|
| Azure public cloud | AKS Automatic | Node auto-provisioning; buyers do not select VM sizes or node counts |
| Azure Government | AKS Standard | Buyer-selectable system/user VM sizes and autoscaling bounds |

The Government fallback uses:

- Separate tainted system and untainted user node pools.
- Azure CNI Overlay with Cilium.
- Azure Linux nodes and ephemeral OS disks where supported.
- Stable control-plane upgrades and SecurityPatch node OS upgrades.
- One initial node per pool by default and a maximum of three.
- Application Routing enabled for Gateway API-ready ingress infrastructure.

The Application Routing add-on prepares ingress infrastructure, but the template does not create a Kubernetes `Gateway`, `HTTPRoute`, `Service`, certificate, custom domain, or application deployment.

## Access and credentials

- Supply the required `postgresqlAdministratorPassword` securely at deployment time. It has no default and is a secure parameter in both the root template and PostgreSQL module. Do not commit it to a test parameter file.
- Marketplace collects and confirms the password using a PasswordBox.
- Public endpoints are enabled by default for supporting services. In public mode, PostgreSQL has no firewall rules and client connections are denied until explicit rules or private connectivity are configured.
- The AKS kubelet identity receives `AcrPull` on the solution registry. Image pulls use managed identity rather than registry credentials.
- Creating the AKS identity, Network Contributor, `AcrPull`, and Grafana monitoring role assignments requires role-assignment permissions in addition to resource creation permissions.
- Storage and Key Vault application permissions, database access, Workload Identity federated credentials, workload service accounts, and vault secrets are not provisioned. Configure them separately.
- Key Vault purge protection cannot be disabled once enabled.

## PostgreSQL database and vector extension

The PostgreSQL module creates a `deeplynx` database with UTF8 encoding and `en_US.utf8` collation. It also allowlists the `vector` extension.

Allowlisting does not activate the extension. After deployment, from an authorized client with network and DNS access, run:

```powershell
psql "host=<postgresqlServerFqdn> dbname=deeplynx user=<postgresqlAdministratorLogin> sslmode=verify-full" -W -f ./scripts/initialize-postgresql.sql
```

Do not put the database password in commands or source control. The script is idempotent and fails if it is run against another database.

The Marketplace deployment creates the database and extension allowlist only. It does not run the database-level `CREATE EXTENSION`.

## Optional private networking

Private networking is intended for fresh deployments and defaults to disabled.

| Mode | Network behavior |
|---|---|
| Public | No solution VNet or Private Link resources; AKS uses its public API server; ACR, Storage, PostgreSQL, and Key Vault retain selected public access settings |
| Private | Custom VNet, private AKS API server, private endpoints for Blob, ACR, PostgreSQL, and Key Vault, and private DNS links |

Private mode supports Azure public cloud and Azure Government. The new VNet must use a canonical, aligned RFC1918 IPv4 range from `/8` through `/15` (at least 131,072 addresses). The default is `10.0.0.0/15`. Ranges must remain wholly within RFC1918 space; `192.168.0.0/16` is too small.

| Subnet | Default range | Purpose |
|---|---|---|
| `aks-api-server` | `10.0.0.0/24` | AKS private API-server VNet integration |
| `aks-system-nodes` | `10.0.1.0/24` | AKS Automatic managed system nodes |
| `aks-user-nodes` | `10.0.2.0/24` | AKS Automatic user nodes; also used by AKS Standard private node pools |
| `private-endpoints` | `10.0.3.0/24` | Blob, ACR, PostgreSQL, and Key Vault private endpoints |

Private mode also creates:

- A user-assigned AKS cluster identity, with the API server and both node pools explicitly attached to the custom VNet. Public mode retains a system-assigned identity.
- Network Contributor access at the custom VNet scope.
- Four private endpoints and four cloud-specific private DNS zones.
- Premium ACR regardless of the selected public-mode ACR tier.

The template does not create VPN, ExpressRoute, peering, private DNS resolvers, private runners, jump hosts, NSGs, user-defined routes, firewalls, or managed NAT egress. Cluster administrators and image, application, or database deployment clients must provide their own private connectivity and DNS.

CIDR and cloud validation occurs locally and in the ARM template. Local validation cannot detect overlap with a customer's connected networks. ARM deployments are incremental, and a failed validation does not automatically roll back independently created resources.

If AKS reports `Managed cluster 'Automatic' SKU should use SAMI when using managed vnet`, it is treating the network as AKS-managed. SAMI means system-assigned managed identity. For private/custom networking, keep the user-assigned identity and verify that `apiServerAccessProfile` enables VNet integration with the API-server subnet and that each `agentPoolProfiles` entry supplies `vnetSubnetID`. The stable `2025-10-01` API does not support `hostedSystemProfile`; it cannot replace these node subnet attachments.

## Observability

Marketplace buyers can select:

| Tier | Resources |
|---|---|
| `None` | No managed monitoring workspaces or control-plane diagnostic settings |
| `Logs` | Log Analytics, Container Insights, and AKS control-plane diagnostic settings |
| `Full` | Logs plus an Azure Monitor workspace, managed Prometheus association, and Managed Grafana |

Full mode grants the Grafana identity Monitoring Data Reader at the Azure Monitor workspace scope and links the workspace through `grafanaIntegrations`.

Observability resources increase cost. Managed Grafana and managed Prometheus regional/cloud availability must be confirmed before deployment.

## Deploying the application later

The ACR starts empty. The template deploys no image, workload, Service, Gateway, or HTTPRoute, so no working application endpoint is expected.

A later application deployment should:

1. Build and push the real image with an identity authorized for ACR push.
2. Configure workload manifests and service accounts with the required managed identities.
3. Configure Storage, Key Vault, and database authorization.
4. Create a Gateway or HTTPRoute only after application ports, hostname, TLS requirements, and routing behavior are known.
5. Deploy to a staging namespace or environment and validate it before production rollout.
6. Configure disruption budgets, readiness/liveness probes, resource requests/limits, topology constraints, and workload-level autoscaling.

The AKS template is not an existing-resource migration mechanism. It does not modify or delete previously deployed App Service resources or clusters.

## Layout

| Folder | Purpose |
|---|---|
| `src/` | Bicep source (`mainTemplate.bicep` and service modules) |
| `package/` | Marketplace ZIP root: generated `mainTemplate.json` plus `createUiDefinition.json` |
| `tests/` | Offline package contracts and networking/UI snapshots |
| `scripts/` | Build, validation, and separately authorized deployment helpers |
| `dist/` | Versioned ZIPs for Partner Center upload |
| `docs/` | Approved plans and implementation notes |

## Prerequisites

- Azure CLI with Bicep.
- PowerShell 7.
- Node.js for Marketplace UI expression tests.
- A Bicep CLI with the offline `snapshot` command.
- ARM Template Test Toolkit for the full package workflow.

## Workflow

1. Edit Bicep under `src/`.
2. Build: `az bicep build --file ./src/mainTemplate.bicep --outfile ./package/mainTemplate.json`.
3. Run offline validation: `pwsh -NoProfile -File ./tests/validate-package.ps1`.
4. Build and package: `./scripts/build.ps1 -Version <version>`.
5. Preview `package/createUiDefinition.json` in the Create UI Definition Sandbox.
6. Upload the ZIP from `dist/` to Partner Center.

Run `pwsh -NoProfile -File .\tests\validate-aks-networking.ps1` for focused offline AKS Automatic public/private networking regression checks.

No Azure what-if or deployment should be run without separate authorization. For an authorized deployment, `scripts/deploy-test.ps1` accepts a test parameter file and validates private CIDRs before contacting Azure.

## Notes

- `package/mainTemplate.json` is generated; do not edit it by hand.
- Bump the package version for every Partner Center upload.
- Preserve each ZIP for rollback.
- A local build does not prove regional availability, quota, managed Grafana availability, private DNS connectivity, or runtime behavior.
