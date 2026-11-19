# Replace Azure App Service with Azure Kubernetes Service

Date: 2026-11-17

Status: Locally implemented and validated on 2026-11-17. Azure deployment, what-if, migration, and changes to existing resources remain unauthorized.

## Confirmed Requirements

- AKS Automatic in supported Azure public-cloud regions.
- AKS Standard fallback for Azure Government because AKS Automatic's published region list does not include Government regions.
- Deploy hosting infrastructure only; do not deploy an image, workload, or Kubernetes manifests.
- Keep Azure Container Registry, Storage, PostgreSQL Flexible Server, and Key Vault.
- Support buyer-selectable public and private networking.
- Enable the Application Routing add-on with Kubernetes Gateway API.
- Use a small-workload baseline with automatic capacity in AKS Automatic.
- Allow buyers to select an observability tier.
- Use production-safe defaults with optional cost-focused settings.
- Change future Marketplace deployments only. Do not migrate, modify, or delete existing App Service or AKS resources.

The implemented AKS Standard profile explicitly installs Managed Gateway API and enables the `approuting-istio` Gateway API implementation. AKS Automatic relies on its current production default for new clusters.

## Proposed Implementation

### 1. Replace App Service hosting

1. Remove the App Service plan, production web app, staging slot, publishing policies, App Service autoscale resources, and associated private endpoints.
2. Restore an AKS module based on the earlier AKS Automatic implementation, updated to the current supported Bicep and Azure resource API versions.
3. Preserve ACR, Storage, PostgreSQL Flexible Server, and Key Vault modules and their existing functionality.
4. Retain Microsoft Entra integration, Azure RBAC, disabled local accounts, OIDC issuer, Workload Identity, and kubelet `AcrPull` access to ACR.
5. Replace App Service outputs with AKS cluster ID, name, FQDN, identity information, and applicable networking and observability outputs.

Primary touchpoint:

- `src/mainTemplate.bicep`
- `src/modules/aksAutomatic.bicep`
- `src/modules/aksStandard.bicep`

### 2. Add cloud-aware cluster configuration

Azure public cloud:

- AKS Automatic.
- Standard tier.
- Node auto-provisioning-managed capacity.
- Managed system node pools.
- Linux/Azure Linux workload nodes.
- No arbitrary VM-size or node-pool controls in the Marketplace UI.
- Capacity profile based on workload expectations rather than direct VM selection.

Azure Government:

- AKS Standard.
- Dedicated system and user node pools.
- Cluster autoscaling with production-safe minimum and maximum defaults.
- Buyer-selectable regional VM sizes and node-count bounds.
- CNI Overlay with Cilium where supported.
- Microsoft Entra RBAC, disabled local accounts, OIDC issuer, Workload Identity, and managed-identity ACR access.

The root template should select the cluster implementation from `environment().name`. Buyers should not need to choose AKS Automatic versus Standard based on cloud.

If a required AKS Standard feature is unavailable in a selected Government region, the deployment should fail validation with a clear regional-availability message rather than silently weakening the configuration.

### 3. Redesign networking for AKS

The current networking module is explicitly App Service-oriented. Replace its delegated `Microsoft.Web/serverFarms` subnet and App Service private endpoints.

Public mode:

- Public AKS API server.
- Public-facing Gateway API load balancer.
- Managed or custom AKS networking as required by the selected cluster implementation.
- Existing backing-service public-access behavior, with no implied application or data-plane authorization.

Private mode:

- Custom VNet with CNI Overlay.
- Dedicated AKS node subnet.
- Dedicated API-server subnet for private AKS.
- Private endpoint subnet.
- Private AKS API server.
- Private endpoints for ACR, PostgreSQL, Key Vault, and Storage.
- Private or internal application ingress path.
- Cloud-specific private DNS for Azure public and Azure Government.
- Network Contributor role for the AKS managed identity.
- User-assigned managed identity where required for private-cluster VNet ownership and custom DNS integration.

