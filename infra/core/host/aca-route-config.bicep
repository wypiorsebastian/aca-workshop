param containerAppsEnvironmentName string
param httpRouteConfigName string
param location string = resourceGroup().location
param productsApiAppName string
param inventoryApiAppName string
param storeFrontendAppName string
resource containerAppsEnvironment 'Microsoft.App/managedEnvironments@2025-07-01' existing = {
  name: containerAppsEnvironmentName
}

resource httpRouteConfig 'Microsoft.App/managedEnvironments/httpRouteConfigs@2024-10-02-preview' = {
  parent: containerAppsEnvironment
  name: httpRouteConfigName
  location: location
  properties: {
    rules: [
      {
        description: 'Products API'
        routes: [
          {
            match: {
              pathSeparatedPrefix: '/api/products'
            }
            action: {
              prefixRewrite: '/products'
            }
          }
        ]
        targets: [
          {
            containerApp: productsApiAppName
            weight: 100
          }
        ]
      }
      {
        description: 'Inventory API'
        routes: [
          {
            match: {
              pathSeparatedPrefix: '/api/inventory'
            }
            action: {
              prefixRewrite: '/inventory'
            }
          }
        ]
        targets: [
          {
            containerApp: inventoryApiAppName
            weight: 100
          }
        ]
      }
      {
        description: 'Frontend catch-all'
        routes: [
          {
            match: {
              path: '/'
            }
          }
        ]
        targets: [
          {
            containerApp: storeFrontendAppName
            weight: 100
          }
        ]
      }
    ]
  }
}
