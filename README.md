# Azure Marketplace Solution Template: Secure Storage Account

Sample solution template for publishing as an Azure Application offer (private plan) and deploying from Private Microsoft Marketplace.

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
2. Test deploy: `./scripts/deploy-test.ps1 -ResourceGroup rg-mkt-test -Location eastus`
3. Edit `package/createUiDefinition.json`; preview it in the Create UI Definition Sandbox (Azure portal).
4. Build, test and package: `./scripts/build.ps1 -Version 0.0.1`
5. Upload `dist/app-v0.0.1.zip` in Partner Center (plan > Technical configuration).

In VS Code, Ctrl+Shift+B runs step 4. Other tasks are under Terminal > Run Task.

## Notes

- `package/mainTemplate.json` is generated. Do not edit it by hand.
- `package/createUiDefinition.json` is a starter matched to the template parameters; refine it in Step 3.
- Bump the version for every upload and keep each zip for rollback.