Reassess the VNet size and subnet allocation. The App Service-era `/23` minimum may not provide sufficient room for AKS node, pod, service, API-server, and private-endpoint growth.

Document that private mode requires VPN, ExpressRoute, peering, private runners, jump hosts, or equivalent customer-provided connectivity. These components remain outside the Marketplace template.

Primary touchpoints:

- `src/modules/privateNetworking.bicep`
- `src/modules/privateEndpoints.bicep`

### 4. Configure Gateway API infrastructure

- Enable Application Routing with Kubernetes Gateway API.
- Do not create a `Gateway`, `HTTPRoute`, listener certificate, custom domain, or workload `Service` until application hostname and port requirements are known.
- Document that the cluster is prepared for Gateway API but no application endpoint exists after infrastructure deployment.
- Keep TLS certificate, DNS-zone, and custom-domain automation outside this implementation round.

### 5. Replace Marketplace hosting controls

Remove:

- App Service plan SKU selection.
- CPU autoscale enablement.
- Minimum and maximum App Service instance counts.
- App Service-specific deployment-slot messaging.

Add:

- Public/private networking selection.
- Environment profile:
  - Production-safe.
  - Development/cost-focused.
- No fixed VM or node-count controls for AKS Automatic.
- Government/AKS Standard capacity controls:
  - System node VM size.
  - User node VM size.
  - Minimum and maximum node counts.
- Observability tier:
  - AKS diagnostics only.
  - Container Insights.
  - Container Insights plus managed Prometheus and Managed Grafana.
- Existing registry, PostgreSQL, Storage, and private-CIDR controls.

Do not expose direct VM sizes for AKS Automatic. This keeps the Marketplace controls aligned with supported AKS Automatic behavior while retaining meaningful capacity control for the AKS Standard Government path.

Primary touchpoint:

- `package/createUiDefinition.json`

### 6. Add optional observability resources

Based on the selected observability tier, provision:

- Log Analytics workspace.
- Container Insights for AKS.
- Azure Monitor managed Prometheus workspace.
- Managed Grafana where supported in the selected cloud and region.
- AKS control-plane diagnostic settings.

Validate cloud and regional availability before exposing the complete observability tier. The solution must fail clearly or adapt the available controls rather than deploy only part of a selected tier.

### 7. Update tests and package validation

Replace the App Service contract assertions in `tests/validate-package.ps1` with checks for:

- Exactly one AKS managed cluster.
- AKS Automatic selection for supported public-cloud deployments.
- AKS Standard fallback for Government deployments.
- Microsoft Entra integration and Azure RBAC.
- Disabled local accounts.
- OIDC issuer and Workload Identity.
- Kubelet-managed identity `AcrPull` role assignment.
- Correct public/private API-server configuration.
- CNI Overlay and Cilium configuration where applicable.
- Application Routing/Gateway API enablement.
- Expected optional observability resources.
- No container image, workload, service, or application route in the template.
- Cloud-specific DNS zone configuration.
- No App Service resources or outputs.
- UI outputs matching root Bicep parameters and defaults.

Update:

- `tests/mainTemplate.parameters.json`
- `tests/privateNetworking.parameters.json`
- Networking expression and ARM snapshot tests.
- UI expression tests.

Required local validation:

1. Compile the AKS module and root Bicep template.
2. Inspect the generated ARM template for both commercial and Government paths.
3. Validate public and private parameter scenarios.
4. Verify Create UI Definition outputs and expressions.
5. Run the networking and package contract tests.
6. Run ARM-TTK and ZIP-content validation.
7. Preview the UI in the Create UI Definition Sandbox.

Do not run `scripts/deploy-test.ps1`, Azure what-if, quota checks, or Azure deployments without separate authorization.

## Day-0 Decisions

These must be finalized before implementation:

