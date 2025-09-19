# URL para invocar el REST API v1 en LocalStack
output "invoke_url" {
  value = "http://localhost:4566/restapis/${aws_api_gateway_rest_api.rest.id}/${aws_api_gateway_stage.prod.stage_name}/_user_request_/hello"
}

# (opcionales, útiles para debug)
output "api_id" {
  value = aws_api_gateway_rest_api.rest.id
}

output "stage_name" {
  value = aws_api_gateway_stage.prod.stage_name
}