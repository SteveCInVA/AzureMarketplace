param(
    [string]$PackagePath = (Join-Path $PSScriptRoot '../package'),
    [string]$ZipPath
)
$ErrorActionPreference = 'Stop'

function Assert-Contract($Condition, [string]$Message) {
    if (-not $Condition) { throw $Message }
}

$templateText = Get-Content (Join-Path $PackagePath 'mainTemplate.json') -Raw
$template = $templateText | ConvertFrom-Json
$attribution = @($template.resources | Where-Object {
    $_.type -eq 'Microsoft.Resources/deployments' -and $_.name -ceq 'pid-42712e66-a7a9-4750-9722-beed5e9cc104-partnercenter'
})
Assert-Contract ($attribution.Count -eq 1) 'Missing or duplicate literal Partner Center customer usage attribution deployment.'
Assert-Contract ($attribution[0].properties.mode -eq 'Incremental') 'Customer usage attribution must use incremental deployment mode.'
Assert-Contract ($null -ne $attribution[0].properties.template -and $null -ne $attribution[0].properties.template.resources -and @($attribution[0].properties.template.resources).Count -eq 0) 'Customer usage attribution must use an empty inline template.'

$ui = Get-Content (Join-Path $PackagePath 'createUiDefinition.json') -Raw | ConvertFrom-Json
$test = Get-Content (Join-Path $PSScriptRoot 'mainTemplate.parameters.json') -Raw | ConvertFrom-Json
$privateTest = Get-Content (Join-Path $PSScriptRoot 'privateNetworking.parameters.json') -Raw | ConvertFrom-Json
$controls = @($ui.parameters.steps | Where-Object name -eq 'hostingConfig')[0].elements

$postgresql = @($template.resources | Where-Object name -eq 'postgresql')[0].properties.template
$database = @($postgresql.resources | Where-Object type -eq 'Microsoft.DBforPostgreSQL/flexibleServers/databases')
$extensions = @($postgresql.resources | Where-Object type -eq 'Microsoft.DBforPostgreSQL/flexibleServers/configurations')
Assert-Contract ($database.Count -eq 1 -and $database[0].name -match "'deeplynx'") 'Missing deeplynx database.'
Assert-Contract ($database[0].properties.charset -eq 'UTF8' -and $database[0].properties.collation -eq 'en_US.utf8') 'Incorrect deeplynx database encoding or collation.'
$vectorConfiguration = @($extensions | Where-Object { $_.name -match "'azure.extensions'" })
Assert-Contract ($vectorConfiguration.Count -eq 1 -and ($vectorConfiguration[0].properties.value -split ',') -contains 'vector') 'vector is not allowlisted.'
Assert-Contract ($vectorConfiguration[0].properties.source -eq 'user-override') 'Extension allowlist must be user-configured.'
Assert-Contract (@($postgresql.resources | Where-Object type -eq 'Microsoft.DBforPostgreSQL/flexibleServers/firewallRules').Count -eq 0) 'Unexpected PostgreSQL firewall access.'

$automaticModule = @($template.resources | Where-Object name -eq 'aksAutomatic')[0]
$standardModule = @($template.resources | Where-Object name -eq 'aksStandard')[0]
Assert-Contract ($null -ne $automaticModule -and $null -ne $standardModule) 'Missing cloud-aware AKS modules.'
Assert-Contract ($automaticModule.condition -match 'usesAksAutomatic' -and $standardModule.condition -match 'usesAksAutomatic') 'AKS modules are not mutually selected by cloud.'

