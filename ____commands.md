INVENTORY_URL="ca-inventory-heyrinfiekoka.whitemoss-7a1646ad.polandcentral.azurecontainerapps.io"

ACR="crheyrinfiekoka.azurecr.io"


docker build   --build-arg VITE_API_URL="https://$INVENTORY_URL"   -f StoreFrontend/Dockerfile   -t $ACR/store-frontend:lab06-2   StoreFrontend

docker push $ACR/store-frontend:lab06-2

az deployment sub create   --location "polandcentral"   --template-file infra/main.bicep   --parameters environmentName="samplestore" location="polandcentral" imageTag="latest" usePlaceholderImage=false   --name "samplestore-update-$(date +%Y%m%d-%H%M%S)"

Lab 3.4
z deployment sub create   --name lab03-4-stable   --location polandcentral   --template-file infra/main.bicep   --parameters environmentName=samplestore   --parameters location=polandcentral   --parameters usePlaceholderImage=false   --parameters imageTag=latest   --parameters inventoryApiImageTag=lab03-4-v1   --parameters inventoryApiActiveRevisionsMode=Multiple   --parameters inventoryApiRevisionSuffix=stable   --parameters inventoryApiTraffic=[]




całkowite czyszczenie:
az group delete --name rg-samplestore --yes --no-wait



steps:


ustawiamy w pliku params `sePlaceholderImage: true` bo nie mamy jeszcze opbrazów w acr
---robimy deploy
az deployment sub create \
  --name lab06-3-infra \
  --location polandcentral \
  --template-file infra/main.bicep \
  --parameters @params.json
---

teraz gdy już mamy ACR to budujemy obrazy i wypychamy je:
```
ACR=$(az acr list -g rg-samplestore --query "[0].loginServer" -o tsv)
echo "ACR: $ACR"
az acr login --name $(az acr list -g rg-samplestore --query "[0].name" -o tsv)

INVENTORY_URL=$(az containerapp list -g rg-samplestore \
  --query "[?contains(name,'inventory')].properties.configuration.ingress.fqdn" \
  -o tsv)

docker build -f ProductsApi/Dockerfile -t $ACR/products-api:lab06-3 .
docker build -f InventoryApi/Dockerfile -t $ACR/inventory-api:lab06-3 .
docker build --build-arg VITE_API_URL="https://$INVENTORY_URL" \
  -f StoreFrontend/Dockerfile -t $ACR/store-frontend:lab06-3 StoreFrontend

docker push $ACR/products-api:lab06-3
docker push $ACR/inventory-api:lab06-3
docker push $ACR/store-frontend:lab06-3

```

```Ustaw usePlaceholderImage: false i redeploy
# W params.json zmień usePlaceholderImage na false, potem:
az deployment sub create \
  --name lab06-3-apps \
  --location polandcentral \
  --template-file infra/main.bicep \
  --parameters @params.json
```


