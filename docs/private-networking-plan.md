# Optional Private Networking (Superseded App Service design)

Date: 2026-11-11

Status: Superseded on 2026-11-17 by the AKS migration implementation.

This document records the prior App Service-oriented private networking design and remains as project history. Do not use its App Service subnet, private endpoint, CIDR, or validation details for current implementation.

Current architecture and constraints are documented in:

- [AKS migration plan](./aks-migration-plan.md)
- [README](../README.md)
- [src/modules/privateNetworking.bicep](../src/modules/privateNetworking.bicep)

The current AKS private network uses a `/8` through `/15` RFC1918 VNet, defaulting to `10.0.0.0/15`, with four `/24` subnets: a delegated AKS API-server subnet, separate system and user node subnets, and a private-endpoint subnet.

## Historical App Service design

The remainder of this document is retained unchanged as historical context for the implemented App Service round.

Status at the time: Implemented locally following user authorization on 2026-11-16; validation status is recorded below. Feature choices below were confirmed by the user.
Azure deployment, what-if, runtime testing, and existing-resource migration still require separate authorization.

## Implementation Status

- Added conditional networking and endpoint modules, private-only service configuration, Premium ACR enforcement, production/staging integration and image-pull routing, Marketplace controls, semantic CIDR validation, and networking outputs.
- Private DNS supports Azure public cloud and Azure Government using an explicit service-zone mapping and environment metadata for Storage. Other clouds are rejected.
- CIDR checks run in Marketplace and before Azure operations in the deployment helper. Direct-template checks use CIDR functions and constrained nested-deployment parameters. ARM is not atomic; independently created resources can remain after a nested validation failure. Public mode does not evaluate unused CIDR functions.
- Local tests evaluate the compiled ARM template with Bicep offline snapshots and mocked cloud metadata, plus the actual Marketplace expressions. They cover public/private modes, `/23` derivation, invalid ranges, unsupported clouds, service access, all endpoint associations, and private image-pull routing.
- The test App Service SKU was aligned to the existing `P0V3` template/UI default at the user's request.
- Bicep compilation, package contracts, offline resource snapshots (including invalid-input rejection), and Marketplace expression tests pass. ARM-TTK passes all checks except the pre-existing App Service API-recency failure (`2024-04-01` plan and `2024-11-01` app/slot/publishing policies). The standard build regenerates the ARM template but correctly stops before creating a zip because of that failure. No tests were skipped to package a release.
- Sandbox Preview initially failed during portal conversion because CIDR validation indexed function results with `[...]`. Replacing those accesses with `first(skip(...))` restores Preview; the corrected complete definition was verified in the portal, and local regression checks reject the unsupported syntax.
- CIDR validation now uses Create UI Definition's inclusive `range(8, 23)` and `range(0, 255)`, rather than ARM's start/count semantics. Portal control tests confirm that the default `/22`, `/23`, `/16`, `/8`, and another RFC1918 `/23` are accepted; `/24`, misaligned input, invalid IPv4, public space, and `/7` are rejected. Local tests cover every supported prefix from `/8` through `/23`.
- Full wizard/output validation, actual endpoint approval and DNS records (including SCM and ACR regional data), private connectivity, image pulls, startup/scale-out, slot swaps, and repeat deployments remain unverified. No deployment or what-if was run.

## Confirmed Requirements

- Add optional private networking to the existing Marketplace solution.
- Expose a checkbox, defaulting to unchecked, to preserve the current public-mode behavior.
- Collect a VNet IPv4 CIDR, defaulting to `10.0.0.0/22`.
- Derive two `/24` subnets from the selected CIDR; validate size and alignment and warn about overlap with connected networks.
- In private mode, disable public network access to Storage, ACR, PostgreSQL, Key Vault, production App Service, and staging.
- Provide private endpoints and private DNS for those services. Storage connectivity covers Blob only.
- Automatically use Premium ACR in private mode, with an explicit buyer-facing cost notice.
- Plan changes to templates for future deployments; do not assume any live resources exist or migrate them.

