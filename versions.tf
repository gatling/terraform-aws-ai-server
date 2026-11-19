terraform {
  required_version = ">= 1.5"

  required_providers {
    aws = {
      source = "hashicorp/aws"
      # 6.0 brought the `region` attribute of the aws_region data source
      version = ">= 6.0"
    }
  }
}
