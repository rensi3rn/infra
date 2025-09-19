

docker compose down --remove-orphans
docker compose up -d localstack
docker compose ps

//to test localstack container
curl -s http://localhost:4566/_localstack/health | jq


//to start terraform
./bin/tf.sh init
./bin/tf.sh apply -auto-approve

//test hello word lamda function
curl -s "$(./bin/tf.sh output -raw invoke_url)"



//to tun serverless container ....
docker compose run --rm sls sh -lc "npm install && npm run deploy"

API_ID=$(docker exec localstack awslocal apigateway get-rest-apis --query 'items[0].id' --output text)
 
echo $API_ID

curl -s "http://localhost:4566/restapis/$API_ID/dev/_user_request_/hello?name=Rensi"