## Proposed Architecture

### VNet and exactly two subnets

| Resource | Default address range | Configuration |
|---|---|---|
| Solution VNet | `10.0.0.0/22` | Selected deployment region; Azure-provided DNS |
| `app-integration` | `10.0.0.0/24` | Delegated to `Microsoft.Web/serverFarms`; outbound integration for production and staging |
| `private-endpoints` | `10.0.1.0/24` | Non-delegated; hosts all solution private endpoints |

Use `cidrSubnet(vnetAddressPrefix, 24, 0)` and `cidrSubnet(vnetAddressPrefix, 24, 1)` rather than string manipulation. Leave the remaining default address space unallocated.

The integration subnet is deliberately larger than the minimum to allow scaling and platform maintenance headroom. It cannot also host private endpoints. Do not add a PostgreSQL-delegated subnet: use PostgreSQL Private Link rather than PostgreSQL VNet-injected networking.

Use Azure-provided DNS with private DNS zone links. DNS links disable automatic VM registration. Private endpoint DNS zone groups manage service records; do not hard-code endpoint IPs or manually maintain duplicate A records.

For this first version, leave private endpoint network policies explicitly disabled and do not add NSGs, UDRs, NAT gateways, or firewalls. This provides private service access, not subnet microsegmentation or controlled internet egress.

### Private endpoints and DNS

Create six private endpoints and five shared private DNS zones:

| Target | Private Link group ID | Private DNS zone in Azure public cloud |
|---|---|---|
| Storage Blob | `blob` | `privatelink.blob.core.windows.net` |
| ACR | `registry` | `privatelink.azurecr.io` |
| PostgreSQL Flexible Server | `postgresqlServer` | `privatelink.postgres.database.azure.com` |
| Key Vault | `vault` | `privatelink.vaultcore.azure.net` |
| Production app | `sites` | `privatelink.azurewebsites.net` |
| Staging slot | `sites-staging` | `privatelink.azurewebsites.net` |

Both App Service endpoint connections target the parent web app resource ID; the group ID selects production or staging. They must not share one private endpoint.

Validate that DNS zone groups produce records for both app and SCM hostnames for production and staging. ACR also requires its regional data-endpoint records, not just its login-server record. ACR can consume multiple subnet IPs per private endpoint.

The table lists public-cloud zones. During implementation, resolve cloud-specific suffixes using supported environment metadata or an explicit supported-cloud mapping; validate the PostgreSQL zone independently from its VNet-integration DNS conventions. Reject unsupported clouds explicitly rather than deploying public-cloud DNS into them.

## Parameters and Marketplace UI

Add these parameters to the root template:

| Parameter | Type | Default | Meaning |
|---|---|---|---|
| `enablePrivateNetworking` | `bool` | `false` | Enables the network, endpoints, private DNS, and private-only service configuration |
| `vnetAddressPrefix` | `string` | `10.0.0.0/22` | Address space for the new solution VNet; only used in private mode |

Add a Networking Settings step to [createUiDefinition.json](../package/createUiDefinition.json):

1. Checkbox labeled "Enable private networking".
2. CIDR textbox visible and required when the checkbox is selected.
3. Prominent notice that all application and backing-service endpoints become private, ACR uses Premium, and private endpoints/DNS incur additional charges.
4. Explain that users, image-push/deployment agents, and database initialization clients need private connectivity and DNS.
5. Warn that the address space must not overlap networks the buyer intends to peer or connect.
6. Map both UI outputs to the root parameters. When disabled, emit the valid default CIDR instead of a hidden empty textbox value.

Proposed CIDR validation:

- Require a canonical, network-aligned IPv4 CIDR wholly contained in RFC1918 address space.
- Accept prefix lengths `/8` through `/23`, subject to RFC1918 containment, so two `/24` subnets fit.
- Reject malformed addresses, host bits, public ranges, and insufficient address space with actionable messages.
- Validate CIDR semantics, not just a permissive regex. Use supported UI expressions plus deployment-entry-point validation and template constraints where available.
- Only evaluate subnet derivation when private networking is enabled. An unused private-mode field must not break public-mode deployments.
- Validate the derived subnets are distinct and contained in the VNet. Do not claim to detect overlap with arbitrary live/customer networks from local template validation.
- If native template/UI validation cannot enforce a requirement, identify that limitation before approval rather than implying universal validation coverage.