foreach ($module in @($automaticModule, $standardModule)) {
    $hosting = $module.properties.template
    $cluster = @($hosting.resources | Where-Object type -eq 'Microsoft.ContainerService/managedClusters')[0]
    Assert-Contract ($null -ne $cluster) "Missing AKS cluster in $($module.name)."
    Assert-Contract ($cluster.sku.tier -eq 'Standard') 'AKS cluster must use the Standard SLA tier.'
    Assert-Contract ($cluster.properties.enableRBAC -and $cluster.properties.disableLocalAccounts) 'AKS must enable RBAC and disable local accounts.'
    Assert-Contract ($cluster.properties.aadProfile.managed -and $cluster.properties.aadProfile.enableAzureRBAC) 'AKS must use managed Microsoft Entra and Azure RBAC.'
    Assert-Contract ($cluster.properties.oidcIssuerProfile.enabled -and $cluster.properties.securityProfile.workloadIdentity.enabled) 'AKS must enable OIDC and Workload Identity.'
    Assert-Contract ($cluster.properties.addonProfiles.azurepolicy.enabled) 'AKS must enable Azure Policy.'
    Assert-Contract ($cluster.properties.securityProfile.imageCleaner.enabled) 'AKS must enable image cleanup.'
    $roles = @($hosting.resources | Where-Object type -eq 'Microsoft.Authorization/roleAssignments')
    Assert-Contract ($roles.Count -eq 1) "Expected one AcrPull assignment in $($module.name)."
    Assert-Contract ($roles[0].scope -match 'Microsoft.ContainerRegistry/registries') 'AcrPull must be scoped to the solution registry.'
    Assert-Contract ($roles[0].properties.principalId -match 'kubeletidentity.objectId') 'AcrPull must target the kubelet identity.'
    $diagnosticSettings = @($hosting.resources | Where-Object type -eq 'Microsoft.Insights/diagnosticSettings')
    Assert-Contract ($diagnosticSettings.Count -eq 1) 'Missing AKS control-plane diagnostic settings.'
    $prometheusAssociation = @($hosting.resources | Where-Object type -eq 'Microsoft.ContainerService/managedClusters/providers/dataCollectionRuleAssociations')
    Assert-Contract ($prometheusAssociation.Count -eq 1 -and $prometheusAssociation[0].properties.dataCollectionRuleId -match 'azureMonitorDataCollectionRuleId') 'Missing Prometheus workspace association.'
}

$automaticCluster = @($automaticModule.properties.template.resources | Where-Object type -eq 'Microsoft.ContainerService/managedClusters')[0]
$standardCluster = @($standardModule.properties.template.resources | Where-Object type -eq 'Microsoft.ContainerService/managedClusters')[0]
Assert-Contract ($automaticCluster.sku.name -eq 'Automatic') 'Public-cloud module is not AKS Automatic.'
Assert-Contract ($standardCluster.sku.name -eq 'Base') 'Government module is not AKS Standard.'
Assert-Contract ($standardCluster.properties.agentPoolProfiles.Count -eq 2) 'AKS Standard must have system and user pools.'
Assert-Contract ($standardCluster.properties.networkProfile.networkPlugin -eq 'azure' -and $standardCluster.properties.networkProfile.networkPluginMode -eq 'overlay' -and $standardCluster.properties.networkProfile.networkDataplane -eq 'cilium') 'AKS Standard networking must use CNI Overlay with Cilium.'
Assert-Contract ($standardCluster.properties.ingressProfile.webAppRouting.enabled -and $standardCluster.properties.ingressProfile.gatewayAPI.installation -eq 'Standard') 'AKS Standard must enable Managed Gateway API.'
Assert-Contract ($standardCluster.properties.ingressProfile.webAppRouting.gatewayAPIImplementations.appRoutingIstio.mode -eq 'Enabled') 'AKS Standard must enable the Application Routing Gateway API implementation.'

$observability = @($template.resources | Where-Object name -eq 'aksObservability')[0].properties.template
$observabilityTypes = @($observability.resources.type)
foreach ($type in @('Microsoft.OperationalInsights/workspaces', 'Microsoft.Monitor/accounts', 'Microsoft.Dashboard/grafana')) {
    Assert-Contract ($observabilityTypes -contains $type) "Missing observability resource: $type."
}
Assert-Contract (@($observability.resources | Where-Object type -eq 'Microsoft.Authorization/roleAssignments').Count -eq 1) 'Managed Grafana must receive Monitoring Reader.'

$privateNetworking = @($template.resources | Where-Object name -eq 'privateNetworking')[0].properties.template
$vnet = @($privateNetworking.resources | Where-Object type -eq 'Microsoft.Network/virtualNetworks')[0]
Assert-Contract ($vnet.properties.subnets.Count -eq 4) 'AKS private networking must create four subnets.'
Assert-Contract ($vnet.properties.subnets[0].properties.delegations[0].properties.serviceName -eq 'Microsoft.ContainerService/managedClusters') 'Missing AKS API-server subnet delegation.'
$privateEndpoints = @($template.resources | Where-Object name -eq 'privateEndpoints')[0].properties.template
Assert-Contract (@($privateEndpoints.resources | Where-Object type -eq 'Microsoft.Network/privateEndpoints').Count -eq 0) 'Compiled private endpoint loop must remain parameter-driven.'

