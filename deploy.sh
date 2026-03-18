#!/bin/bash
#
# SampleStore Azure Deployment Script
#
# Deploys the complete SampleStore infrastructure and applications:
# 1. Deploys Azure infrastructure using Bicep templates (with placeholder images)
# 2. Builds Docker images for all services
# 3. Pushes images to Azure Container Registry
# 4. Updates Container Apps with real images
#
# Usage:
#   ./deploy.sh [options]
#
# Options:
#   -e, --environment    Environment name (default: samplestore)
#   -l, --location       Azure region (default: polandcentral)
#   -t, --tag            Image tag (default: latest)
#   --skip-infra         Skip infrastructure deployment
#   --skip-build         Skip Docker build and push
#   -h, --help           Show this help message
#
# Examples:
#   ./deploy.sh
#   ./deploy.sh -e mystore -l westeurope -t v1.0.0
#   ./deploy.sh --skip-infra

set -e

# Default values
ENVIRONMENT_NAME="samplestore"
LOCATION="polandcentral"
IMAGE_TAG="latest"
SKIP_INFRASTRUCTURE=false
SKIP_BUILD=false

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
NC='\033[0m' # No Color

# Error handler
error_exit() {
    echo -e "${RED}Error: $1${NC}" >&2
    exit 1
}

# Parse command line arguments
while [[ $# -gt 0 ]]; do
    case $1 in
        -e|--environment)
            ENVIRONMENT_NAME="$2"
            shift 2
            ;;
        -l|--location)
            LOCATION="$2"
            shift 2
            ;;
        -t|--tag)
            IMAGE_TAG="$2"
            shift 2
            ;;
        --skip-infra)
            SKIP_INFRASTRUCTURE=true
            shift
            ;;
        --skip-build)
            SKIP_BUILD=true
            shift
            ;;
        -h|--help)
            head -30 "$0" | tail -25
            exit 0
            ;;
        *)
            echo "Unknown option: $1"
            exit 1
            ;;
    esac
done

# Deployment name for tracking
DEPLOYMENT_NAME="${ENVIRONMENT_NAME}-deployment-$(date +%Y%m%d-%H%M%S)"

echo -e "${CYAN}========================================"
echo "SampleStore Azure Deployment"
echo -e "========================================${NC}"
echo "Environment: $ENVIRONMENT_NAME"
echo "Location: $LOCATION"
echo "Image Tag: $IMAGE_TAG"
echo "Deployment Name: $DEPLOYMENT_NAME"
echo ""

# Step 1: Verify Azure CLI login
echo -e "${YELLOW}Step 1: Verifying Azure CLI login...${NC}"
if ! az account show &>/dev/null; then
    echo -e "${YELLOW}Not logged in. Running 'az login'...${NC}"
    az login || error_exit "Azure login failed"
fi
ACCOUNT_NAME=$(az account show --query "user.name" -o tsv)
SUBSCRIPTION_NAME=$(az account show --query "name" -o tsv)
echo -e "${GREEN}Logged in as: $ACCOUNT_NAME${NC}"
echo -e "${GREEN}Subscription: $SUBSCRIPTION_NAME${NC}"
echo ""

# Step 2: Deploy infrastructure with placeholder images
if [ "$SKIP_INFRASTRUCTURE" = false ]; then
    echo -e "${YELLOW}Step 2: Deploying infrastructure with Bicep (using placeholder images)...${NC}"
    az deployment sub create \
        --location "$LOCATION" \
        --template-file infra/main.bicep \
        --parameters environmentName="$ENVIRONMENT_NAME" location="$LOCATION" imageTag="$IMAGE_TAG" usePlaceholderImage=true \
        --name "$DEPLOYMENT_NAME" \
        || error_exit "Infrastructure deployment failed"
    echo -e "${GREEN}Infrastructure deployed successfully${NC}"
else
    echo -e "${YELLOW}Step 2: Skipping infrastructure deployment${NC}"
    # Find the latest deployment to get outputs
    DEPLOYMENT_NAME=$(az deployment sub list --query "[?starts_with(name, '${ENVIRONMENT_NAME}-deployment')] | [0].name" -o tsv)
    if [ -z "$DEPLOYMENT_NAME" ]; then
        error_exit "No existing deployment found. Run without --skip-infra first."
    fi
    echo -e "${GREEN}Using existing deployment: $DEPLOYMENT_NAME${NC}"
fi
echo ""

# Step 3: Get deployment outputs
echo -e "${YELLOW}Step 3: Retrieving deployment outputs...${NC}"
OUTPUTS=$(az deployment sub show --name "$DEPLOYMENT_NAME" --query "properties.outputs" -o json) \
    || error_exit "Failed to retrieve deployment outputs"