Keep the existing registry SKU choice for public mode. In private mode, display that Premium is mandatory, hide or disable the inapplicable selector, and emit Premium. Also derive the effective SKU in Bicep so direct template callers get the same behavior; do not rely solely on UI logic.

## Module Structure and Deployment Dependencies

Add [privateNetworking.bicep](../src/modules/privateNetworking.bicep) to own:

- VNet and both subnets, with one consistent owner for subnet declarations.
- Five private DNS zones and their VNet links.
- Outputs for VNet ID, subnet IDs, and DNS zone IDs.

Add [privateEndpoints.bicep](../src/modules/privateEndpoints.bicep) to own:

- The six private endpoints and their DNS zone groups.
- A typed list of endpoint targets containing stable names, target resource IDs, group IDs, and DNS zone IDs.
- Outputs for endpoint IDs.

The second module is a small companion to the requested networking module, not an additional network feature. It avoids this cycle: the app needs the integration subnet, but its private endpoint needs the app.

Deployment order:

1. Conditionally deploy networking, independently of service resource IDs.
2. Deploy service modules. App Service consumes the integration subnet ID in private mode.
3. Conditionally deploy endpoints using service IDs and networking outputs.

Use module output references for dependencies and safe conditional access when networking is disabled. Preserve existing service names, identities, RBAC assignments, outputs, and application-free provisioning behavior.

## Changes to Existing Modules

| File | Planned change |
|---|---|
| [mainTemplate.bicep](../src/mainTemplate.bicep) | Add parameters, conditional modules, effective ACR SKU, private-mode service inputs, and networking outputs |
| [appService.bicep](../src/modules/appService.bicep) | Remove the hard-coded region; integrate production and staging into the delegated subnet; disable public access in private mode; enable image pulls over VNet |
| [containerRegistry.bicep](../src/modules/containerRegistry.bicep) | Accept private-mode configuration; use effective Premium SKU; disable public access without enabling broad network bypasses |
| [postgresql.bicep](../src/modules/postgresql.bicep) | Disable public access in private mode while retaining Private Link-capable networking; keep database, extension allowlist, authentication, and sizing unchanged |
| [keyVault.bicep](../src/modules/keyVault.bicep) | Disable public access in private mode; retain RBAC and recovery protections |
| [storageAccount.bicep](../src/modules/storageAccount.bicep) | Disable public access in private mode; retain existing encryption, TLS, and authorization settings |

App Service and VNet must use the same selected region. Removing the existing `WestUS3` override is therefore a prerequisite, not unrelated cleanup.

Verify the supported App Service API property for private image pulls (`vnetImagePullEnabled` or its current routing equivalent) for both production and staging. Keep managed-identity ACR authentication and both AcrPull assignments.

Route private application destinations through VNet integration and explicitly route image pulls through the VNet. Do not silently enable forced internet routing: internet egress restriction is outside this feature.

Private Link does not grant data permissions. Storage/Key Vault application RBAC, database credentials, and database-level `CREATE EXTENSION` remain separately configured as today. File, Queue, Table, and DFS private endpoints are not included; their public access is blocked when account public network access is disabled.

## Testing and Documentation

Update [validate-package.ps1](../tests/validate-package.ps1) so the current unconditional public-access assertions become mode-aware.

Focused validation cases:

