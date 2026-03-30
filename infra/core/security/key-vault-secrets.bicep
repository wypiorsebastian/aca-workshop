@description('The name of the Key Vault')
param keyVaultName string

@description('Simulated database connection string')
@secure()
param dbConnectionString string = 'Server=db.contoso.com;Database=SampleStore;User Id=inventory_svc;Password=Placeholder-Rotated-By-KV;Encrypt=True;'

@description('Simulated payment API key')
@secure()
param paymentApiKey string = 'pay_live_sk_placeholder_rotated_by_kv_1234567890abcdef'

resource keyVault 'Microsoft.KeyVault/vaults@2023-07-01' existing = {
  name: keyVaultName
}

resource dbConnSecret 'Microsoft.KeyVault/vaults/secrets@2023-07-01' = {
  parent: keyVault
  name: 'inventory-db-connection-string'
  properties: {
    value: dbConnectionString
    contentType: 'text/plain'
    attributes: {
      enabled: true
    }
  }
}

resource paymentKeySecret 'Microsoft.KeyVault/vaults/secrets@2023-07-01' = {
  parent: keyVault
  name: 'payment-api-key'
  properties: {
    value: paymentApiKey
    contentType: 'text/plain'
    attributes: {
      enabled: true
    }
  }
}

@description('URI of the database connection string secret (latest version)')
output dbConnectionStringSecretUri string = '${keyVault.properties.vaultUri}secrets/${dbConnSecret.name}'

@description('URI of the payment API key secret (latest version)')
output paymentApiKeySecretUri string = '${keyVault.properties.vaultUri}secrets/${paymentKeySecret.name}'
