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
$ui = Get-Content (Join-Path $PackagePath 'createUiDefinition.json') -Raw | ConvertFrom-Json
$test = Get-Content (Join-Path $PSScriptRoot 'mainTemplate.parameters.json') -Raw | ConvertFrom-Json
$hosting = @($template.resources | Where-Object name -eq 'appService')[0].properties.template
$plan = @($hosting.resources | Where-Object type -eq 'Microsoft.Web/serverfarms')[0]
$app = @($hosting.resources | Where-Object type -eq 'Microsoft.Web/sites')[0]
$slot = @($hosting.resources | Where-Object type -eq 'Microsoft.Web/sites/slots')[0]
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

Assert-Contract ($plan.kind -eq 'linux' -and $plan.properties.reserved) 'Missing Linux plan.'
Assert-Contract ($null -ne $app -and $null -ne $slot) 'Missing production or staging.'
foreach ($site in @($app, $slot)) {
    Assert-Contract ($site.identity.type -eq 'SystemAssigned') 'Missing per-site system identity.'
    Assert-Contract ($site.properties.httpsOnly -and $site.properties.publicNetworkAccess -eq 'Enabled') 'Incorrect public HTTPS configuration.'
    Assert-Contract ($site.properties.siteConfig -eq "[variables('siteConfig')]") 'Site does not use the shared secure configuration.'
}
$siteConfig = $hosting.variables.siteConfig
Assert-Contract ($siteConfig.acrUseManagedIdentityCreds -and $siteConfig.alwaysOn) 'Missing managed-identity pulls or Always On.'
Assert-Contract ($siteConfig.minTlsVersion -eq '1.2' -and $siteConfig.scmMinTlsVersion -eq '1.2' -and $siteConfig.ftpsState -eq 'Disabled') 'Incorrect transport security.'
Assert-Contract (-not ($siteConfig.PSObject.Properties.Name -contains 'linuxFxVersion')) 'Unexpected image/runtime configured.'
$policies = @($hosting.resources | Where-Object type -like '*basicPublishingCredentialsPolicies')
Assert-Contract ($policies.Count -eq 4 -and @($policies | Where-Object { $_.properties.allow -ne $false }).Count -eq 0) 'Missing publishing restrictions.'
$roles = @($hosting.resources | Where-Object type -eq 'Microsoft.Authorization/roleAssignments')
Assert-Contract ($roles.Count -eq 2) 'Expected two registry role assignments.'
Assert-Contract ($hosting.variables.acrPullRoleDefinitionId -match '7f951dda-4ed3-4680-a7ca-43fe172d538d') 'Incorrect AcrPull role.'
foreach ($role in $roles) {
    Assert-Contract ($role.scope -match 'Microsoft.ContainerRegistry/registries' -and $role.properties.principalType -eq 'ServicePrincipal') 'Incorrect role scope or principal type.'
    Assert-Contract ($role.properties.principalId -match 'identity.principalId') 'Role does not target a site identity.'
}
$autoscale = @($hosting.resources | Where-Object type -eq 'Microsoft.Insights/autoscalesettings')[0]
Assert-Contract ($null -ne $autoscale -and $autoscale.properties.targetResourceUri -match 'Microsoft.Web/serverfarms') 'Missing plan autoscaling.'
$autoscaleText = $autoscale | ConvertTo-Json -Depth 100
foreach ($token in @('CpuPercentage', 'PT1M', 'PT10M', 'PT15M', 'PT5M', '70', '30', 'Increase', 'Decrease')) {
    Assert-Contract ($autoscaleText.Contains($token)) "Missing autoscale setting: $token."
}

foreach ($output in $ui.parameters.outputs.PSObject.Properties) {
    Assert-Contract ($template.parameters.PSObject.Properties.Name -contains $output.Name) "Unknown UI output: $($output.Name)."
}
foreach ($parameter in $template.parameters.PSObject.Properties) {
    if (-not ($parameter.Value.PSObject.Properties.Name -contains 'defaultValue')) {
        Assert-Contract ($ui.parameters.outputs.PSObject.Properties.Name -contains $parameter.Name) "Required parameter missing in UI: $($parameter.Name)."
    }
}
$skuControl = @($controls | Where-Object name -eq 'appServiceSku')[0]
Assert-Contract (($skuControl.constraints.allowedValues.value -join ',') -eq ($template.parameters.appServiceSku.allowedValues -join ',')) 'UI and template SKUs differ.'
Assert-Contract (($hosting.parameters.sku.allowedValues -join ',') -eq ($template.parameters.appServiceSku.allowedValues -join ',')) 'Module and root SKUs differ.'
$defaultSku = @($skuControl.constraints.allowedValues | Where-Object label -eq $skuControl.defaultValue)[0].value
Assert-Contract ($defaultSku -eq $template.parameters.appServiceSku.defaultValue -and $defaultSku -eq $test.parameters.appServiceSku.value) 'SKU defaults differ.'
foreach ($name in @('appServiceAutoscaleEnabled', 'appServiceMinimumInstanceCount', 'appServiceMaximumInstanceCount')) {
    $control = @($controls | Where-Object name -eq $name)[0]
    Assert-Contract ([string]$control.defaultValue -eq [string]$template.parameters.$name.defaultValue -and [string]$test.parameters.$name.value -eq [string]$template.parameters.$name.defaultValue) "Defaults differ: $name."
}
foreach ($parameter in $test.parameters.PSObject.Properties) {
    Assert-Contract ($template.parameters.PSObject.Properties.Name -contains $parameter.Name) "Unknown test parameter: $($parameter.Name)."
    $definition = $template.parameters.($parameter.Name)
    if ($definition.allowedValues) {
        Assert-Contract ($definition.allowedValues -contains $parameter.Value.value) "Disallowed test value: $($parameter.Name)."
    }
}
Assert-Contract (-not ($test.parameters.PSObject.Properties.Name -contains 'postgresqlAdministratorPassword')) 'Test file must not contain a database password.'
Assert-Contract ($templateText -notmatch 'Microsoft.ContainerService|aksCluster|DOCKER\|') 'Obsolete AKS or unexpected image reference remains.'
foreach ($name in @('appServicePlanId', 'appServicePlanName', 'webAppId', 'webAppName', 'webAppUrl', 'stagingSlotId', 'stagingSlotName', 'stagingSlotUrl', 'storageAccountName', 'storageAccountId', 'blobEndpoint', 'containerRegistryId', 'containerRegistryLoginServer', 'postgresqlServerId', 'postgresqlServerFqdn', 'keyVaultId', 'keyVaultUri')) {
    Assert-Contract ($template.outputs.PSObject.Properties.Name -contains $name) "Missing output: $name."
}

if ($ZipPath) {
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip = [IO.Compression.ZipFile]::OpenRead((Resolve-Path $ZipPath).Path)
    try {
        Assert-Contract ((($zip.Entries.FullName | Sort-Object) -join ',') -eq 'createUiDefinition.json,mainTemplate.json') 'Unexpected zip root contents.'
    } finally {
        $zip.Dispose()
    }
}
Write-Output 'PASS: PostgreSQL database/vector allowlist, hosting, security, autoscale, UI/template/test contracts, preserved outputs, no image/AKS, and package contents.'