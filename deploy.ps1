<#
.SYNOPSIS
    Deploys SampleStore application to Azure Container Apps.

.DESCRIPTION
    This script deploys the complete SampleStore infrastructure and applications:
    1. Deploys Azure infrastructure using Bicep templates (with placeholder images)
    2. Builds Docker images for all services
    3. Pushes images to Azure Container Registry
    4. Updates Container Apps with real images

.PARAMETER EnvironmentName
    Name of the environment (used for resource naming). Default: "samplestore"

.PARAMETER Location
    Azure region for deployment. Default: "polandcentral"

.PARAMETER ImageTag
    Tag for container images. Default: "latest"

.PARAMETER SkipInfrastructure
    Skip infrastructure deployment (useful for image-only updates)

.PARAMETER SkipBuild
    Skip Docker build and push (useful for infrastructure-only updates)

.EXAMPLE
    .\deploy.ps1

.EXAMPLE
    .\deploy.ps1 -EnvironmentName "mystore" -Location "westeurope" -ImageTag "v1.0.0"

.EXAMPLE
    .\deploy.ps1 -SkipInfrastructure
#>

param(
    [string]$EnvironmentName = "samplestore",
    [string]$Location = "polandcentral",
    [string]$ImageTag = "latest",
    [switch]$SkipInfrastructure,
    [switch]$SkipBuild
)

$ErrorActionPreference = "Stop"

# Deployment name for tracking
$DeploymentName = "$EnvironmentName-deployment-$(Get-Date -Format 'yyyyMMdd-HHmmss')"

Write-Host "========================================" -ForegroundColor Cyan
Write-Host "SampleStore Azure Deployment" -ForegroundColor Cyan
Write-Host "========================================" -ForegroundColor Cyan
Write-Host "Environment: $EnvironmentName"
Write-Host "Location: $Location"
Write-Host "Image Tag: $ImageTag"
Write-Host "Deployment Name: $DeploymentName"
Write-Host ""

# Step 1: Verify Azure CLI login
Write-Host "Step 1: Verifying Azure CLI login..." -ForegroundColor Yellow
$account = az account show 2>$null | ConvertFrom-Json
if (-not $account) {
    Write-Host "Not logged in. Running 'az login'..." -ForegroundColor Yellow
    az login
    if ($LASTEXITCODE -ne 0) {
        Write-Error "Azure login failed"
        exit 1
    }
    $account = az account show | ConvertFrom-Json
}
Write-Host "Logged in as: $($account.user.name)" -ForegroundColor Green
Write-Host "Subscription: $($account.name)" -ForegroundColor Green
Write-Host ""

# Step 2: Deploy infrastructure with placeholder images
if (-not $SkipInfrastructure) {
    Write-Host "Step 2: Deploying infrastructure with Bicep (using placeholder images)..." -ForegroundColor Yellow
    az deployment sub create `
        --location $Location `
        --template-file infra/main.bicep `
        --parameters environmentName=$EnvironmentName location=$Location imageTag=$ImageTag usePlaceholderImage=true `
        --name $DeploymentName

    if ($LASTEXITCODE -ne 0) {
        Write-Error "Infrastructure deployment failed"
        exit 1
    }
    Write-Host "Infrastructure deployed successfully" -ForegroundColor Green
} else {
    Write-Host "Step 2: Skipping infrastructure deployment" -ForegroundColor Yellow
    # Find the latest deployment to get outputs
    $deployments = az deployment sub list --query "[?starts_with(name, '$EnvironmentName-deployment')]" -o json | ConvertFrom-Json
    if ($deployments.Count -gt 0) {
        $DeploymentName = $deployments[0].name
        Write-Host "Using existing deployment: $DeploymentName" -ForegroundColor Green
    } else {
        Write-Error "No existing deployment found. Run without -SkipInfrastructure first."
        exit 1
    }
}
Write-Host ""

# Step 3: Get deployment outputs
Write-Host "Step 3: Retrieving deployment outputs..." -ForegroundColor Yellow
$outputs = az deployment sub show --name $DeploymentName --query "properties.outputs" -o json | ConvertFrom-Json

$ACR_NAME = $outputs.AZURE_CONTAINER_REGISTRY_NAME.value
$ACR_ENDPOINT = $outputs.AZURE_CONTAINER_REGISTRY_ENDPOINT.value
$RESOURCE_GROUP = $outputs.AZURE_RESOURCE_GROUP.value
$INVENTORY_API_URL = $outputs.INVENTORY_API_URL.value
$STORE_FRONTEND_URL = $outputs.STORE_FRONTEND_URL.value
$PRODUCTS_API_URL = $outputs.PRODUCTS_API_INTERNAL_URL.value

