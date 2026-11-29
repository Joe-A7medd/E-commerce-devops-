output "master_public_ip" {
  value = aws_instance.master.public_ip
}

output "worker_public_ips" {
  value = aws_instance.worker[*].public_ip
}

output "master_private_ip" {
  value = aws_instance.master.private_ip
}

output "rds_endpoint" {
  value = aws_db_instance.postgres.address
}

output "load_balancer_dns" {
  value = aws_lb.ingress.dns_name
}

output "assets_bucket" {
  value = aws_s3_bucket.assets.id
}
