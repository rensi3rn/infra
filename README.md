# Local Infra (Docker‑only): LocalStack + Terraform + API Gateway (REST v1) + Lambda (+ optional EC2)

This README lets **everyone on the team (macOS / Windows / Linux)** bring up the same local AWS-like stack **using only Docker**:
- **LocalStack** (Community Edition) to emulate AWS locally.
- **Terraform** executed **inside a container** (no Terraform install required on your machine).
- A working example: **API Gateway REST (v1) → Lambda (proxy integration)**.
- **Optional EC2 networking** (VPC/Subnet/Route/SG) and a **dummy EC2 instance** block for later experiments.

> ⚠️ **Important:** In LocalStack **Community**, `apigatewayv2` (HTTP/WebSocket APIs) is **not** supported. You’ll get a 501 error if you try. That’s why we use **API Gateway REST (v1)** here. HTTP/WS APIs require LocalStack Pro or real AWS.

---

## 0) Requirements

- **Docker Desktop** (macOS/Windows) or Docker Engine + Compose (Linux).
- **Git** (optional, to clone this repo).

You **do not** need Terraform or AWS CLI installed on your host. Everything runs in containers.

---

## 1) Project structure

```
infra-localstack/
├─ docker-compose.yml
├─ bin/
│  ├─ tf.sh         # Terraform wrapper (mac/Linux)
│  └─ tf.ps1        # Terraform wrapper (Windows PowerShell)
├─ terraform/
│  ├─ main.tf       # REST API v1 -> Lambda; optional EC2 blocks
│  ├─ outputs.tf    # Invocation URL and debug outputs
│  └─ lambda/
│     └─ index.js   # sample handler (Node 20)
└─ .tfcache/        # provider/plugin cache (created on first run)
```

Copy the file contents from the sections below if you’re bootstrapping from scratch.

---

## 2) `docker-compose.yml`

This brings up **LocalStack** and defines a utility **terraform** service we’ll run via the wrappers (`bin/tf.sh` / `bin/tf.ps1`).

```yaml
version: "3.8"

services:
  localstack:
    image: localstack/localstack:latest
    container_name: localstack
    ports:
      - "4566:4566"         # unified endpoint
      - "4510-4559:4510-4559"
    environment:
      - SERVICES=apigateway,lambda,iam,logs,cloudwatch,s3,sqs,sts,ec2
      - DEBUG=1
      - AWS_DEFAULT_REGION=us-east-1
      - LAMBDA_EXECUTOR=docker
      - HOSTNAME_EXTERNAL=localhost
    volumes:
      - /var/run/docker.sock:/var/run/docker.sock

  terraform:
    image: hashicorp/terraform:1.9
    container_name: terraform-cli
    working_dir: /work
    volumes:
      - ./terraform:/work
      - ./.tfcache:/root/.terraform.d   # local cache for provider plugins
    environment:
      - AWS_ACCESS_KEY_ID=test
      - AWS_SECRET_ACCESS_KEY=test
      - AWS_DEFAULT_REGION=us-east-1
    # macOS/Windows provide host.docker.internal; for Linux we map it to host gateway:
    extra_hosts:
      - "host.docker.internal:host-gateway"
```

**Note:** We do **not** override `entrypoint` for the `terraform` service. This allows `docker compose run terraform <cmd>` to execute the Terraform binary directly.

---

## 3) Terraform wrappers (Docker‑only)

### `bin/tf.sh` (mac/Linux)
```bash
#!/usr/bin/env bash
set -euo pipefail

# Run Terraform within the "terraform-cli" container
# Usage: ./bin/tf.sh init | plan | apply | destroy | output | taint | console | etc.

docker compose run --rm terraform "$@"
```
Make it executable:
```bash
chmod +x bin/tf.sh
```

### `bin/tf.ps1` (Windows PowerShell)
```powershell
Param([Parameter(ValueFromRemainingArguments=$true)][string[]]$Args)

docker compose run --rm terraform $Args
```

> These wrappers ensure **every Terraform command runs in Docker**, against LocalStack at `host.docker.internal:4566` as configured in `main.tf`.

---

## 4) Example code

### `terraform/lambda/index.js`
```js
// Sample Lambda (Node.js 20).
// It supports API Gateway REST v1 fields (httpMethod, path) and v2 (http.method, rawPath) just in case.
exports.handler = async (event) => {
  const name = event?.queryStringParameters?.name || "world";
  return {
    statusCode: 200,
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({
      ok: true,
      message: `Hello, ${name}!`,
      received: {
        method: event?.requestContext?.httpMethod || event?.requestContext?.http?.method,
        path: event?.path || event?.rawPath,
        query: event?.queryStringParameters || null
      }
    })
  };
};
```

