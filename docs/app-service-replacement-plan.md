# Replace AKS with Azure App Service

Date: 2026-10-30

Status: Approved by the user on 2026-10-30. Implementation and local validation are authorized.
Azure deployments, what-if, migrations, and changes to existing resources remain unauthorized.

## Confirmed Requirements

- Replace AKS with Linux App Service hosting for a custom container from the solution's Azure Container Registry (ACR).
- Provision hosting infrastructure only; deploy the application later. The new registry will initially be empty.
- Use a configurable starter size because workload and traffic requirements are not yet known.
- Support deployment slots and autoscaling.
- Allow Marketplace buyers to select the App Service plan size.
- Keep Storage, ACR, PostgreSQL, and Key Vault unchanged.
- Use a public HTTPS application endpoint; private networking and backend connectivity are outside this change.
- Change templates for future deployments only. Do not deploy, modify, or delete Azure resources, or migrate an existing AKS environment.

## Proposed Implementation

The following implementation details were approved.

1. Replace `src/modules/aks.bicep` with an App Service module containing a Linux App Service plan, web app, and a `staging` deployment slot. Update `src/mainTemplate.bicep` to use it.
2. Default to Standard S1. Offer S1, S2, S3, P1v3, P2v3, and P3v3 in the Marketplace UI. Standard supports deployment slots and rule-based autoscaling. Confirm API versions and regional SKU availability before any eventual Azure deployment.
3. Add configurable Azure Monitor autoscaling with an initial minimum/default of one instance and maximum of three instances. Propose scale-out above 70% CPU and scale-in below 30%, with stabilization windows and cooldowns. Finalize measurement windows during implementation and document them.
4. Configure managed identities and registry-scoped `AcrPull` access for production and staging. Enable managed-identity image-pull authentication without registry credentials.
5. Require HTTPS and TLS 1.2 or newer. Disable basic publishing authentication for production and staging.
6. Do not deploy a sample image or reference a nonexistent image in the empty registry. Verify the supported infrastructure-only provisioning configuration during implementation. Document later image/tag and listening-port configuration; no working application endpoint is expected initially. If the platform requires an image to provision successfully, obtain approval for an alternative rather than silently adding a sample workload.
7. Replace AKS outputs with App Service resource IDs, names, and production/staging URLs. Preserve unrelated outputs.
8. Update `package/createUiDefinition.json`, `tests/mainTemplate.parameters.json`, and `README.md` for App Service sizing, autoscaling configuration, access, and later application deployment. Remove obsolete AKS guidance.
9. Regenerate `package/mainTemplate.json` from Bicep; do not edit the generated template manually. Build and validate the Marketplace package through the existing workflow.

## Boundaries and Operational Notes

- Production and staging share App Service plan capacity. A staging slot can consume resources even without production traffic.
- The plan incurs compute charges before an application is deployed. Autoscaling increases instance charges.
- Standard S1 is a starter recommendation, not a production sizing or availability guarantee.
- Application permissions to Storage and Key Vault, database credentials, PostgreSQL firewall rules, and private connectivity remain separate follow-up work. PostgreSQL connections remain denied by the existing firewall configuration until explicitly enabled.
- Registry role assignments require the deploying identity to have `Microsoft.Authorization/roleAssignments/write` at the registry scope.
- Slot swaps are manual or pipeline-driven; automatic slot swapping is not supported for Linux custom-container apps.
- Removing AKS from the template does not delete any previously deployed AKS resources. No cleanup or migration is authorized.

## Validation After Approval

1. Compile the touched Bicep module and root template immediately after the initial implementation change; resolve relevant diagnostics before expanding the edits.
2. Check that Marketplace UI outputs match template parameters, allowed SKUs and defaults agree, and test parameters remain valid without committed secrets.
3. Inspect the generated ARM template for the App Service plan, production app, staging slot, managed identities, registry role assignments, publishing restrictions, and autoscale settings. Verify no AKS resources or outputs remain.
4. Run the existing local build and ARM-TTK packaging workflow, selecting an appropriate package version at execution time:

   ```powershell
   pwsh -NoProfile -File ./scripts/build.ps1 -Version <version> -ArmTtkPath D:\arm-ttk\arm-ttk
   ```

5. Report local validation results and distinguish them from deployment/runtime verification. Do not run `scripts/deploy-test.ps1`, Azure what-if, or an Azure deployment without separate authorization.

## Resume Gate

Approval was received for the staging slot, SKU choices, and autoscaling defaults. Implement and validate locally only; obtain separate authorization for any Azure deployment or runtime verification.

## References

- [App Service plans](https://learn.microsoft.com/en-us/azure/app-service/overview-hosting-plans)
- [Deployment slots](https://learn.microsoft.com/en-us/azure/app-service/deploy-staging-slots)
- [Custom containers and managed-identity ACR authentication](https://learn.microsoft.com/en-us/azure/app-service/configure-custom-container)