1. Disabled/default mode: no networking resources are deployed; existing public-mode service configuration and chosen registry SKU remain unchanged, except for the required App Service region correction.
2. Enabled mode: exactly one VNet, two subnets, five DNS zones, six private endpoints, VNet links, and endpoint DNS zone groups.
3. Enabled mode: all six service targets have public access disabled; ACR is Premium even when a direct caller supplied Basic.
4. Production and staging both integrate with the correct subnet and enable private image pulls; endpoint target IDs and group IDs distinguish the slots.
5. Default CIDR derives `10.0.0.0/24` and `10.0.1.0/24`; another valid CIDR derives corresponding nonoverlapping ranges. Test the smallest supported `/23`, misaligned input, invalid IPv4, a public block, and a too-small `/24`.
6. Disabled mode tolerates an unused invalid private-networking input without evaluating CIDR functions.
7. Preserve existing secure parameters, database/vector allowlist, identities, registry roles, publishing restrictions, autoscaling, and outputs.
8. UI visibility, defaults, checkbox output type, CIDR output, and Premium disclosure work in the Create UI Definition Sandbox.

Compile the root and new modules, inspect conditional ARM behavior, run package contract checks and ARM-TTK, and regenerate [mainTemplate.json](../package/mainTemplate.json) through the existing build workflow. Add separate private-mode test parameters without credentials. Document any pre-existing validation failures separately.

Update [README.md](../README.md) with the two modes, CIDR/subnet allocation, costs, DNS/connectivity prerequisites, private deployment/image-push workflow, storage scope, and operational limitations.

Local compilation and contract checks cannot prove deployed connectivity. With separate authorization, test public and private deployments in isolated resource groups. Verify endpoint approval, DNS (including SCM and ACR data), in-network authenticated connectivity, blocked public access, private image pull/startup/scale-out, slot swaps, and repeat deployment.

The solution intentionally deploys no image. A successful ARM deployment is not proof of a functioning app or private image pull; runtime tests require an explicitly approved real image and appropriately authorized network-connected clients.

## Rollout and Operational Boundaries

- This feature initially targets fresh deployments. Enabling it on an existing public deployment is a separate migration requiring access-path readiness and an outage-aware cutover plan.
- New private-mode resources are configured private-only from the start; do not deliberately expose them while endpoints are being created.
- A false flag is not an uninstall operation. Incremental deployments do not delete previously created conditional resources.
- Switching private to public may leave endpoints, DNS zones, VNet integration, and Premium-tier dependencies. Do not promise automatic teardown or attempt to downgrade ACR while private endpoints remain.
- VNet CIDR changes after deployment are not treated as safe in-place edits.
- VPN, ExpressRoute, peering, DNS Private Resolver, deployment runners, jump hosts, gateways, existing VNet/DNS reuse, and centralized enterprise DNS are outside this first implementation. Existing customer connectivity can be integrated separately.
- No broad firewall exception, application image, secret, application permission, or unrelated review fix is added.

## Completion Criteria

- Both modes preserve their documented configuration and pass relevant local validations.
- Private mode provisions the complete two-subnet design and all six endpoints with working DNS associations.
- No dependency cycles or invalid conditional module references.
- UI and direct-template paths agree on networking behavior and effective ACR SKU.
- Documentation clearly distinguishes private connectivity from authentication, internet-egress restriction, and migration.
- Runtime/deployment verification remains explicitly unverified until separately authorized and executed.

## References

- [App Service private endpoints, slot group IDs, and SCM DNS](https://learn.microsoft.com/azure/app-service/overview-private-endpoint)
- [App Service VNet integration, subnet sizing, and region requirements](https://learn.microsoft.com/azure/app-service/overview-vnet-integration)
- [App Service private container image pulls](https://learn.microsoft.com/azure/app-service/configure-custom-container#use-an-image-from-a-network-protected-registry)
- [ACR Private Link, Premium requirement, and data-endpoint DNS](https://learn.microsoft.com/azure/container-registry/container-registry-private-endpoints)
- [PostgreSQL Flexible Server Private Link and network-mode requirements](https://learn.microsoft.com/azure/postgresql/network/concepts-networking-private-link)
- [Private endpoint DNS zone values](https://learn.microsoft.com/azure/private-link/private-endpoint-dns)
- [Bicep CIDR functions](https://learn.microsoft.com/azure/azure-resource-manager/bicep/bicep-functions-cidr)
