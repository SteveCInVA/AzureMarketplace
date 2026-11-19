@minValue(1)
@maxValue(2147483647)
@description('Positive when AKS Standard node-count parameters form a valid range.')
param nodeCountValidation int

@minValue(1)
@maxValue(2147483647)
@description('Positive for AzureCloud or AzureUSGovernment.')
param supportedCloudValidation int

output configurationValidated bool = nodeCountValidation > 0 && supportedCloudValidation > 0