foreach ($output in $ui.parameters.outputs.PSObject.Properties) {
    Assert-Contract ($template.parameters.PSObject.Properties.Name -contains $output.Name) "Unknown UI output: $($output.Name)."
}
foreach ($parameter in $template.parameters.PSObject.Properties) {
    if (-not ($parameter.Value.PSObject.Properties.Name -contains 'defaultValue')) {
        Assert-Contract ($ui.parameters.outputs.PSObject.Properties.Name -contains $parameter.Name) "Required parameter missing in UI: $($parameter.Name)."
    }
}

$observabilityControl = @($controls | Where-Object name -eq 'aksObservabilityTier')[0]
Assert-Contract (($observabilityControl.constraints.allowedValues.value -join ',') -eq ($template.parameters.aksObservabilityTier.allowedValues -join ',')) 'UI and template observability tiers differ.'
$defaultObservability = @($observabilityControl.constraints.allowedValues | Where-Object label -eq $observabilityControl.defaultValue)[0].value
Assert-Contract ($defaultObservability -eq $template.parameters.aksObservabilityTier.defaultValue -and $defaultObservability -eq $test.parameters.aksObservabilityTier.value) 'Observability defaults differ.'
foreach ($name in @('aksMinimumNodeCount', 'aksMaximumNodeCount')) {
    $control = @($controls | Where-Object name -eq $name)[0]
    Assert-Contract ([string]$control.defaultValue -eq [string]$template.parameters.$name.defaultValue -and [string]$test.parameters.$name.value -eq [string]$template.parameters.$name.defaultValue) "Defaults differ: $name."
}

foreach ($parameter in @($test.parameters.PSObject.Properties) + @($privateTest.parameters.PSObject.Properties)) {
    Assert-Contract ($template.parameters.PSObject.Properties.Name -contains $parameter.Name) "Unknown test parameter: $($parameter.Name)."
    $definition = $template.parameters.($parameter.Name)
    if ($definition.allowedValues) {
        Assert-Contract ($definition.allowedValues -contains $parameter.Value.value) "Disallowed test value: $($parameter.Name)."
    }
}

Assert-Contract (-not ($test.parameters.PSObject.Properties.Name -contains 'postgresqlAdministratorPassword')) 'Test file must not contain a database password.'
Assert-Contract (-not ($privateTest.parameters.PSObject.Properties.Name -contains 'postgresqlAdministratorPassword')) 'Private test file must not contain a database password.'
Assert-Contract ($template.parameters.postgresqlAdministratorPassword.type -eq 'securestring' -and $postgresql.parameters.administratorPassword.type -eq 'securestring') 'Database password parameters must remain secure.'
Assert-Contract ($templateText -notmatch 'Microsoft.Web|appService|DOCKER\|') 'Obsolete App Service or unexpected image reference remains.'
Assert-Contract ($templateText -notmatch 'Microsoft.ContainerService/managedClusters.*containerImage' ) 'Unexpected workload image reference remains.'
foreach ($name in @('aksClusterId', 'aksClusterName', 'aksClusterFqdn', 'aksKubeletIdentityObjectId', 'aksClusterType', 'logAnalyticsWorkspaceId', 'azureMonitorWorkspaceId', 'grafanaId', 'grafanaEndpoint', 'storageAccountName', 'storageAccountId', 'blobEndpoint', 'containerRegistryId', 'containerRegistryLoginServer', 'postgresqlServerId', 'postgresqlServerFqdn', 'keyVaultId', 'keyVaultUri')) {
    Assert-Contract ($template.outputs.PSObject.Properties.Name -contains $name) "Missing output: $name."
}

& (Join-Path $PSScriptRoot 'validate-networking.ps1') -PackagePath $PackagePath
node (Join-Path $PSScriptRoot 'validate-networking-ui.cjs') $PackagePath
if ($LASTEXITCODE -ne 0) { throw 'Marketplace networking UI expression tests failed.' }

if ($ZipPath) {
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip = [IO.Compression.ZipFile]::OpenRead((Resolve-Path $ZipPath).Path)
    try {
        Assert-Contract ((($zip.Entries.FullName | Sort-Object) -join ',') -eq 'createUiDefinition.json,mainTemplate.json') 'Unexpected zip root contents.'
    } finally {
        $zip.Dispose()
    }
}
Write-Output 'PASS: Marketplace attribution, PostgreSQL, cloud-aware AKS security/capacity, ACR identity, monitoring, private networking, UI/template/test contracts, outputs, no workload image, and package contents.'
