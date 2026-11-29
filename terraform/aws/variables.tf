variable "aws_region" {
  type    = string
  default = "eu-central-1"
}

variable "project_name" {
  type    = string
  default = "nova-ecommerce"
}

variable "instance_type" {
  type    = string
  default = "t3.medium"
}

variable "ssh_key_name" {
  type        = string
  description = "Existing EC2 key pair name."
}

variable "ssh_allowed_cidr" {
  type        = string
  description = "CIDR allowed to SSH to the nodes and access Jenkins."
}

variable "kubernetes_api_allowed_cidr" {
  type        = string
  default     = "0.0.0.0/0"
  description = "Restrict this to the CI/admin network in production."
}

variable "db_name" {
  type    = string
  default = "ecommerce"
}

variable "db_username" {
  type    = string
  default = "ecommerce"
}

variable "db_password" {
  type      = string
  sensitive = true
}

variable "db_instance_class" {
  type    = string
  default = "db.t3.micro"
}

variable "dockerhub_namespace" {
  type    = string
  default = "yousefzz/nova-ecommerce"
}
