locals {
  role_name      = "shopstops-staging-migration-publisher"
  provider_arn   = "arn:aws:iam::744135172317:oidc-provider/token.actions.githubusercontent.com"
  repository_arn = "arn:aws:ecr:us-east-1:744135172317:repository/shopstops-migrate"
}

data "aws_iam_openid_connect_provider" "github" {
  arn = local.provider_arn
  lifecycle {
    postcondition {
      condition     = contains(["token.actions.githubusercontent.com", "https://token.actions.githubusercontent.com"], self.url) && contains(self.client_id_list, "sts.amazonaws.com")
      error_message = "The existing provider must be GitHub Actions with the STS audience."
    }
  }
}

resource "aws_iam_role" "publisher" {
  name                 = local.role_name
  description          = "Main-branch ShopStops staging migration image upload only; no deployment."
  max_session_duration = 3600
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Federated = data.aws_iam_openid_connect_provider.github.arn }
      Action    = "sts:AssumeRoleWithWebIdentity"
      Condition = { StringEquals = {
        "token.actions.githubusercontent.com:aud" = "sts.amazonaws.com"
        "token.actions.githubusercontent.com:sub" = "repo:eve32as@221094284/ShopStops-@1425234537:ref:refs/heads/main"
      } }
    }]
  })
}

resource "aws_iam_role_policy" "publisher" {
  name = "publish-only-staging-migration-image"
  role = aws_iam_role.publisher.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      { Sid = "RegistryLogin", Effect = "Allow", Action = ["ecr:GetAuthorizationToken"], Resource = "*" },
      {
        Sid    = "MigrationRepositoryOnly"
        Effect = "Allow"
        Action = [
          "ecr:BatchCheckLayerAvailability", "ecr:InitiateLayerUpload",
          "ecr:UploadLayerPart", "ecr:CompleteLayerUpload", "ecr:PutImage",
          "ecr:DescribeImages",
        ]
        Resource = local.repository_arn
      },
    ]
  })
}

output "publisher_role_arn" {
  value = aws_iam_role.publisher.arn
}
