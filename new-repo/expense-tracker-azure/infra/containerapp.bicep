// Expense bot on Azure Container Apps (Stage 2)
//
// Creates, inside one resource group:
//   - Azure Container Registry (the image is pushed here by the pipeline)
//   - user-assigned managed identity (pulls the image, reads Key Vault secrets)
//   - Key Vault (RBAC) holding the bot's secrets
//   - Log Analytics workspace + Container Apps environment
//   - the Container App itself (scale to zero, HTTPS ingress)
//
// Two phases, because the app needs an image that must already exist in the registry:
//   1. deployApp=false  -> registry, identity, vault, environment (no app yet)
//   2. push the image to the registry
//   3. deployApp=true   -> adds the Container App that runs that image
//
// Deploy:  az deployment group create -g <rg> --template-file infra/containerapp.bicep --parameters @params.json

targetScope = 'resourceGroup'

// ---------- Parameters ----------
param location string = resourceGroup().location

@minLength(3)
@maxLength(12)
param baseName string = 'expense'

@description('Phase switch: false creates the supporting resources only, true also creates the Container App.')
param deployApp bool = false

@description('Full image reference, e.g. myregistry.azurecr.io/expense-bot:abc1234. Required when deployApp is true.')
param image string = ''

@description('Object ID of the identity that pushes images (the GitHub pipeline service principal). It gets AcrPush.')
param pusherPrincipalId string = ''

@allowed(['Basic', 'Standard'])
param acrSku string = 'Basic'

@description('Minimum replicas. 0 = scale to zero (cheapest, a cold start after idle periods).')
@minValue(0)
@maxValue(5)
param minReplicas int = 0

@minValue(1)
@maxValue(10)
param maxReplicas int = 2

@description('CPU cores per replica.')
param cpu string = '0.25'

@description('Memory per replica.')
param memory string = '0.5Gi'

@description('Daily ingestion cap for Log Analytics in GB (cost protection).')
param dailyLogCapGb int = 1

@secure()
param botToken string
@secure()
param webhookSecret string
@secure()
param geminiApiKey string
@secure()
@description('Entire contents of the Google service-account JSON key.')
param googleCredsJson string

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
var shortName = take(baseName, 6)
var identityName = 'id-${baseName}-${token}'
var registryName = toLower('acr${shortName}${token}')    // 5-50 chars, letters and digits only
var vaultName = 'kv-${shortName}-${token}'               // 3-24 chars
var workspaceName = 'log-${baseName}-${token}'
var environmentName = 'cae-${baseName}-${token}'
var appName = 'ca-${baseName}'

// Built-in role definition IDs
var roleAcrPull = '7f951dda-4ed3-4680-a7ca-43fe172d538d'
var roleAcrPush = '8311e382-0749-4cb8-b61a-304f252e45ec'
var roleKeyVaultSecretsUser = '4633458b-17de-408a-b874-0445c86b69e6'

// ---------- Identity ----------
resource identity 'Microsoft.ManagedIdentity/userAssignedIdentities@2023-01-31' = {
  name: identityName
  location: location
}

// ---------- Container Registry ----------
resource registry 'Microsoft.ContainerRegistry/registries@2023-07-01' = {
  name: registryName
  location: location
  sku: { name: acrSku }
  properties: {
    adminUserEnabled: false // no shared password: access only through Entra ID roles
    publicNetworkAccess: 'Enabled'
  }
}

resource acrPullAssignment 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(registry.id, identity.id, roleAcrPull)
  scope: registry
  properties: {
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', roleAcrPull)
    principalId: identity.properties.principalId
    principalType: 'ServicePrincipal'
  }
}

resource acrPushAssignment 'Microsoft.Authorization/roleAssignments@2022-04-01' = if (!empty(pusherPrincipalId)) {
  name: guid(registry.id, pusherPrincipalId, roleAcrPush)
  scope: registry
  properties: {
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', roleAcrPush)
    principalId: pusherPrincipalId
    principalType: 'ServicePrincipal'
  }
}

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

// ---------- Monitoring and environment ----------
resource workspace 'Microsoft.OperationalInsights/workspaces@2023-09-01' = {
  name: workspaceName
  location: location
  properties: {
    sku: { name: 'PerGB2018' }
    retentionInDays: 30
    workspaceCapping: { dailyQuotaGb: dailyLogCapGb }
  }
}

resource environment 'Microsoft.App/managedEnvironments@2024-03-01' = {
  name: environmentName
  location: location
  properties: {
    appLogsConfiguration: {
      destination: 'log-analytics'
      logAnalyticsConfiguration: {
        customerId: workspace.properties.customerId
        sharedKey: workspace.listKeys().primarySharedKey
      }
    }
  }
}

// ---------- The app (phase 2) ----------
resource app 'Microsoft.App/containerApps@2024-03-01' = if (deployApp) {
  name: appName
  location: location
  identity: {
    type: 'UserAssigned'
    userAssignedIdentities: {
      '${identity.id}': {}
    }
  }
  properties: {
    managedEnvironmentId: environment.id
    configuration: {
      activeRevisionsMode: 'Single'
      ingress: {
        external: true
        targetPort: 8000
        transport: 'auto'
        allowInsecure: false
      }
      // Pull the image with the managed identity (no registry password)
      registries: [
        {
          server: registry.properties.loginServer
          identity: identity.id
        }
      ]
      // Secrets are read from Key Vault with the managed identity
      secrets: [
        { name: 'bot-token', keyVaultUrl: secretBotToken.properties.secretUri, identity: identity.id }
        { name: 'webhook-secret', keyVaultUrl: secretWebhook.properties.secretUri, identity: identity.id }
        { name: 'gemini-api-key', keyVaultUrl: secretGemini.properties.secretUri, identity: identity.id }
        { name: 'google-creds-json', keyVaultUrl: secretGoogle.properties.secretUri, identity: identity.id }
      ]
    }
    template: {
      containers: [
        {
          name: 'bot'
          image: image
          resources: {
            cpu: json(cpu)
            memory: memory
          }
          env: [
            { name: 'BOT_TOKEN', secretRef: 'bot-token' }
            { name: 'WEBHOOK_SECRET', secretRef: 'webhook-secret' }
            { name: 'GEMINI_API_KEY', secretRef: 'gemini-api-key' }
            { name: 'GOOGLE_CREDS_JSON', secretRef: 'google-creds-json' }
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
          probes: [
            {
              type: 'Liveness'
              httpGet: { path: '/health', port: 8000 }
              initialDelaySeconds: 5
              periodSeconds: 30
            }
            {
              type: 'Readiness'
              httpGet: { path: '/health', port: 8000 }
              initialDelaySeconds: 3
              periodSeconds: 10
            }
          ]
        }
      ]
      scale: {
        minReplicas: minReplicas
        maxReplicas: maxReplicas
        rules: [
          {
            name: 'http-scaling'
            http: { metadata: { concurrentRequests: '20' } }
          }
        ]
      }
    }
  }
  dependsOn: [
    acrPullAssignment
    vaultRoleAssignment
  ]
}

// ---------- Outputs ----------
output registryName string = registry.name
output registryLoginServer string = registry.properties.loginServer
output keyVaultName string = vault.name
output logWorkspaceName string = workspace.name
output appFqdn string = deployApp ? app!.properties.configuration.ingress.fqdn : ''