### `terraform/main.tf`
```hcl
###############################################
# Terraform + LocalStack (Docker-only)
# API Gateway REST (v1) -> Lambda (proxy)
# + EC2 (VPC/Subnet/SG/Instance optional)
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

# AWS provider pointing to LocalStack from inside the container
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
    ec2        = "http://host.docker.internal:4566"  # EC2
    iam        = "http://host.docker.internal:4566"
    lambda     = "http://host.docker.internal:4566"
    logs       = "http://host.docker.internal:4566"
    s3         = "http://host.docker.internal:4566"
    sqs        = "http://host.docker.internal:4566"
    sts        = "http://host.docker.internal:4566"
  }
}

#####################################################
# Toggle flags for EC2
#####################################################
variable "enable_ec2_network" {
  type        = bool
  default     = false
  description = "Create VPC/Subnet/IGW/RouteTable/SG in LocalStack."
}

variable "enable_ec2_instance" {
  type        = bool
  default     = false
  description = "Launch a dummy EC2 instance (may require LocalStack Pro). Requires enable_ec2_network=true."
}

locals {
  lambda_name = "hello"
}

#####################################################
# Lambda packaging (zips ./terraform/lambda/*)
#####################################################
data "archive_file" "lambda_zip" {
  type        = "zip"
  source_dir  = "${path.module}/lambda"
  output_path = "${path.module}/lambda.zip"
}

#####################################################
# IAM for Lambda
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

# Basic logging (optional with LocalStack, kept for parity)
resource "aws_iam_role_policy_attachment" "lambda_logs" {
  role       = aws_iam_role.lambda_role.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}

#####################################################
# Lambda function
#####################################################
resource "aws_lambda_function" "hello" {
  function_name = local.lambda_name
  role          = aws_iam_role.lambda_role.arn
  runtime       = "nodejs20.x"      # if your LocalStack image lacks 20.x, switch to "nodejs18.x"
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

# /hello
resource "aws_api_gateway_resource" "hello" {
  rest_api_id = aws_api_gateway_rest_api.rest.id
  parent_id   = aws_api_gateway_rest_api.rest.root_resource_id
  path_part   = "hello"
}

# GET /hello (no auth)
resource "aws_api_gateway_method" "get_hello" {
  rest_api_id   = aws_api_gateway_rest_api.rest.id
  resource_id   = aws_api_gateway_resource.hello.id
  http_method   = "GET"
  authorization = "NONE"
}

# Lambda proxy integration
resource "aws_api_gateway_integration" "lambda_proxy" {
  rest_api_id             = aws_api_gateway_rest_api.rest.id
  resource_id             = aws_api_gateway_resource.hello.id
  http_method             = aws_api_gateway_method.get_hello.http_method
  integration_http_method = "POST"
  type                    = "AWS_PROXY"
  uri                     = aws_lambda_function.hello.invoke_arn
}

# Deployment + stage
resource "aws_api_gateway_deployment" "dep" {
  rest_api_id = aws_api_gateway_rest_api.rest.id
  depends_on  = [aws_api_gateway_integration.lambda_proxy]
}

resource "aws_api_gateway_stage" "prod" {
  rest_api_id   = aws_api_gateway_rest_api.rest.id
  deployment_id = aws_api_gateway_deployment.dep.id
  stage_name    = "prod"
}

# Permission: API Gateway -> Lambda
resource "aws_lambda_permission" "apigw_invoke" {
  statement_id  = "AllowAPIGatewayInvoke"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.hello.function_name
  principal     = "apigateway.amazonaws.com"
  # pattern: arn:aws:execute-api:region:account:api-id/*/METHOD/resource
  source_arn    = "${aws_api_gateway_rest_api.rest.execution_arn}/*/GET/hello"
}

#####################################################
# EC2 (VPC/Subnet/IGW/Route/SG) — optional
#####################################################

# VPC
resource "aws_vpc" "main" {
  count                = var.enable_ec2_network ? 1 : 0
  cidr_block           = "10.0.0.0/16"
  enable_dns_support   = true
  enable_dns_hostnames = true
  tags = { Name = "ls-vpc" }
}

# Public subnet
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

# Route table + default route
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
# Dummy EC2 instance (optional; may require Pro)
#####################################################
resource "aws_instance" "test" {
  count                       = (var.enable_ec2_network && var.enable_ec2_instance) ? 1 : 0
  ami                         = "ami-12345678"   # LocalStack accepts a dummy AMI
  instance_type               = "t3.micro"
  subnet_id                   = aws_subnet.public[0].id
  vpc_security_group_ids      = [aws_security_group.web_sg[0].id]
  associate_public_ip_address = true

  tags = { Name = "ls-ec2-test" }
}
```

