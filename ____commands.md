
az deployment sub create   --location "polandcentral"   --template-file infra/main.bicep   --parameters environmentName="samplestore" location="polandcentral" imageTag="latest" usePlaceholderImage=false   --name "samplestore-update-$(date +%Y%m%d-%H%M%S)"

Lab 3.4
z deployment sub create   --name lab03-4-stable   --location polandcentral   --template-file infra/main.bicep   --parameters environmentName=samplestore   --parameters location=polandcentral   --parameters usePlaceholderImage=false   --parameters imageTag=latest   --parameters inventoryApiImageTag=lab03-4-v1   --parameters inventoryApiActiveRevisionsMode=Multiple   --parameters inventoryApiRevisionSuffix=stable   --parameters inventoryApiTraffic=[]