1. Public or private AKS API server for each networking mode.
2. Managed versus custom VNet behavior in public mode.
3. VNet and subnet sizes for node, pod, service, API-server, and private-endpoint space.
4. Egress model:
   - Managed load-balancer outbound by default.
   - NAT Gateway or user-defined routing for stricter customer requirements.
5. Ingress exposure:
   - Public Gateway API ingress in public mode.
   - Internal/private ingress in private mode.
6. Exact AKS Standard node-pool sizes and autoscaling bounds for Government.
7. Cloud/region support matrix for Managed Grafana and managed Prometheus.

## Recommended Defaults

- AKS Automatic in supported public-cloud regions.
- AKS Standard in Azure Government.
- Standard cluster tier for production reliability.
- CNI Overlay with Cilium.
- Entra Azure RBAC with local accounts disabled.
- Workload Identity and OIDC.
- ACR access through managed identity and least-privilege `AcrPull`.
- Automatic node capacity rather than fixed VM sizes in AKS Automatic.
- Public and private networking selected at deployment time.
- Application Routing with Gateway API.
- Buyer-selectable observability.
- Managed upgrades and maintenance windows enabled where supported.
- No Spot capacity by default for the production-safe profile.

## Boundaries and Operational Notes

- AKS Automatic and AKS Standard cannot be represented as one identical Marketplace configuration.
- Direct VM selection is not a supported substitute for AKS Automatic node auto-provisioning.
- Changing API-server privacy or core AKS networking is a Day-0 choice and is not treated as a safe incremental migration.
- Private AKS administration requires customer-provided network connectivity and DNS.
- ACR starts empty; a successful infrastructure deployment does not produce a working application endpoint.
- Application permissions for Storage, Key Vault, PostgreSQL, and other data services remain separate follow-up work.
- Registry role assignments require the deployment identity to have `Microsoft.Authorization/roleAssignments/write`.
- PostgreSQL database initialization and pgvector activation remain separate operations.
- This plan does not guarantee zero downtime or migrate an existing application.

## Implementation Prerequisites

- Confirm AKS Automatic availability in each Marketplace-supported public-cloud region.
- Confirm AKS Standard and required add-on availability in each Marketplace-supported Government region.
- Confirm regional quota for required system and user node VM sizes.
- Confirm Managed Grafana and managed Prometheus availability by cloud and region.
- Confirm the final supported AKS managed-cluster API version and Bicep schema.
- Confirm Application Routing/Gateway API ARM representation for the selected API version.
- Confirm private DNS suffixes and private endpoint group IDs for both clouds.
- Recheck Create UI Definition Sandbox support for all conditional controls and expressions.

## Validation and Approval Gates

Implementation approval is required before editing template files.

Separate authorization is required before:

- Running an Azure deployment or ARM what-if.
- Performing quota or regional resource checks against a subscription.
- Changing or deleting Azure resources.
- Publishing a Marketplace package.
- Deploying or testing a workload.

Local compilation, offline contract tests, and package validation may proceed once implementation is authorized.

## References

- [AKS Automatic overview](https://learn.microsoft.com/azure/aks/intro-aks-automatic)
- [Create an AKS Automatic cluster](https://learn.microsoft.com/azure/aks/automatic/quick-automatic-managed-network)
- [Create an AKS Automatic cluster in a custom VNet](https://learn.microsoft.com/azure/aks/automatic/quick-automatic-custom-network)
- [Create a private AKS Automatic cluster in a custom VNet](https://learn.microsoft.com/azure/aks/automatic/quick-automatic-private-custom-network)
- [AKS node auto-provisioning](https://learn.microsoft.com/azure/aks/node-auto-provisioning)
- [Configure NAP node pools](https://learn.microsoft.com/azure/aks/node-auto-provisioning-node-pools)
- [AKS Application Routing Gateway API](https://learn.microsoft.com/azure/aks/app-routing-gateway-api)
- [Private AKS clusters](https://learn.microsoft.com/azure/aks/private-clusters)
- [Workload Identity](https://learn.microsoft.com/azure/aks/workload-identity-overview)
