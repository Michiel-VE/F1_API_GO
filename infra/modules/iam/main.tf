locals {
  deploy_region = "eu-north-1"

  # Refs that may assume the deploy role. Add more (e.g. a release branch) here.
  deploy_allowed_refs = ["refs/heads/main"]

  # GitHub's OIDC `sub` claim comes in two formats. Repos created (or renamed /
  # transferred) after 2026-07-15 use the immutable one; older repos keep the
  # name-based one until they opt in. Accepting both avoids a lockout either way.
  deploy_repo_name_based = "${var.github_org}/${var.github_repo}"
  deploy_repo_immutable  = "${var.github_org}@${var.github_org_id}/${var.github_repo}@${var.github_repo_id}"

  deploy_github_subjects = flatten([
    for ref in local.deploy_allowed_refs : [
      "repo:${local.deploy_repo_name_based}:ref:${ref}",
      "repo:${local.deploy_repo_immutable}:ref:${ref}",
    ]
  ])
}

# --- LAMBDA IAM ROLE ---
resource "aws_iam_role" "lambda_role" {
  name = "f1-api-lambda-role"
  assume_role_policy = jsonencode({
    Version = "2012-10-17",
    Statement = [{
      Action    = "sts:AssumeRole",
      Effect    = "Allow",
      Principal = { Service = "lambda.amazonaws.com" }
    }]
  })
}

# --- BASIC EXECUTION (CloudWatch Logs) ---
resource "aws_iam_role_policy_attachment" "lambda_basic_execution" {
  role       = aws_iam_role.lambda_role.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}

# --- SECRETS MANAGER ACCESS ---
resource "aws_iam_policy" "lambda_secret_access" {
  name = "f1-lambda-secret-access"
  policy = jsonencode({
    Version = "2012-10-17",
    Statement = [{
      Effect   = "Allow",
      Action   = ["secretsmanager:GetSecretValue"],
      Resource = var.secret_arn
    }]
  })
}

resource "aws_iam_role_policy_attachment" "attach_secret_policy" {
  role       = aws_iam_role.lambda_role.name
  policy_arn = aws_iam_policy.lambda_secret_access.arn
}

# --- ECR ACCESS ---
# NOTE: for container-image Lambdas, the image is pulled using the permissions of
# whoever creates/updates the function (the deploy role below), so this policy on
# the execution role is probably unnecessary. Kept as-is; remove once you've
# confirmed a deploy works without it.
resource "aws_iam_policy" "lambda_ecr_access" {
  name = "f1-lambda-ecr-access"
  policy = jsonencode({
    Version = "2012-10-17",
    Statement = [
      {
        Effect = "Allow",
        Action = [
          "ecr:GetDownloadUrlForLayer",
          "ecr:BatchGetImage",
          "ecr:BatchCheckLayerAvailability"
        ],
        Resource = var.ecr_repository_arn
      },
      {
        Effect   = "Allow",
        Action   = "ecr:GetAuthorizationToken",
        Resource = "*"
      }
    ]
  })
}

resource "aws_iam_role_policy_attachment" "attach_ecr_policy" {
  role       = aws_iam_role.lambda_role.name
  policy_arn = aws_iam_policy.lambda_ecr_access.arn
}

# --- GITHUB ACTIONS OIDC DEPLOYMENT ROLE ---
# The OIDC provider (aws_iam_openid_connect_provider.github) is managed by the
# root configuration, so the deploy role needs permissions for it (see below).
data "aws_iam_policy_document" "github_trust" {
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity", "sts:TagSession"]
    effect  = "Allow"

    principals {
      type        = "Federated"
      identifiers = ["arn:aws:iam::${var.aws_account_id}:oidc-provider/token.actions.githubusercontent.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }

    # Exact match on repo + ref (no wildcard), so only the listed branches of
    # this repo can assume the role.
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:sub"
      values   = local.deploy_github_subjects
    }
  }
}

resource "aws_iam_role" "github_deploy" {
  name               = "GitHubActionsF1ApiDeployRole"
  assume_role_policy = data.aws_iam_policy_document.github_trust.json
}

