locals {
  api_domain_name      = "f1-api.michielve.be"
  api_certificate_arn  = "arn:aws:acm:eu-north-1:633620335077:certificate/7ce49964-55ed-435d-9ea5-5e6ccd9cdca3"
  api_cors_origin      = "'https://f1.michielve.be'"
  api_cors_headers     = "'Authorization, Content-Type, X-Requested-With, Accept, Origin'"
  api_cors_methods     = "'GET, POST, PUT, DELETE, OPTIONS'"
}

# ---------------------------------------------------------------------------
# REST API + resources
# ---------------------------------------------------------------------------

resource "aws_api_gateway_rest_api" "f1_api" {
  name               = "f1-api-gateway"
  endpoint_configuration { types = ["REGIONAL"] }
  binary_media_types = ["*/*"]

  security_policy      = "SecurityPolicy_TLS13_1_3_2025_09"
  endpoint_access_mode = "STRICT"
}

resource "aws_api_gateway_resource" "api" {
  rest_api_id = aws_api_gateway_rest_api.f1_api.id
  parent_id   = aws_api_gateway_rest_api.f1_api.root_resource_id
  path_part   = "api"
}

resource "aws_api_gateway_resource" "v1" {
  rest_api_id = aws_api_gateway_rest_api.f1_api.id
  parent_id   = aws_api_gateway_resource.api.id
  path_part   = "v1"
}

resource "aws_api_gateway_resource" "v1_proxy" {
  rest_api_id = aws_api_gateway_rest_api.f1_api.id
  parent_id   = aws_api_gateway_resource.v1.id
  path_part   = "{proxy+}"
}

# /login is only a parent for /login/oauth2/{proxy+}; the bare /login method was
# removed because the Go router has no /login route.
resource "aws_api_gateway_resource" "login" {
  rest_api_id = aws_api_gateway_rest_api.f1_api.id
  parent_id   = aws_api_gateway_rest_api.f1_api.root_resource_id
  path_part   = "login"
}

resource "aws_api_gateway_resource" "login_oauth2" {
  rest_api_id = aws_api_gateway_rest_api.f1_api.id
  parent_id   = aws_api_gateway_resource.login.id
  path_part   = "oauth2"
}

resource "aws_api_gateway_resource" "login_oauth2_proxy" {
  rest_api_id = aws_api_gateway_rest_api.f1_api.id
  parent_id   = aws_api_gateway_resource.login_oauth2.id
  path_part   = "{proxy+}"
}

resource "aws_api_gateway_resource" "root_oauth2" {
  rest_api_id = aws_api_gateway_rest_api.f1_api.id
  parent_id   = aws_api_gateway_rest_api.f1_api.root_resource_id
  path_part   = "oauth2"
}

resource "aws_api_gateway_resource" "root_oauth2_proxy" {
  rest_api_id = aws_api_gateway_rest_api.f1_api.id
  parent_id   = aws_api_gateway_resource.root_oauth2.id
  path_part   = "{proxy+}"
}

# ---------------------------------------------------------------------------
# Methods + Lambda proxy integrations
# ---------------------------------------------------------------------------

resource "aws_api_gateway_method" "v1_proxy_any" {
  rest_api_id   = aws_api_gateway_rest_api.f1_api.id
  resource_id   = aws_api_gateway_resource.v1_proxy.id
  http_method   = "ANY"
  authorization = "NONE"
}

resource "aws_api_gateway_integration" "v1_proxy_int" {
  rest_api_id             = aws_api_gateway_rest_api.f1_api.id
  resource_id             = aws_api_gateway_resource.v1_proxy.id
  http_method             = aws_api_gateway_method.v1_proxy_any.http_method
  integration_http_method = "POST"
  type                    = "AWS_PROXY"
  uri                     = var.lambda_alias_invoke_arn
}

resource "aws_api_gateway_method" "login_oauth_proxy_any" {
  rest_api_id   = aws_api_gateway_rest_api.f1_api.id
  resource_id   = aws_api_gateway_resource.login_oauth2_proxy.id
  http_method   = "ANY"
  authorization = "NONE"
}

resource "aws_api_gateway_integration" "login_oauth_proxy_int" {
  rest_api_id             = aws_api_gateway_rest_api.f1_api.id
  resource_id             = aws_api_gateway_resource.login_oauth2_proxy.id
  http_method             = aws_api_gateway_method.login_oauth_proxy_any.http_method
  integration_http_method = "POST"
  type                    = "AWS_PROXY"
  uri                     = var.lambda_alias_invoke_arn
}

resource "aws_api_gateway_method" "root_oauth_proxy_any" {
  rest_api_id   = aws_api_gateway_rest_api.f1_api.id
  resource_id   = aws_api_gateway_resource.root_oauth2_proxy.id
  http_method   = "ANY"
  authorization = "NONE"
}

resource "aws_api_gateway_integration" "root_oauth_proxy_int" {
  rest_api_id             = aws_api_gateway_rest_api.f1_api.id
  resource_id             = aws_api_gateway_resource.root_oauth2_proxy.id
  http_method             = aws_api_gateway_method.root_oauth_proxy_any.http_method
  integration_http_method = "POST"
  type                    = "AWS_PROXY"
  uri                     = var.lambda_alias_invoke_arn
}

# ---------------------------------------------------------------------------
# Gateway-generated errors (CORS headers so the browser can read them).
# The old 401/403/404 blocks were removed: there is no authorizer, 401s come from
# the Go app, and DEFAULT_4XX already covers everything the gateway itself emits.
# ---------------------------------------------------------------------------

