# Azure Marketplace Solution Template

Sample solution template for publishing as an Azure Application offer (private plan) and deploying from Private Microsoft Marketplace.

## Resources

The root template composes one module per new resource under `src/modules/`, alongside the existing storage account. All resources share the selected location and tags. Additional resources can be added as modules without changing the existing resource implementations.

| Resource | Initial configuration |
|---|---|
| Storage account | Existing StorageV2 configuration, HTTPS and TLS 1.2 required |
| Azure Container Registry | Basic by default; Standard and Premium available; admin credentials disabled |
| PostgreSQL Flexible Server | PostgreSQL 16, Burstable Standard_B1ms, 32 GiB storage, seven-day backups, no HA; UTF8 `deeplynx` database and `vector` extension allowlisted |
| Key Vault | Standard tier, Azure RBAC, soft delete and purge protection with 90-day retention |
| Azure App Service | Linux Standard S1 plan, production app and staging slot, separate system-assigned identities, public HTTPS, TLS 1.2 minimum, basic publishing authentication disabled |

The `solutionPrefix` parameter accepts 3-10 lowercase letters or numbers, starting with a letter. Deterministic suffixes based on the resource group ID are appended to resource names. Outputs expose resource IDs and service endpoints, never credentials.

These are starter settings, not a production sizing or availability recommendation. PostgreSQL and App Service SKU availability and compute quota must be checked in the target region before deployment. App Service resources use API version `2025-03-01`; confirm continued support before deployment.

### Access and credentials

