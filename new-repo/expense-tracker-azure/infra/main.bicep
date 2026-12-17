// Expense bot on Azure Functions (Flex Consumption)
//
// Creates, inside one resource group:
//   - user-assigned managed identity (used by the app instead of passwords)
//   - storage account (Entra ID auth only) holding the code package
//   - Key Vault (RBAC) with the bot's secrets; the app reads them via Key Vault references
//   - Log Analytics workspace + Application Insights (logs, requests, exceptions)
//   - Flex Consumption plan + function app (Python)
//
// Deploy:  az deployment group create -g <rg> --template-file infra/main.bicep --parameters @params.json

targetScope = 'resourceGroup'

// ---------- Parameters ----------
@description('Azure region. Must support Flex Consumption (see docs/azure-setup.md).')
param location string = resourceGroup().location

@description('Base name used for resource names.')
@minLength(3)
@maxLength(12)
param baseName string = 'expense'

@description('Python version of the function app.')
@allowed(['3.10', '3.11'])
param pythonVersion string = '3.11'

@description('Memory per instance in MB (Flex Consumption supports 512, 2048, 4096).')
@allowed([512, 2048, 4096])
param instanceMemoryMB int = 512

@description('Maximum number of instances the app can scale out to.')
@minValue(40)
@maxValue(1000)
param maximumInstanceCount int = 40

@description('Daily ingestion cap for Log Analytics in GB (cost protection).')
param dailyLogCapGb int = 1

// Secrets (stored in Key Vault, never in app settings as plain text)
@secure()
param botToken string
@secure()
param webhookSecret string
@secure()
param geminiApiKey string
@secure()
@description('Entire contents of the Google service-account JSON key.')
param googleCredsJson string

// Plain settings
param allowedUserId string
param sheetId string
param geminiModel string = 'gemini-3.5-flash-lite'
param baseYear string = '2026'
param appTz string = 'Asia/Kolkata'
param dailyTab string = 'Daily Expenses'
param dailyCols string = 'Date,Item,Category,Amount,Payment Mode,Paid To,Notes'
param monthlyCols string = 'Date,Item,Category,Amount,Payment Mode,Paid To,Notes'
param monthTabFormat string = '%b'
param monthTabFormatOtherYear string = '%b %Y'

// ---------- Names ----------
var token = uniqueString(resourceGroup().id)
var identityName = 'id-${baseName}-${token}'
var shortName = take(baseName, 6)                       // keeps globally-unique names within limits
var storageName = toLower('st${shortName}${token}')     // 3-24 chars, lowercase letters and digits
var vaultName = 'kv-${shortName}-${token}'              // 3-24 chars
var workspaceName = 'log-${baseName}-${token}'
var insightsName = 'appi-${baseName}-${token}'
var planName = 'plan-${baseName}-${token}'
var appName = 'func-${baseName}-${token}'
var deploymentContainerName = 'app-package'

// Built-in role definition IDs
var roleStorageBlobDataOwner = 'b7e6dc6d-f1e8-4753-8033-0f276bb0955b'
var roleStorageBlobDataContributor = 'ba92f5b4-2d11-453d-a403-e96b0029c9fe'
var roleStorageQueueDataContributor = '974c5e8b-45b9-4653-ba55-5f855dd0fb88'
var roleStorageTableDataContributor = '0a9a7e1f-b9d0-4cc4-a60d-0319b160aaa3'
var roleKeyVaultSecretsUser = '4633458b-17de-408a-b874-0445c86b69e6'

// ---------- Identity ----------
resource identity 'Microsoft.ManagedIdentity/userAssignedIdentities@2023-01-31' = {
  name: identityName
  location: location
}

// ---------- Storage (no shared keys: access only through Entra ID) ----------
resource storage 'Microsoft.Storage/storageAccounts@2023-05-01' = {
  name: storageName
  location: location
  kind: 'StorageV2'
  sku: { name: 'Standard_LRS' }
  properties: {
    accessTier: 'Hot'
    allowBlobPublicAccess: false
    allowSharedKeyAccess: false
    defaultToOAuthAuthentication: true
    minimumTlsVersion: 'TLS1_2'
    supportsHttpsTrafficOnly: true
  }
}

resource blobService 'Microsoft.Storage/storageAccounts/blobServices@2023-05-01' = {
  parent: storage
  name: 'default'
}

resource deploymentContainer 'Microsoft.Storage/storageAccounts/blobServices/containers@2023-05-01' = {
  parent: blobService
  name: deploymentContainerName
  properties: { publicAccess: 'None' }
}

var storageRoles = [
  roleStorageBlobDataOwner
  roleStorageBlobDataContributor
  roleStorageQueueDataContributor
  roleStorageTableDataContributor
]

resource storageRoleAssignments 'Microsoft.Authorization/roleAssignments@2022-04-01' = [for roleId in storageRoles: {
  name: guid(storage.id, identity.id, roleId)
  scope: storage
  properties: {
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', roleId)
    principalId: identity.properties.principalId
    principalType: 'ServicePrincipal'
  }
}]

// ---------- Key Vault ----------
resource vault 'Microsoft.KeyVault/vaults@2023-07-01' = {
  name: vaultName
  location: location
  properties: {
    tenantId: subscription().tenantId
    sku: { family: 'A', name: 'standard' }
    enableRbacAuthorization: true
    enableSoftDelete: true
    softDeleteRetentionInDays: 7
    publicNetworkAccess: 'Enabled'
  }
}

