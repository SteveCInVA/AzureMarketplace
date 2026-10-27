# Azure Marketplace Solution Template

Sample solution template for publishing as an Azure Application offer (private plan) and deploying from Private Microsoft Marketplace.

## Resources

The root template composes one module per new resource under `src/modules/`, alongside the existing storage account. All resources share the selected location and tags. Additional resources can be added as modules without changing the existing resource implementations.

| Resource | Initial configuration |
|---|---|
| Storage account | Existing StorageV2 configuration, HTTPS and TLS 1.2 required |
| Azure Container Registry | Basic by default; Standard and Premium available; admin credentials disabled |
| PostgreSQL Flexible Server | PostgreSQL 16, Burstable Standard_B1ms, 32 GiB storage, seven-day backups, no HA |
| Key Vault | Standard tier, Azure RBAC, soft delete and purge protection with 90-day retention |
| Azure Kubernetes Service | AKS Automatic, Standard tier, system-assigned identity, public API, Microsoft Entra authentication and Azure RBAC, local accounts disabled, OIDC and Workload Identity enabled |

The `solutionPrefix` parameter accepts 3-10 lowercase letters or numbers, starting with a letter. Deterministic suffixes based on the resource group ID are appended to resource names. Outputs expose resource IDs and service endpoints, never credentials.

These are starter settings, not a production sizing or availability recommendation. PostgreSQL SKU availability, AKS Automatic regional availability, and compute quota must be checked in the target region before deployment.

### Access and credentials

- Supply the required `postgresqlAdministratorPassword` securely at deployment time. It has no default and is a secure parameter in both the root template and PostgreSQL module. Do not commit it to the test parameter file.
- Marketplace collects and confirms the password using a [PasswordBox](https://learn.microsoft.com/en-us/azure/azure-resource-manager/managed-applications/microsoft-common-passwordbox). The UI requires 12-128 characters with uppercase, lowercase, numbers, and symbols; PostgreSQL also rejects passwords containing the administrator login.
- Public endpoints are enabled. PostgreSQL has no firewall rules, so client connections are denied until explicit rules or private connectivity are configured. No blanket Azure-services firewall exception is created.
- AKS receives the `AcrPull` role on the solution registry through its kubelet managed identity. The deploying identity must have `Microsoft.Authorization/roleAssignments/write` permission at that scope in addition to resource creation permissions. Other application identities, private endpoints, and vault secrets are not provisioned; assign application roles separately. The PostgreSQL password is not automatically stored in Key Vault.
- Key Vault purge protection cannot be disabled once enabled. Deleted vaults remain protected for 90 days; recover an existing soft-deleted vault before redeploying with the same name.

### AKS configuration and access

- The cluster follows the [AKS Automatic managed-network quickstart](https://learn.microsoft.com/azure/aks/automatic/quick-automatic-managed-network). Automatic manages node provisioning, networking defaults, and upgrades rather than exposing a fixed node count or VM size. This adds ongoing cluster and compute costs.
- AKS creates its managed networking and node resources in a separate node resource group. The Kubernetes API is public, as selected for this solution, and no authorized-IP restrictions are applied. Private connectivity or API restrictions require explicit follow-up configuration.
- Microsoft Entra authentication and Azure RBAC are enabled; local accounts are disabled. Resource deployment alone does not grant Kubernetes data-plane access. Assign administrators the `Azure Kubernetes Service RBAC Cluster Admin` role scoped to the `aksClusterId` output, and grant `Azure Kubernetes Service Cluster User Role` to users who need to retrieve user credentials. Use Azure CLI and kubelogin to connect with Entra authentication.
- Outputs include `aksClusterId`, `aksClusterName`, and `aksClusterFqdn`, not kubeconfig or credentials. Workload Identity is enabled, but application-specific federated identities and permissions still need to be configured.
- Before deployment, register `Microsoft.ContainerService` and `Microsoft.PolicyInsights` and confirm the selected region supports AKS Automatic. No sample workloads are deployed.

## Layout

| Folder | Purpose |
|---|---|
| `src/` | Bicep source you edit (`mainTemplate.bicep`, optional `modules/`) |
| `package/` | Contents become the zip ROOT: `mainTemplate.json` (generated) + `createUiDefinition.json` |
| `tests/` | Parameter files for sandbox deployments (never packaged) |
| `scripts/` | `build.ps1` (build, arm-ttk, zip) and `deploy-test.ps1` |
| `dist/` | Versioned zips for Partner Center upload (git-ignored) |
| `docs/` | Notes, screenshots, decisions |

## Prerequisites

- Azure CLI with Bicep (`az bicep install`)
- PowerShell 7 (`pwsh`)
- ARM Template Test Toolkit: clone https://github.com/Azure/arm-ttk and set `ARM_TTK_PATH` to the `arm-ttk/arm-ttk` folder
    - Perminant solution:  ```[Environment]::SetEnvironmentVariable("ARM_TTK_PATH", "C:\src\arm-ttk\arm-ttk", "User")```
    > Be sure to update the path from the example "C:\src\arm-ttk\arm-ttk" to the path the repo was cloned to

## Workflow

1. Edit `src/mainTemplate.bicep`.
2. Test deploy: `./scripts/deploy-test.ps1 -ResourceGroup rg-mkt-test -Location eastus`. Azure CLI prompts for the missing secure PostgreSQL password during both what-if and deployment; enter it directly in the terminal.
3. Edit `package/createUiDefinition.json`; preview it in the Create UI Definition Sandbox (Azure portal).
4. Build, test and package: `./scripts/build.ps1 -Version 0.0.1`
5. Upload `dist/app-v0.0.1.zip` in Partner Center (plan > Technical configuration).

In VS Code, Ctrl+Shift+B runs step 4. Other tasks are under Terminal > Run Task.

## Notes

- `package/mainTemplate.json` is generated. Do not edit it by hand.
- `package/createUiDefinition.json` is a starter matched to the template parameters; refine it in Step 3.
- Bump the version for every upload and keep each zip for rollback.
