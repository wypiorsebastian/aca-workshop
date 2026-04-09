INVENTORY_URL="ca-inventory-heyrinfiekoka.whitemoss-7a1646ad.polandcentral.azurecontainerapps.io"

ACR="crheyrinfiekoka.azurecr.io"


docker build   --build-arg VITE_API_URL="https://$INVENTORY_URL"   -f StoreFrontend/Dockerfile   -t $ACR/store-frontend:lab06-2   StoreFrontend

docker push $ACR/store-frontend:lab06-2

az deployment sub create   --location "polandcentral"   --template-file infra/main.bicep   --parameters environmentName="samplestore" location="polandcentral" imageTag="latest" usePlaceholderImage=false   --name "samplestore-update-$(date +%Y%m%d-%H%M%S)"

Lab 3.4
z deployment sub create   --name lab03-4-stable   --location polandcentral   --template-file infra/main.bicep   --parameters environmentName=samplestore   --parameters location=polandcentral   --parameters usePlaceholderImage=false   --parameters imageTag=latest   --parameters inventoryApiImageTag=lab03-4-v1   --parameters inventoryApiActiveRevisionsMode=Multiple   --parameters inventoryApiRevisionSuffix=stable   --parameters inventoryApiTraffic=[]




az group delete --name rg-samplestore --yes --no-wait
