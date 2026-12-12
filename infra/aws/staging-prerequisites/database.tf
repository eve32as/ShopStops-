resource "aws_db_subnet_group" "staging" {
  name       = "shopstops-staging"
  subnet_ids = aws_subnet.private[*].id
}

resource "aws_security_group" "rds" {
  name        = "shopstops-staging-rds"
  description = "ShopStops staging PostgreSQL"
  vpc_id      = aws_vpc.staging.id
  ingress {
    from_port   = 5432
    to_port     = 5432
    protocol    = "tcp"
    cidr_blocks = [aws_vpc.staging.cidr_block]
  }
  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "aws_db_instance" "staging" {
  identifier                = "shopstops-staging"
  allocated_storage         = var.db_allocated_storage
  max_allocated_storage     = 100
  storage_type              = "gp3"
  storage_encrypted         = true
  engine                    = "postgres"
  engine_version            = "16"
  instance_class            = var.db_instance_class
  db_name                   = var.db_name
  username                  = var.db_username
  password                  = random_password.database.result
  db_subnet_group_name      = aws_db_subnet_group.staging.name
  vpc_security_group_ids    = [aws_security_group.rds.id]
  publicly_accessible       = false
  multi_az                  = false
  backup_retention_period   = 7
  deletion_protection       = true
  skip_final_snapshot       = false
  final_snapshot_identifier = "shopstops-staging-final"
}
