###############################################
# Terraform + LocalStack (Docker-only)
# API Gateway REST (v1) -> Lambda (proxy)
# + EC2 (VPC/Subnet/SG/Instance opcional)
###############################################

terraform {
  required_version = ">= 1.5.0"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 5.0"
    }
    archive = {
      source  = "hashicorp/archive"
      version = ">= 2.4"
    }
  }
}

# Provider AWS apuntando a LocalStack desde dentro del contenedor
provider "aws" {
  region                      = "us-east-1"
  access_key                  = "test"
  secret_key                  = "test"
  skip_credentials_validation = true
  skip_requesting_account_id  = true
  s3_use_path_style           = true

  endpoints {
    apigateway = "http://host.docker.internal:4566"
    cloudwatch = "http://host.docker.internal:4566"
    ec2        = "http://host.docker.internal:4566"  
    iam        = "http://host.docker.internal:4566"
    lambda     = "http://host.docker.internal:4566"
    logs       = "http://host.docker.internal:4566"
    s3         = "http://host.docker.internal:4566"
    sqs        = "http://host.docker.internal:4566"
    sts        = "http://host.docker.internal:4566"
  }
}

#####################################################
# Variables de control para EC2
#####################################################
variable "enable_ec2_network" {
  type        = bool
  default     = false
  description = "Crea VPC/Subnet/IGW/RouteTable/SG en LocalStack."
}

variable "enable_ec2_instance" {
  type        = bool
  default     = false
  description = "Lanza una instancia EC2 dummy (puede requerir LocalStack Pro). Requiere enable_ec2_network=true."
}

locals {
  lambda_name = "hello"
}

#####################################################
# Empaquetado de la Lambda (toma /terraform/lambda/*)
#####################################################
data "archive_file" "lambda_zip" {
  type        = "zip"
  source_dir  = "${path.module}/lambda"
  output_path = "${path.module}/lambda.zip"
}

#####################################################
# IAM para Lambda
#####################################################
data "aws_iam_policy_document" "lambda_assume" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["lambda.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "lambda_role" {
  name               = "lambda_basic_role"
  assume_role_policy = data.aws_iam_policy_document.lambda_assume.json
}

# Logs básicos
resource "aws_iam_role_policy_attachment" "lambda_logs" {
  role       = aws_iam_role.lambda_role.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}

#####################################################
# Función Lambda
#####################################################
resource "aws_lambda_function" "hello" {
  function_name = local.lambda_name
  role          = aws_iam_role.lambda_role.arn
  runtime       = "nodejs20.x"      # si falla en tu LocalStack, cambia a "nodejs18.x"
  handler       = "index.handler"
  filename      = data.archive_file.lambda_zip.output_path
  timeout       = 10
}

#####################################################
# API Gateway REST (v1)
#####################################################
resource "aws_api_gateway_rest_api" "rest" {
  name = "my-rest-api"
}

# Recurso /hello
resource "aws_api_gateway_resource" "hello" {
  rest_api_id = aws_api_gateway_rest_api.rest.id
  parent_id   = aws_api_gateway_rest_api.rest.root_resource_id
  path_part   = "hello"
}

# Método GET /hello (sin auth)
resource "aws_api_gateway_method" "get_hello" {
  rest_api_id   = aws_api_gateway_rest_api.rest.id
  resource_id   = aws_api_gateway_resource.hello.id
  http_method   = "GET"
  authorization = "NONE"
}

# Integración proxy a Lambda
resource "aws_api_gateway_integration" "lambda_proxy" {
  rest_api_id             = aws_api_gateway_rest_api.rest.id
  resource_id             = aws_api_gateway_resource.hello.id
  http_method             = aws_api_gateway_method.get_hello.http_method
  integration_http_method = "POST"
  type                    = "AWS_PROXY"
  uri                     = aws_lambda_function.hello.invoke_arn
}

# Deployment + Stage
resource "aws_api_gateway_deployment" "dep" {
  rest_api_id = aws_api_gateway_rest_api.rest.id
  depends_on  = [aws_api_gateway_integration.lambda_proxy]
}

resource "aws_api_gateway_stage" "prod" {
  rest_api_id   = aws_api_gateway_rest_api.rest.id
  deployment_id = aws_api_gateway_deployment.dep.id
  stage_name    = "prod"
}

# Permiso para que API Gateway invoque la Lambda
resource "aws_lambda_permission" "apigw_invoke" {
  statement_id  = "AllowAPIGatewayInvoke"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.hello.function_name
  principal     = "apigateway.amazonaws.com"
  # patrón: arn:aws:execute-api:region:account:api-id/*/METHOD/resource
  source_arn    = "${aws_api_gateway_rest_api.rest.execution_arn}/*/GET/hello"
}

#####################################################
# EC2 (VPC/Subnet/IGW/Route/SG) - opcional
#####################################################

# VPC
resource "aws_vpc" "main" {
  count                = var.enable_ec2_network ? 1 : 0
  cidr_block           = "10.0.0.0/16"
  enable_dns_support   = true
  enable_dns_hostnames = true
  tags = { Name = "ls-vpc" }
}

# Subred pública
resource "aws_subnet" "public" {
  count                   = var.enable_ec2_network ? 1 : 0
  vpc_id                  = aws_vpc.main[0].id
  cidr_block              = "10.0.1.0/24"
  map_public_ip_on_launch = true
  availability_zone       = "us-east-1a"
  tags = { Name = "ls-subnet-public" }
}

# Internet Gateway
resource "aws_internet_gateway" "igw" {
  count  = var.enable_ec2_network ? 1 : 0
  vpc_id = aws_vpc.main[0].id
  tags = { Name = "ls-igw" }
}

# Route table + ruta default
resource "aws_route_table" "public" {
  count  = var.enable_ec2_network ? 1 : 0
  vpc_id = aws_vpc.main[0].id
  tags = { Name = "ls-rt-public" }
}

resource "aws_route" "default_inet" {
  count                  = var.enable_ec2_network ? 1 : 0
  route_table_id         = aws_route_table.public[0].id
  destination_cidr_block = "0.0.0.0/0"
  gateway_id             = aws_internet_gateway.igw[0].id
}

resource "aws_route_table_association" "public_a" {
  count          = var.enable_ec2_network ? 1 : 0
  subnet_id      = aws_subnet.public[0].id
  route_table_id = aws_route_table.public[0].id
}

# Security Group (SSH/HTTP)
resource "aws_security_group" "web_sg" {
  count  = var.enable_ec2_network ? 1 : 0
  name   = "ls-web-sg"
  vpc_id = aws_vpc.main[0].id

  ingress {
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  ingress {
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = { Name = "ls-web-sg" }
}

#####################################################
# EC2 Instance dummy (opcional; puede requerir Pro)
#####################################################
resource "aws_instance" "test" {
  count                       = (var.enable_ec2_network && var.enable_ec2_instance) ? 1 : 0
  ami                         = "ami-12345678"   # LocalStack acepta un AMI dummy
  instance_type               = "t3.micro"
  subnet_id                   = aws_subnet.public[0].id
  vpc_security_group_ids      = [aws_security_group.web_sg[0].id]
  associate_public_ip_address = true

  tags = { Name = "ls-ec2-test" }
}