### `terraform/outputs.tf`
```hcl
# Invocation URL for REST API v1 in LocalStack
output "invoke_url" {
  value = "http://localhost:4566/restapis/${aws_api_gateway_rest_api.rest.id}/${aws_api_gateway_stage.prod.stage_name}/_user_request_/hello"
}

# Helpful debug outputs
output "api_id" {
  value = aws_api_gateway_rest_api.rest.id
}

output "stage_name" {
  value = aws_api_gateway_stage.prod.stage_name
}
```

---

## 5) First run (step‑by‑step)

1) **Start LocalStack**
   ```bash
   docker compose up -d localstack
   ```

2) **Initialize Terraform (in container)**
   - mac/Linux:
     ```bash
     ./bin/tf.sh init
     ```
   - Windows PowerShell:
     ```powershell
     .\bin\tf.ps1 init
     ```

3) **Apply infrastructure**
   - mac/Linux:
     ```bash
     ./bin/tf.sh apply -auto-approve
     ```
   - Windows PowerShell:
     ```powershell
     .\bin\tf.ps1 apply -auto-approve
     ```

4) **Get the URL and call the API**
   - Obtain the URL:
     ```bash
     ./bin/tf.sh output -raw invoke_url
     ```
   - Test (mac/Linux):
     ```bash
     curl -sS "$(./bin/tf.sh output -raw invoke_url)"
     curl -sS --get "$(./bin/tf.sh output -raw invoke_url)" --data-urlencode 'name=Rensi'
     ```
   - Test (Windows PowerShell):
     ```powershell
     curl $(.\bin\tf.ps1 output -raw invoke_url)
     curl "$(.\bin\tf.ps1 output -raw invoke_url)?name=Rensi"
     ```

Expected response:
```json
{ "ok": true, "message": "Hello, Rensi!", "received": { ... } }
```

> Using `zsh`? Quote the URL when adding `?name=...` or use `--get --data-urlencode` to avoid globbing errors.

---

## 6) Updating the Lambda code

Edit `terraform/lambda/index.js`, then force a repackage:
```bash
./bin/tf.sh taint aws_lambda_function.hello
./bin/tf.sh apply -auto-approve
```

---

## 7) Optional EC2 (network & instance)

1) Ensure `ec2` is included in `SERVICES` (it is in the compose above).  
2) Create **network only** first:
   ```bash
   ./bin/tf.sh apply -auto-approve -var="enable_ec2_network=true"
   ```
3) (Optional) Try launching a dummy instance:
   ```bash
   ./bin/tf.sh apply -auto-approve -var="enable_ec2_network=true" -var="enable_ec2_instance=true"
   ```
> **Note:** `RunInstances` may require LocalStack **Pro**. Even if instance launch is limited, the **networking resources** (VPC/Subnet/IGW/Routes/SG) are very useful to test IaC.

---

## 8) Stop / clean up

- **Stop LocalStack**:
  ```bash
  docker compose down
  ```

- **Destroy Terraform resources**:
  ```bash
  ./bin/tf.sh destroy -auto-approve
  ```

---

## 9) Troubleshooting (FAQ)

- **`init` appears to hang**  
  Happens if the `terraform` service had a custom `entrypoint` (e.g., `tail -f`). In this setup we **do not** override it.

- **`Terraform has no command named "terraform"`**  
  The wrapper was running `terraform terraform init`. Use the wrappers shown here (no duplicate word).

- **`apigatewayv2` 501 / InternalFailure**  
  Community edition does not emulate API Gateway v2. Use REST v1 or Pro/real AWS for HTTP/WS APIs.

- **`Missing Authentication Token` on curl**  
  Double-check the path is exactly:  
  `/restapis/<apiId>/<stage>/_user_request_/hello`  
  Use the provided output to avoid typos.

- **zsh: `no matches found` with `?name=`**  
  Quote the URL or use `--get --data-urlencode`.

- **Lambda runtime not supported**  
  Switch to `runtime = "nodejs18.x"` and re-apply.

- **Edited `index.js` but no change**  
  Force repackaging with `taint` (see section 6).

---

## 10) Next steps

- Add **POST /enqueue → SQS (no Lambda)** using REST v1 + a small VTL mapping to call `SQS.SendMessage`.
- Add a **Lambda Authorizer** to validate a simple Bearer token and pass custom context to the backend.
- Explore **OpenAPI import/export** to manage your API as a contract.
- For real-time features, consider migrating to **WebSocket API** in LocalStack Pro or test directly on AWS.

---

Happy hacking! 🚀
