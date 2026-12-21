locals {
  repositories = toset(["shopstops-api", "shopstops-gateway", "shopstops-admin", "shopstops-osrm", "shopstops-migrate"])
}

resource "aws_ecr_repository" "service" {
  for_each             = local.repositories
  name                 = each.key
  image_tag_mutability = "IMMUTABLE"
  force_delete         = false

  image_scanning_configuration { scan_on_push = true }
  encryption_configuration { encryption_type = "AES256" }
}

resource "aws_ecr_lifecycle_policy" "service" {
  for_each   = aws_ecr_repository.service
  repository = each.value.name
  policy = jsonencode({
    rules = [{
      rulePriority = 1,
      description  = "Retain 30 untagged image manifests",
      selection = {
        tagStatus   = "untagged",
        countType   = "imageCountMoreThan",
        countNumber = 30
      },
      action = { type = "expire" }
    }]
  })
}