resource secretBotToken 'Microsoft.KeyVault/vaults/secrets@2023-07-01' = {
  parent: vault
  name: 'bot-token'
  properties: { value: botToken }
}

resource secretWebhook 'Microsoft.KeyVault/vaults/secrets@2023-07-01' = {
  parent: vault
  name: 'webhook-secret'
  properties: { value: webhookSecret }
}

resource secretGemini 'Microsoft.KeyVault/vaults/secrets@2023-07-01' = {
  parent: vault
  name: 'gemini-api-key'
  properties: { value: geminiApiKey }
}

resource secretGoogle 'Microsoft.KeyVault/vaults/secrets@2023-07-01' = {
  parent: vault
  name: 'google-creds-json'
  properties: { value: googleCredsJson }
}

resource vaultRoleAssignment 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(vault.id, identity.id, roleKeyVaultSecretsUser)
  scope: vault
  properties: {
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', roleKeyVaultSecretsUser)
    principalId: identity.properties.principalId
    principalType: 'ServicePrincipal'
  }
}

// ---------- Monitoring ----------
resource workspace 'Microsoft.OperationalInsights/workspaces@2023-09-01' = {
  name: workspaceName
  location: location
  properties: {
    sku: { name: 'PerGB2018' }
    retentionInDays: 30
    workspaceCapping: { dailyQuotaGb: dailyLogCapGb }
  }
}

resource insights 'Microsoft.Insights/components@2020-02-02' = {
  name: insightsName
  location: location
  kind: 'web'
  properties: {
    Application_Type: 'web'
    WorkspaceResourceId: workspace.id
  }
}

// ---------- Hosting ----------
resource plan 'Microsoft.Web/serverfarms@2024-04-01' = {
  name: planName
  location: location
  kind: 'functionapp'
  sku: {
    tier: 'FlexConsumption'
    name: 'FC1'
  }
  properties: {
    reserved: true // Linux
  }
}

resource functionApp 'Microsoft.Web/sites@2024-04-01' = {
  name: appName
  location: location
  kind: 'functionapp,linux'
  identity: {
    type: 'UserAssigned'
    userAssignedIdentities: {
      '${identity.id}': {}
    }
  }
  properties: {
    serverFarmId: plan.id
    httpsOnly: true
    keyVaultReferenceIdentity: identity.id // which identity resolves Key Vault references
    siteConfig: {
      minTlsVersion: '1.2'
      appSettings: [
        // Host storage through the managed identity (no connection string)
        { name: 'AzureWebJobsStorage__accountName', value: storage.name }
        { name: 'AzureWebJobsStorage__credential', value: 'managedidentity' }
        { name: 'AzureWebJobsStorage__clientId', value: identity.properties.clientId }
        { name: 'APPLICATIONINSIGHTS_CONNECTION_STRING', value: insights.properties.ConnectionString }

        // Secrets: resolved from Key Vault at runtime
        { name: 'BOT_TOKEN', value: '@Microsoft.KeyVault(VaultName=${vault.name};SecretName=${secretBotToken.name})' }
        { name: 'WEBHOOK_SECRET', value: '@Microsoft.KeyVault(VaultName=${vault.name};SecretName=${secretWebhook.name})' }
        { name: 'GEMINI_API_KEY', value: '@Microsoft.KeyVault(VaultName=${vault.name};SecretName=${secretGemini.name})' }
        { name: 'GOOGLE_CREDS_JSON', value: '@Microsoft.KeyVault(VaultName=${vault.name};SecretName=${secretGoogle.name})' }

        // Plain settings
        { name: 'ALLOWED_USER_ID', value: allowedUserId }
        { name: 'SHEET_ID', value: sheetId }
        { name: 'GEMINI_MODEL', value: geminiModel }
        { name: 'BASE_YEAR', value: baseYear }
        { name: 'APP_TZ', value: appTz }
        { name: 'DAILY_TAB', value: dailyTab }
        { name: 'DAILY_COLS', value: dailyCols }
        { name: 'MONTHLY_COLS', value: monthlyCols }
        { name: 'MONTH_TAB_FORMAT', value: monthTabFormat }
        { name: 'MONTH_TAB_FORMAT_OTHER_YEAR', value: monthTabFormatOtherYear }
      ]
    }
    functionAppConfig: {
      deployment: {
        storage: {
          type: 'blobContainer'
          value: '${storage.properties.primaryEndpoints.blob}${deploymentContainerName}'
          authentication: {
            type: 'UserAssignedIdentity'
            userAssignedIdentityResourceId: identity.id
          }
        }
      }
      scaleAndConcurrency: {
        maximumInstanceCount: maximumInstanceCount
        instanceMemoryMB: instanceMemoryMB
      }
      runtime: {
        name: 'python'
        version: pythonVersion
      }
    }
  }
  dependsOn: [
    storageRoleAssignments
    vaultRoleAssignment
    deploymentContainer
  ]
}

// ---------- Outputs ----------
output functionAppName string = functionApp.name
output functionHostName string = functionApp.properties.defaultHostName
output keyVaultName string = vault.name
output logWorkspaceName string = workspace.name
output appInsightsName string = insights.name