Write-Host "ACR Name: $ACR_NAME" -ForegroundColor Green
Write-Host "ACR Endpoint: $ACR_ENDPOINT" -ForegroundColor Green
Write-Host "Resource Group: $RESOURCE_GROUP" -ForegroundColor Green
Write-Host "Inventory API URL: $INVENTORY_API_URL" -ForegroundColor Green
Write-Host "Store Frontend URL: $STORE_FRONTEND_URL" -ForegroundColor Green
Write-Host ""

if (-not $SkipBuild) {
    # Step 4: Login to ACR
    Write-Host "Step 4: Logging into Azure Container Registry..." -ForegroundColor Yellow
    az acr login --name $ACR_NAME
    if ($LASTEXITCODE -ne 0) {
        Write-Error "ACR login failed"
        exit 1
    }
    Write-Host "ACR login successful" -ForegroundColor Green
    Write-Host ""

    # Step 5: Build and push images
    Write-Host "Step 5: Building and pushing Docker images..." -ForegroundColor Yellow

    # ProductsApi
    Write-Host "Building ProductsApi..." -ForegroundColor Cyan
    docker build -f ProductsApi/Dockerfile -t "${ACR_ENDPOINT}/products-api:${ImageTag}" .
    if ($LASTEXITCODE -ne 0) {
        Write-Error "ProductsApi build failed"
        exit 1
    }
    Write-Host "Pushing ProductsApi..." -ForegroundColor Cyan
    docker push "${ACR_ENDPOINT}/products-api:${ImageTag}"
    if ($LASTEXITCODE -ne 0) {
        Write-Error "ProductsApi push failed"
        exit 1
    }
    Write-Host "ProductsApi deployed" -ForegroundColor Green

    # InventoryApi
    Write-Host "Building InventoryApi..." -ForegroundColor Cyan
    docker build -f InventoryApi/Dockerfile -t "${ACR_ENDPOINT}/inventory-api:${ImageTag}" .
    if ($LASTEXITCODE -ne 0) {
        Write-Error "InventoryApi build failed"
        exit 1
    }
    Write-Host "Pushing InventoryApi..." -ForegroundColor Cyan
    docker push "${ACR_ENDPOINT}/inventory-api:${ImageTag}"
    if ($LASTEXITCODE -ne 0) {
        Write-Error "InventoryApi push failed"
        exit 1
    }
    Write-Host "InventoryApi deployed" -ForegroundColor Green

    # StoreFrontend (with VITE_API_URL build arg)
    Write-Host "Building StoreFrontend with VITE_API_URL=$INVENTORY_API_URL..." -ForegroundColor Cyan
    docker build -f StoreFrontend/Dockerfile `
        --build-arg VITE_API_URL=$INVENTORY_API_URL `
        -t "${ACR_ENDPOINT}/store-frontend:${ImageTag}" `
        StoreFrontend/
    if ($LASTEXITCODE -ne 0) {
        Write-Error "StoreFrontend build failed"
        exit 1
    }
    Write-Host "Pushing StoreFrontend..." -ForegroundColor Cyan
    docker push "${ACR_ENDPOINT}/store-frontend:${ImageTag}"
    if ($LASTEXITCODE -ne 0) {
        Write-Error "StoreFrontend push failed"
        exit 1
    }
    Write-Host "StoreFrontend deployed" -ForegroundColor Green
    Write-Host ""

    # Step 6: Update Container Apps with real images
    Write-Host "Step 6: Updating Container Apps with real images..." -ForegroundColor Yellow

    $UpdateDeploymentName = "$EnvironmentName-update-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
    az deployment sub create `
        --location $Location `
        --template-file infra/main.bicep `
        --parameters environmentName=$EnvironmentName location=$Location imageTag=$ImageTag usePlaceholderImage=false `
        --name $UpdateDeploymentName

    if ($LASTEXITCODE -ne 0) {
        Write-Error "Container Apps update failed"
        exit 1
    }
    Write-Host "Container Apps updated with real images" -ForegroundColor Green
} else {
    Write-Host "Steps 4-6: Skipping build and push" -ForegroundColor Yellow
}
Write-Host ""

# Step 7: Verification
Write-Host "========================================" -ForegroundColor Cyan
Write-Host "Deployment Complete!" -ForegroundColor Cyan
Write-Host "========================================" -ForegroundColor Cyan
Write-Host ""
Write-Host "Application URLs:" -ForegroundColor Green
Write-Host "  Store Frontend: $STORE_FRONTEND_URL" -ForegroundColor White
Write-Host "  Inventory API:  $INVENTORY_API_URL" -ForegroundColor White
Write-Host ""
Write-Host "Health Check Commands:" -ForegroundColor Green
Write-Host "  curl $INVENTORY_API_URL/health" -ForegroundColor White
Write-Host "  curl $STORE_FRONTEND_URL" -ForegroundColor White
Write-Host ""
Write-Host "View Deployment Outputs:" -ForegroundColor Green
Write-Host "  az deployment sub show --name $DeploymentName --query 'properties.outputs'" -ForegroundColor White