ACR_NAME=$(echo "$OUTPUTS" | jq -r '.AZURE_CONTAINER_REGISTRY_NAME.value')
ACR_ENDPOINT=$(echo "$OUTPUTS" | jq -r '.AZURE_CONTAINER_REGISTRY_ENDPOINT.value')
RESOURCE_GROUP=$(echo "$OUTPUTS" | jq -r '.AZURE_RESOURCE_GROUP.value')
INVENTORY_API_URL=$(echo "$OUTPUTS" | jq -r '.INVENTORY_API_URL.value')
STORE_FRONTEND_URL=$(echo "$OUTPUTS" | jq -r '.STORE_FRONTEND_URL.value')
PRODUCTS_API_URL=$(echo "$OUTPUTS" | jq -r '.PRODUCTS_API_INTERNAL_URL.value')

echo -e "${GREEN}ACR Name: $ACR_NAME${NC}"
echo -e "${GREEN}ACR Endpoint: $ACR_ENDPOINT${NC}"
echo -e "${GREEN}Resource Group: $RESOURCE_GROUP${NC}"
echo -e "${GREEN}Inventory API URL: $INVENTORY_API_URL${NC}"
echo -e "${GREEN}Store Frontend URL: $STORE_FRONTEND_URL${NC}"
echo ""

if [ "$SKIP_BUILD" = false ]; then
    # Step 4: Login to ACR
    echo -e "${YELLOW}Step 4: Logging into Azure Container Registry...${NC}"
    az acr login --name "$ACR_NAME" || error_exit "ACR login failed"
    echo -e "${GREEN}ACR login successful${NC}"
    echo ""

    # Step 5: Build and push images
    echo -e "${YELLOW}Step 5: Building and pushing Docker images...${NC}"

    # ProductsApi
    echo -e "${CYAN}Building ProductsApi...${NC}"
    docker build -f ProductsApi/Dockerfile -t "${ACR_ENDPOINT}/products-api:${IMAGE_TAG}" . \
        || error_exit "ProductsApi build failed"
    echo -e "${CYAN}Pushing ProductsApi...${NC}"
    docker push "${ACR_ENDPOINT}/products-api:${IMAGE_TAG}" \
        || error_exit "ProductsApi push failed"
    echo -e "${GREEN}ProductsApi deployed${NC}"

    # InventoryApi
    echo -e "${CYAN}Building InventoryApi...${NC}"
    docker build -f InventoryApi/Dockerfile -t "${ACR_ENDPOINT}/inventory-api:${IMAGE_TAG}" . \
        || error_exit "InventoryApi build failed"
    echo -e "${CYAN}Pushing InventoryApi...${NC}"
    docker push "${ACR_ENDPOINT}/inventory-api:${IMAGE_TAG}" \
        || error_exit "InventoryApi push failed"
    echo -e "${GREEN}InventoryApi deployed${NC}"

    # StoreFrontend (with VITE_API_URL build arg)
    echo -e "${CYAN}Building StoreFrontend with VITE_API_URL=$INVENTORY_API_URL...${NC}"
    docker build -f StoreFrontend/Dockerfile \
        --build-arg VITE_API_URL="$INVENTORY_API_URL" \
        -t "${ACR_ENDPOINT}/store-frontend:${IMAGE_TAG}" \
        StoreFrontend/ \
        || error_exit "StoreFrontend build failed"
    echo -e "${CYAN}Pushing StoreFrontend...${NC}"
    docker push "${ACR_ENDPOINT}/store-frontend:${IMAGE_TAG}" \
        || error_exit "StoreFrontend push failed"
    echo -e "${GREEN}StoreFrontend deployed${NC}"
    echo ""

    # Step 6: Update Container Apps with real images
    echo -e "${YELLOW}Step 6: Updating Container Apps with real images...${NC}"

    UPDATE_DEPLOYMENT_NAME="${ENVIRONMENT_NAME}-update-$(date +%Y%m%d-%H%M%S)"
    az deployment sub create \
        --location "$LOCATION" \
        --template-file infra/main.bicep \
        --parameters environmentName="$ENVIRONMENT_NAME" location="$LOCATION" imageTag="$IMAGE_TAG" usePlaceholderImage=false \
        --name "$UPDATE_DEPLOYMENT_NAME" \
        || error_exit "Container Apps update failed"

    echo -e "${GREEN}Container Apps updated with real images${NC}"
else
    echo -e "${YELLOW}Steps 4-6: Skipping build and push${NC}"
fi
echo ""

# Step 7: Verification
echo -e "${CYAN}========================================"
echo "Deployment Complete!"
echo -e "========================================${NC}"
echo ""
echo -e "${GREEN}Application URLs:${NC}"
echo "  Store Frontend: $STORE_FRONTEND_URL"
echo "  Inventory API:  $INVENTORY_API_URL"
echo ""
echo -e "${GREEN}Health Check Commands:${NC}"
echo "  curl $INVENTORY_API_URL/health"
echo "  curl $STORE_FRONTEND_URL"
echo ""
echo -e "${GREEN}View Deployment Outputs:${NC}"
echo "  az deployment sub show --name $DEPLOYMENT_NAME --query 'properties.outputs'"