# --- GITHUB ACTIONS PERMISSIONS (ECR push & Terraform infrastructure management) ---
# Scoped to the f1-api resources instead of "*".
resource "aws_iam_policy" "github_deploy_policy" {
  name = "f1-github-deploy-policy"
  policy = jsonencode({
    Version = "2012-10-17",
    Statement = [
      {
        Sid      = "EcrAuthToken",
        Effect   = "Allow",
        Action   = "ecr:GetAuthorizationToken",
        Resource = "*"
      },
      {
        Sid    = "EcrRepository",
        Effect = "Allow",
        Action = [
          "ecr:CompleteLayerUpload",
          "ecr:UploadLayerPart",
          "ecr:InitiateLayerUpload",
          "ecr:BatchCheckLayerAvailability",
          "ecr:PutImage",
          "ecr:DescribeRepositories",
          "ecr:GetRepositoryPolicy",
          "ecr:ListImages",
          "ecr:BatchGetImage",
          "ecr:GetDownloadUrlForLayer",
          "ecr:ListTagsForResource",
          "ecr:TagResource",
          "ecr:UntagResource",
          "ecr:CreateRepository",
          "ecr:DeleteRepository",
          "ecr:SetRepositoryPolicy",
          "ecr:DeleteRepositoryPolicy",
          "ecr:PutImageTagMutability",
          "ecr:PutImageScanningConfiguration",
          "ecr:PutLifecyclePolicy",
          "ecr:GetLifecyclePolicy",
          "ecr:DeleteLifecyclePolicy"
        ],
        Resource = var.ecr_repository_arn
      },
      {
        Sid      = "Lambda",
        Effect   = "Allow",
        Action   = "lambda:*",
        Resource = "arn:aws:lambda:${local.deploy_region}:${var.aws_account_id}:function:f1-api-*"
      },
      {
        Sid      = "ApiGateway",
        Effect   = "Allow",
        Action   = "apigateway:*",
        Resource = [
          "arn:aws:apigateway:${local.deploy_region}::/restapis",
          "arn:aws:apigateway:${local.deploy_region}::/restapis/*",
          "arn:aws:apigateway:${local.deploy_region}::/domainnames/f1-api.michielve.be",
          "arn:aws:apigateway:${local.deploy_region}::/domainnames/f1-api.michielve.be/*",
          "arn:aws:apigateway:${local.deploy_region}::/tags/*"
        ]
      },
      {
        Sid    = "IamManageProjectRoles",
        Effect = "Allow",
        Action = [
          "iam:GetRole",
          "iam:CreateRole",
          "iam:DeleteRole",
          "iam:UpdateRole",
          "iam:UpdateAssumeRolePolicy",
          "iam:PutRolePolicy",
          "iam:DeleteRolePolicy",
          "iam:GetRolePolicy",
          "iam:ListRolePolicies",
          "iam:ListAttachedRolePolicies",
          "iam:ListInstanceProfilesForRole",
          "iam:ListRoleTags",
          "iam:TagRole",
          "iam:UntagRole"
        ],
        Resource = [
          aws_iam_role.lambda_role.arn,
          aws_iam_role.github_deploy.arn
        ]
      },
      {
        # Can only attach the AWS basic-execution policy or this project's own
        # f1-* policies, not e.g. AdministratorAccess.
        Sid    = "IamAttachApprovedPolicies",
        Effect = "Allow",
        Action = [
          "iam:AttachRolePolicy",
          "iam:DetachRolePolicy"
        ],
        Resource = [
          aws_iam_role.lambda_role.arn,
          aws_iam_role.github_deploy.arn
        ],
        Condition = {
          ArnLike = {
            "iam:PolicyARN" = [
              "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole",
              "arn:aws:iam::${var.aws_account_id}:policy/f1-*"
            ]
          }
        }
      },
      {
        Sid    = "IamManageProjectPolicies",
        Effect = "Allow",
        Action = [
          "iam:CreatePolicy",
          "iam:DeletePolicy",
          "iam:GetPolicy",
          "iam:GetPolicyVersion",
          "iam:ListPolicyVersions",
          "iam:ListPolicyTags",
          "iam:ListEntitiesForPolicy",
          "iam:CreatePolicyVersion",
          "iam:DeletePolicyVersion",
          "iam:TagPolicy",
          "iam:UntagPolicy"
        ],
        Resource = "arn:aws:iam::${var.aws_account_id}:policy/f1-*"
      },
      {
        Sid    = "OidcProvider",
        Effect = "Allow",
        Action = [
          "iam:GetOpenIDConnectProvider",
          "iam:CreateOpenIDConnectProvider",
          "iam:DeleteOpenIDConnectProvider",
          "iam:UpdateOpenIDConnectProviderThumbprint",
          "iam:AddClientIDToOpenIDConnectProvider",
          "iam:RemoveClientIDFromOpenIDConnectProvider",
          "iam:TagOpenIDConnectProvider",
          "iam:UntagOpenIDConnectProvider",
          "iam:ListOpenIDConnectProviderTags"
        ],
        Resource = "arn:aws:iam::${var.aws_account_id}:oidc-provider/token.actions.githubusercontent.com"
      },
      {
        Sid      = "PassLambdaRoleToLambda",
        Effect   = "Allow",
        Action   = "iam:PassRole",
        Resource = aws_iam_role.lambda_role.arn,
        Condition = {
          StringEquals = { "iam:PassedToService" = "lambda.amazonaws.com" }
        }
      },
      {
        # Terraform manages the secret and its version (module.secrets), so the
        # deploy role needs full lifecycle access, scoped to f1-api/* secrets.
        Sid    = "SecretsManagerManage",
        Effect = "Allow",
        Action = [
          "secretsmanager:CreateSecret",
          "secretsmanager:DeleteSecret",
          "secretsmanager:RestoreSecret",
          "secretsmanager:DescribeSecret",
          "secretsmanager:GetSecretValue",
          "secretsmanager:PutSecretValue",
          "secretsmanager:UpdateSecret",
          "secretsmanager:UpdateSecretVersionStage",
          "secretsmanager:ListSecretVersionIds",
          "secretsmanager:GetResourcePolicy",
          "secretsmanager:PutResourcePolicy",
          "secretsmanager:DeleteResourcePolicy",
          "secretsmanager:TagResource",
          "secretsmanager:UntagResource"
        ],
        Resource = "arn:aws:secretsmanager:${local.deploy_region}:${var.aws_account_id}:secret:f1-api/*"
      },
      {
        Sid      = "LogsDescribe",
        Effect   = "Allow",
        Action   = "logs:DescribeLogGroups",
        Resource = "*"
      },
      {
        Sid    = "LogGroups",
        Effect = "Allow",
        Action = [
          "logs:CreateLogGroup",
          "logs:DeleteLogGroup",
          "logs:PutRetentionPolicy",
          "logs:DeleteRetentionPolicy",
          "logs:TagLogGroup",
          "logs:ListTagsLogGroup",
          "logs:TagResource",
          "logs:UntagResource",
          "logs:ListTagsForResource"
        ],
        Resource = [
          "arn:aws:logs:${local.deploy_region}:${var.aws_account_id}:log-group:/aws/lambda/f1-api-*",
          "arn:aws:logs:${local.deploy_region}:${var.aws_account_id}:log-group:/aws/lambda/f1-api-*:*"
        ]
      },
      {
        Sid    = "EventBridgeRules",
        Effect = "Allow",
        Action = [
          "events:PutRule",
          "events:DeleteRule",
          "events:DescribeRule",
          "events:PutTargets",
          "events:RemoveTargets",
          "events:ListTargetsByRule",
          "events:EnableRule",
          "events:DisableRule",
          "events:TagResource",
          "events:UntagResource",
          "events:ListTagsForResource"
        ],
        Resource = "arn:aws:events:${local.deploy_region}:${var.aws_account_id}:rule/f1-api-*"
      },
      {
        Sid    = "TerraformStateBucket",
        Effect = "Allow",
        Action = [
          "s3:GetObject",
          "s3:PutObject",
          "s3:DeleteObject",
          "s3:ListBucket"
        ],
        Resource = [
          "arn:aws:s3:::f1-api-tfstate",
          "arn:aws:s3:::f1-api-tfstate/*"
        ]
      },
      {
        # Only needed while the backend uses DynamoDB locking (dynamodb_table).
        # Drop it after switching the backend to use_lockfile.
        Sid    = "TerraformStateLock",
        Effect = "Allow",
        Action = [
          "dynamodb:DescribeTable",
          "dynamodb:GetItem",
          "dynamodb:PutItem",
          "dynamodb:DeleteItem"
        ],
        Resource = "arn:aws:dynamodb:${local.deploy_region}:${var.aws_account_id}:table/f1-api-tf-lock"
      }
    ]
  })
}

resource "aws_iam_role_policy_attachment" "attach_github_deploy" {
  role       = aws_iam_role.github_deploy.name
  policy_arn = aws_iam_policy.github_deploy_policy.arn
}