- Supply the required `postgresqlAdministratorPassword` securely at deployment time. It has no default and is a secure parameter in both the root template and PostgreSQL module. Do not commit it to the test parameter file.
- Marketplace collects and confirms the password using a [PasswordBox](https://learn.microsoft.com/en-us/azure/azure-resource-manager/managed-applications/microsoft-common-passwordbox). The UI requires 12-128 characters with uppercase, lowercase, numbers, and symbols; PostgreSQL also rejects passwords containing the administrator login.
- Public endpoints are enabled. PostgreSQL has no firewall rules, so client connections are denied until explicit rules or private connectivity are configured. No blanket Azure-services firewall exception is created.
- Production and staging each receive the `AcrPull` role on the solution registry through their own system-assigned managed identity. Image pulls use managed-identity authentication, not registry credentials. The deploying identity must have `Microsoft.Authorization/roleAssignments/write` permission at that scope in addition to resource creation permissions. Storage and Key Vault application permissions, private endpoints, database access, and vault secrets are not provisioned; configure them separately. The PostgreSQL password is not automatically stored in Key Vault.
- Key Vault purge protection cannot be disabled once enabled. Deleted vaults remain protected for 90 days; recover an existing soft-deleted vault before redeploying with the same name.

### PostgreSQL database and vector extension

The PostgreSQL module creates a database named `deeplynx` with UTF8 encoding and `en_US.utf8` collation. It sets the server's `azure.extensions` allowlist to `vector` (the PostgreSQL extension name for pgvector).

**Allowlisting does not activate the extension in the database.** Azure requires a separate [database-level `CREATE EXTENSION` step](https://learn.microsoft.com/azure/postgresql/extensions/how-to-use-pgvector). After deployment, from a client with explicitly authorized network access, run [scripts/initialize-postgresql.sql](scripts/initialize-postgresql.sql) as the PostgreSQL administrator:

```powershell
psql "host=<postgresqlServerFqdn> dbname=deeplynx user=<postgresqlAdministratorLogin> sslmode=verify-full" -W -f ./scripts/initialize-postgresql.sql
```

Install `psql` and configure its trusted root CA certificates for TLS verification. Enter the password directly at the prompt; do not put it in commands or source control. The script refuses other databases, runs `CREATE EXTENSION IF NOT EXISTS vector` in a transaction, and reports the installed extension version. It is safe to rerun. Application migrations can execute the same SQL using a suitably privileged connection before creating vector columns.

The Marketplace ARM deployment creates the database and allowlist only; it does not run this SQL. Database initialization requires a separately authorized SQL connection. No firewall rules, broad Azure-services exception, or deployment-script infrastructure are added. Until initialization completes successfully, `vector` is not guaranteed to be installed in `deeplynx`.

### App Service configuration

- Marketplace buyers can select `S1` (default), `S2`, `S3`, `P0v4`, `P1v4`, `P2v4`, or `P3v4`. All support staging slots and rule-based autoscaling. Production and staging share plan capacity; a staging workload can consume resources even without production traffic. The plan incurs compute charges before an application is deployed.
- `appServiceAutoscaleEnabled` defaults to `true`. `appServiceMinimumInstanceCount` defaults to `1` and sets initial, minimum, and fallback/default capacity; `appServiceMaximumInstanceCount` defaults to `3`. The minimum must not exceed the maximum. Standard permits at most 10 instances; Premium v4 permits at most 30. Marketplace validates these relationships; direct template callers must also supply valid combinations. When autoscaling is disabled, initial capacity is the minimum count.
- Autoscaling uses the shared plan's average `CpuPercentage`, sampled every minute: add one instance above 70% averaged over 10 minutes, or remove one below 30% averaged over 15 minutes. Both actions use a five-minute cooldown and respect the configured bounds. Additional instances incur additional charges. These are starter rules, not workload-specific tuning.
- Production and staging require HTTPS, with TLS 1.2 minimum for both app and SCM endpoints. FTP is disabled, and FTP/SCM basic publishing credentials are disabled. Use Microsoft Entra-authenticated management and deployment workflows; no application-level user authentication is configured.
- Outputs include `appServicePlanId`, `appServicePlanName`, `webAppId`, `webAppName`, `webAppUrl`, `stagingSlotId`, `stagingSlotName`, and `stagingSlotUrl`, alongside unchanged backing-service outputs.
- Before any separately authorized deployment, register `Microsoft.Web` and `Microsoft.Insights` and confirm regional SKU availability and subscription capacity. Local compilation does not verify regional availability or provisioning behavior.

### Deploying the application later

The registry starts empty. The app and staging slot omit `linuxFxVersion` and deploy no image, sample workload, or registry credentials. The [App Service resource schema](https://learn.microsoft.com/azure/templates/microsoft.web/2025-03-01/sites) makes the image/runtime setting optional. Local compilation and ARM-TTK validate this infrastructure-only configuration, but actual no-image provisioning has not been deployment-tested. No working application endpoint is expected initially. If Azure requires an image during provisioning, stop and obtain approval for an alternative rather than adding a sample image.

1. Build and push the real Linux application image to the solution ACR using an identity authorized to push images. `AcrPull` alone does not permit pushing.
2. Configure the staging slot's container image as `<containerRegistryLoginServer>/<repository>:<tag>` using Deployment Center or an authenticated deployment pipeline. For the classic custom-container model used here, the resulting `linuxFxVersion` is `DOCKER|<containerRegistryLoginServer>/<repository>:<tag>`. Retain `acrUseManagedIdentityCreds: true`; do not add registry usernames or passwords. Allow registry role assignments time to propagate.
3. Configure `WEBSITES_PORT` for the container's listening port (default routing is port 80), and have the application listen on `0.0.0.0`. Configure application settings, database credentials, PostgreSQL firewall/network access, and Storage/Key Vault permissions separately. Both slot identities already have image-pull permission; managed identities do not swap between slots.
4. Validate the real application in staging, then swap to production manually or through a pipeline. Automatic slot swapping is not supported for Linux custom-container apps. Confirm both slots retain appropriate settings and identity access.

These template changes affect future deployments only. They do not migrate or delete any previously deployed Kubernetes resources. No existing-resource cleanup is included.

## Layout

| Folder | Purpose |
|---|---|
| `src/` | Bicep source you edit (`mainTemplate.bicep`, optional `modules/`) |
| `package/` | Contents become the zip ROOT: `mainTemplate.json` (generated) + `createUiDefinition.json` |
| `tests/` | Local package contract checks and sandbox deployment parameters (never packaged) |
| `scripts/` | `build.ps1` (build, arm-ttk, zip) and `deploy-test.ps1` |
| `dist/` | Versioned zips for Partner Center upload (git-ignored) |
| `docs/` | Notes, screenshots, decisions |

## Prerequisites

- Azure CLI with Bicep (`az bicep install`)
- PowerShell 7 (`pwsh`)
- ARM Template Test Toolkit: clone https://github.com/Azure/arm-ttk and set `ARM_TTK_PATH` to the `arm-ttk/arm-ttk` folder
    - Perminent solution:  ```[Environment]::SetEnvironmentVariable("ARM_TTK_PATH", "C:\src\arm-ttk\arm-ttk", "User")```
    > Be sure to update the path from the example "C:\src\arm-ttk\arm-ttk" to the path the repo was cloned to

## Workflow

1. Edit `src/mainTemplate.bicep`.
2. Only with separate authorization, test deploy: `./scripts/deploy-test.ps1 -ResourceGroup rg-deeplynx -Location centralus`. Azure CLI prompts for the missing secure PostgreSQL password during both what-if and deployment; enter it directly in the terminal.
3. Edit `package/createUiDefinition.json`; preview it in the Create UI Definition Sandbox (Azure portal).
4. Build, run local package contract checks and ARM-TTK, and package: `./scripts/build.ps1 -Version 0.0.2`. To recheck the generated template and zip locally: `./tests/validate-package.ps1 -ZipPath ./dist/app-v0.0.2.zip`.
5. Upload `dist/app-v0.0.2.zip` in Partner Center (plan > Technical configuration).

In VS Code, Ctrl+Shift+B runs step 4. Other tasks are under Terminal > Run Task.

## Notes

- `package/mainTemplate.json` is generated. Do not edit it by hand.
- `package/createUiDefinition.json` is a starter matched to the template parameters; refine it in Step 3.
- Bump the version for every upload and keep each zip for rollback.
