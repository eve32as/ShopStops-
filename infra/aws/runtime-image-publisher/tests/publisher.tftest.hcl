mock_provider "aws" {
  mock_data "aws_iam_openid_connect_provider" {
    defaults = {
      arn            = "arn:aws:iam::744135172317:oidc-provider/token.actions.githubusercontent.com"
      url            = "token.actions.githubusercontent.com"
      client_id_list = ["sts.amazonaws.com"]
    }
  }
}

run "exact_trust_and_runtime_repositories" {
  command = plan
  assert {
    condition = (
      length(jsondecode(aws_iam_role.publisher.assume_role_policy).Statement) == 1 &&
      jsondecode(aws_iam_role.publisher.assume_role_policy).Statement[0].Action == "sts:AssumeRoleWithWebIdentity" &&
      jsondecode(aws_iam_role.publisher.assume_role_policy).Statement[0].Principal.Federated == local.provider_arn &&
      jsondecode(aws_iam_role.publisher.assume_role_policy).Statement[0].Condition.StringEquals["token.actions.githubusercontent.com:aud"] == "sts.amazonaws.com" &&
      jsondecode(aws_iam_role.publisher.assume_role_policy).Statement[0].Condition.StringEquals["token.actions.githubusercontent.com:sub"] == "repo:eve32as@221094284/ShopStops-@1425234537:ref:refs/heads/main" &&
      aws_iam_role.publisher.max_session_duration == 3600
    )
    error_message = "Trust must require the exact GitHub provider, audience and immutable main-branch subject."
  }
  assert {
    condition = (
      length(jsondecode(aws_iam_role_policy.publisher.policy).Statement) == 2 &&
      toset(jsondecode(aws_iam_role_policy.publisher.policy).Statement[0].Action) == toset(["ecr:GetAuthorizationToken"]) &&
      jsondecode(aws_iam_role_policy.publisher.policy).Statement[0].Resource == "*" &&
      toset(jsondecode(aws_iam_role_policy.publisher.policy).Statement[1].Resource) == toset([
        "arn:aws:ecr:us-east-1:744135172317:repository/shopstops-api",
        "arn:aws:ecr:us-east-1:744135172317:repository/shopstops-gateway",
        "arn:aws:ecr:us-east-1:744135172317:repository/shopstops-admin",
        "arn:aws:ecr:us-east-1:744135172317:repository/shopstops-osrm",
      ]) &&
      toset(jsondecode(aws_iam_role_policy.publisher.policy).Statement[1].Action) == toset([
        "ecr:BatchCheckLayerAvailability", "ecr:BatchGetImage", "ecr:InitiateLayerUpload", "ecr:UploadLayerPart",
        "ecr:CompleteLayerUpload", "ecr:PutImage", "ecr:DescribeImages", "ecr:DescribeRepositories",
      ])
    )
    error_message = "Only ECR login and the four existing runtime repository upload/describe actions are allowed."
  }
}

run "reject_other_audience" {
  command = plan
  override_data {
    target = data.aws_iam_openid_connect_provider.github
    values = { url = "token.actions.githubusercontent.com", client_id_list = ["other-audience"] }
  }
  expect_failures = [data.aws_iam_openid_connect_provider.github]
}

run "reject_other_issuer" {
  command = plan
  override_data {
    target = data.aws_iam_openid_connect_provider.github
    values = { url = "issuer.invalid", client_id_list = ["sts.amazonaws.com"] }
  }
  expect_failures = [data.aws_iam_openid_connect_provider.github]
}