resource "aws_api_gateway_gateway_response" "default_4xx" {
  rest_api_id   = aws_api_gateway_rest_api.f1_api.id
  response_type = "DEFAULT_4XX"

  response_parameters = {
    "gatewayresponse.header.Access-Control-Allow-Origin"      = local.api_cors_origin
    "gatewayresponse.header.Access-Control-Allow-Credentials" = "'true'"
    "gatewayresponse.header.Access-Control-Allow-Headers"     = local.api_cors_headers
    "gatewayresponse.header.Access-Control-Allow-Methods"     = local.api_cors_methods
  }

  # Keep AWS's default JSON body; without this the provider plans to remove it.
  response_templates = {
    "application/json" = "{\"message\":$context.error.messageString}"
  }
}

resource "aws_api_gateway_gateway_response" "default_5xx" {
  rest_api_id   = aws_api_gateway_rest_api.f1_api.id
  response_type = "DEFAULT_5XX"

  response_parameters = {
    "gatewayresponse.header.Access-Control-Allow-Origin"      = local.api_cors_origin
    "gatewayresponse.header.Access-Control-Allow-Credentials" = "'true'"
    "gatewayresponse.header.Access-Control-Allow-Headers"     = local.api_cors_headers
    "gatewayresponse.header.Access-Control-Allow-Methods"     = local.api_cors_methods
  }

  # Keep AWS's default JSON body; without this the provider plans to remove it.
  response_templates = {
    "application/json" = "{\"message\":$context.error.messageString}"
  }
}

# ---------------------------------------------------------------------------
# Lambda permission
# ---------------------------------------------------------------------------

resource "aws_lambda_permission" "allow_api_gateway" {
  action        = "lambda:InvokeFunction"
  # Split the alias ARN into function ARN + qualifier. Passing the alias ARN as
  # function_name makes the provider see a diff on every plan (forces replacement,
  # which briefly removes API Gateway's permission to invoke the Lambda).
  function_name = join(":", slice(split(":", var.lambda_alias_arn), 0, 7))
  qualifier     = split(":", var.lambda_alias_arn)[7]
  principal     = "apigateway.amazonaws.com"
  source_arn    = "${aws_api_gateway_rest_api.f1_api.execution_arn}/*/*"
}

# ---------------------------------------------------------------------------
# Deployment + stage
# ---------------------------------------------------------------------------

resource "aws_api_gateway_deployment" "f1_api_deployment" {
  rest_api_id = aws_api_gateway_rest_api.f1_api.id

  # Hash the full resource definitions (not just their ids), so changing any
  # method, integration, resource or gateway response triggers a redeploy.
  # The references also give Terraform the dependency ordering, so no explicit
  # depends_on is needed.
  triggers = {
    redeployment = sha1(jsonencode([
      aws_api_gateway_rest_api.f1_api,
      aws_api_gateway_resource.api,
      aws_api_gateway_resource.v1,
      aws_api_gateway_resource.v1_proxy,
      aws_api_gateway_resource.login,
      aws_api_gateway_resource.login_oauth2,
      aws_api_gateway_resource.login_oauth2_proxy,
      aws_api_gateway_resource.root_oauth2,
      aws_api_gateway_resource.root_oauth2_proxy,
      aws_api_gateway_method.v1_proxy_any,
      aws_api_gateway_method.login_oauth_proxy_any,
      aws_api_gateway_method.root_oauth_proxy_any,
      aws_api_gateway_integration.v1_proxy_int,
      aws_api_gateway_integration.login_oauth_proxy_int,
      aws_api_gateway_integration.root_oauth_proxy_int,
      aws_api_gateway_gateway_response.default_4xx,
      aws_api_gateway_gateway_response.default_5xx,
      aws_api_gateway_gateway_response.throttled_429,
    ]))
  }

  lifecycle { create_before_destroy = true }
}

resource "aws_api_gateway_stage" "prod" {
  deployment_id = aws_api_gateway_deployment.f1_api_deployment.id
  rest_api_id   = aws_api_gateway_rest_api.f1_api.id
  stage_name    = "prod"
}

# Stage-wide throttling and the 429 gateway response live in throttling.tf.

# ---------------------------------------------------------------------------
# Custom domain (previously created by hand, now adopted via import blocks).
# After the first successful apply the two import blocks can be deleted.
# ---------------------------------------------------------------------------

import {
  to = aws_api_gateway_domain_name.api
  id = local.api_domain_name
}

import {
  to = aws_api_gateway_base_path_mapping.api
  id = "${local.api_domain_name}/" # empty base path; if rejected try "${local.api_domain_name}/(none)"
}

resource "aws_api_gateway_domain_name" "api" {
  domain_name              = local.api_domain_name
  regional_certificate_arn = local.api_certificate_arn
  security_policy          = "SecurityPolicy_TLS13_1_3_2025_09"
  endpoint_access_mode     = "STRICT"

  endpoint_configuration {
    types = ["REGIONAL"]
  }

  lifecycle { prevent_destroy = true }
}

resource "aws_api_gateway_base_path_mapping" "api" {
  domain_name = aws_api_gateway_domain_name.api.domain_name
  api_id      = aws_api_gateway_rest_api.f1_api.id
  stage_name  = aws_api_gateway_stage.prod.stage_name

  lifecycle { prevent_destroy = true }
}