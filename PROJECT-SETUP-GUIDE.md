# Nova Ecommerce: End-to-End Deployment Guide

This guide explains how to build, provision, deploy, monitor, update, roll back,
and clean up the Nova Ecommerce project from a clean workstation.

The implementation covers the requirements shown in the supplied architecture
image: Dockerized microservices, CI/CD, Kubernetes, Ansible, Prometheus,
Grafana, Nginx Ingress, Terraform, AWS EC2/RDS/S3/ELB, rollback, and Git.

## 1. Architecture

The application has six application services and a PostgreSQL database for local
development.

| Service | Source | Port | Responsibility |
| --- | --- | ---: | --- |
| web | services/web | 80 | React/Vite frontend served by Nginx |
| product | services/product | 8000 | Product API |
| user | services/user | 8000 | Authentication and users |
| order | services/order | 8000 | Orders |
| payment | services/payment | 8000 | Payments |
| search | services/search | 8000 | Product search |
| database | PostgreSQL 16 | 5432 | Local database only |

Production traffic flows through an AWS Application Load Balancer, the Nginx
Ingress NodePort, and then the Kubernetes Services:

~~~text
Internet
   |
AWS Application Load Balancer
   |
Nginx Ingress NodePort 30080
   |
K3s: 1 master + 2 workers
   |-- web
   |-- user, product, order, payment, search
   |-- Prometheus and Grafana
   |
Private RDS PostgreSQL
   |
S3 assets bucket
~~~

Production uses RDS instead of the local PostgreSQL Deployment. The local
database manifests remain available for development and testing.

## 2. Repository resources

- services/ contains the application source and Dockerfiles.
- docker-compose.yml defines the local development stack.
- k8s/ contains Kubernetes resources.
- terraform/aws/ creates AWS infrastructure.
- ansible/site.yml installs K3s, Jenkins, Docker, Helm, Nginx Ingress,
  Prometheus, and Grafana.
- Jenkinsfile builds, pushes, deploys, verifies, and rolls back releases.
- Vagrantfile creates an optional local Ubuntu VM.
- DEPLOYMENT.md contains a shorter deployment checklist.

The main files are:

- [docker-compose.yml](./docker-compose.yml)
- [Jenkinsfile](./Jenkinsfile)
- [terraform/aws/](./terraform/aws/)
- [ansible/site.yml](./ansible/site.yml)
- [k8s/](./k8s/)

## 3. Prerequisites

Install or configure:

- Git
- AWS CLI
- Terraform 1.6 or newer
- Ansible
- OpenSSH
- Docker Desktop or Docker Engine
- kubectl
- An existing EC2 key pair in the target AWS region

Configure AWS credentials:

~~~bash
aws configure
aws sts get-caller-identity
~~~

The AWS identity must be allowed to create VPC networking, EC2 instances,
security groups, RDS, S3, and an Application Load Balancer.

## 4. Run locally with Docker Compose

Create a local environment file in the repository root. Do not commit it:

~~~dotenv
POSTGRES_USER=ecommerce
POSTGRES_PASSWORD=replace-with-a-local-password
POSTGRES_DB=ecommerce
JWT_SECRET=replace-with-a-long-random-value
~~~

Validate and start:

~~~bash
docker compose config
docker compose up --build
~~~

Open the frontend at http://localhost:8080.

The web application uses same-origin API paths:

- /api/user
- /api/order
- /api/payment
- /api/search

The production Nginx configuration proxies those paths to internal services.
Vite development proxies the same paths to the local Compose ports.

Stop the stack:

~~~bash
docker compose down
~~~

Delete local database data only when intentional:

~~~bash
docker compose down -v
~~~

## 5. Build all Docker images

Build the six application images:

~~~bash
docker build -t yousefzz/nova-ecommerce:web-local services/web
docker build -t yousefzz/nova-ecommerce:product-local services/product
docker build -t yousefzz/nova-ecommerce:user-local services/user
docker build -t yousefzz/nova-ecommerce:order-local services/order
docker build -t yousefzz/nova-ecommerce:payment-local services/payment
docker build -t yousefzz/nova-ecommerce:search-local services/search
~~~

The pipeline publishes service tags in this format:

~~~text
yousefzz/nova-ecommerce:web-<build-number>
yousefzz/nova-ecommerce:product-<build-number>
yousefzz/nova-ecommerce:user-<build-number>
yousefzz/nova-ecommerce:order-<build-number>
yousefzz/nova-ecommerce:payment-<build-number>
yousefzz/nova-ecommerce:search-<build-number>
~~~

This guide assumes the Docker Hub repository uses one repository with
service-specific tags. If the referenced Docker Hub repository uses different
tag names, update REGISTRY and the image commands in Jenkinsfile.

## 6. Optional Vagrant Ubuntu VM

Vagrantfile creates an Ubuntu 22.04 VM with:

- 2 CPUs
- 4 GB RAM
- Private IP 192.168.56.10
- Repository mounted at /vagrant/ecommerce-project

Start it:

~~~bash
vagrant up
vagrant ssh
cd /vagrant/ecommerce-project
~~~

This VM is for local Linux tooling. It is not the production AWS cluster.

## 7. AWS resources created by Terraform

The files under terraform/aws create:

| Resource | Purpose |
| --- | --- |
| VPC 10.42.0.0/16 | Project network |
| Two public subnets | EC2 nodes and public ALB |
| Two private subnets | RDS subnet group |
| Internet gateway and route table | Public node egress |
| One EC2 master | K3s control plane and Jenkins |
| Two EC2 workers | K3s workloads |
| PostgreSQL 16 RDS | Production database |
| S3 bucket | Asset/object storage foundation |
| Application Load Balancer | Public entry point |
| Node, ALB, and RDS security groups | Network control |

The nodes are public so they can bootstrap without a NAT gateway. RDS is private
and accepts PostgreSQL traffic only from the node security group.

For production, consider private nodes behind SSM or a bastion, a NAT gateway,
an ACM certificate, RDS backups, deletion protection, encrypted remote
Terraform state, and an EC2 IAM role for S3 access.

## 8. Provision AWS with Terraform

Create the variables file:

~~~bash
cd terraform/aws
cp terraform.tfvars.example terraform.tfvars
~~~

Edit it:

~~~hcl
aws_region                  = "eu-central-1"
ssh_key_name                = "your-existing-ec2-keypair"
ssh_allowed_cidr            = "YOUR_PUBLIC_IP/32"
kubernetes_api_allowed_cidr = "YOUR_PUBLIC_IP/32"
db_password                 = "strong-rds-password"
~~~

The Kubernetes API CIDR must be restricted before production. Never commit
terraform.tfvars, private keys, or passwords.

Run Terraform:

~~~bash
terraform init
terraform fmt -check
terraform validate
terraform plan
terraform apply
~~~

Save the outputs:

~~~bash
terraform output master_public_ip
terraform output worker_public_ips
terraform output master_private_ip
terraform output rds_endpoint
terraform output load_balancer_dns
terraform output assets_bucket
~~~

The RDS output is a hostname. The application combines it with the database
credentials to form a PostgreSQL connection URL.

## 9. Prepare the Ansible inventory

Copy the example:

~~~bash
cp ansible/inventory.ini.example ansible/inventory.ini
~~~

Fill it using the Terraform outputs. Use public IPs for SSH and private IPs for
K3s node communication:

~~~ini
[master]
master ansible_host=MASTER_PUBLIC_IP node_ip=MASTER_PRIVATE_IP

[workers]
worker1 ansible_host=WORKER1_PUBLIC_IP node_ip=WORKER1_PRIVATE_IP
worker2 ansible_host=WORKER2_PUBLIC_IP node_ip=WORKER2_PRIVATE_IP

[all:vars]
ansible_user=ubuntu
ansible_ssh_private_key_file=~/.ssh/your-ec2-key.pem
ansible_python_interpreter=/usr/bin/python3
~~~

Test SSH and Ansible:

~~~bash
ansible -i ansible/inventory.ini all -m ping
~~~

## 10. Install K3s, Jenkins, Ingress, and monitoring

Run:

~~~bash
ansible-playbook -i ansible/inventory.ini ansible/site.yml
~~~

The playbook:

1. Installs curl, Git, jq, unzip, iSCSI, and Docker.
2. Disables swap on every node.
3. Installs one K3s server with bundled Traefik disabled.
4. Reads the K3s server join token.
5. Installs K3s agents on both workers.
6. Installs Java 17 and Jenkins on the master.
7. Copies the K3s kubeconfig to Jenkins.
8. Installs Helm.
9. Installs ingress-nginx with HTTP NodePort 30080 and HTTPS NodePort 30443.
10. Installs kube-prometheus-stack in the monitoring namespace.
11. Exposes Grafana as NodePort 30030.

Check the cluster:

~~~bash
ssh ubuntu@MASTER_PUBLIC_IP
sudo kubectl get nodes -o wide
sudo kubectl get pods --all-namespaces
~~~

Expected result: one control-plane node and two worker nodes in Ready state.

## 11. Configure Jenkins

Get the initial password:

~~~bash
ssh ubuntu@MASTER_PUBLIC_IP \
  'sudo cat /var/lib/jenkins/secrets/initialAdminPassword'
~~~

Open Jenkins from the permitted administrator network:

~~~text
http://MASTER_PUBLIC_IP:8080
~~~

Install the recommended plugins plus Pipeline, Git, Credentials Binding,
Docker Pipeline, and Kubernetes CLI support.

Create these credentials with the exact IDs used by Jenkinsfile:

| ID | Type | Value |
| --- | --- | --- |
| dockerhub | Username/password | Docker Hub account and access token |
| ecommerce-kubeconfig | Secret file | K3s kubeconfig |
| rds-host | Secret text | Terraform rds_endpoint output |
| postgres-user | Secret text | RDS username |
| postgres-password | Secret text | RDS password |
| postgres-db | Secret text | Usually ecommerce |
| jwt-secret | Secret text | Long random JWT secret |

Create a Pipeline job connected to Git and set its script path to Jenkinsfile.

The Ansible playbook adds Jenkins to the Docker group. Restart Jenkins after
the first installation if needed:

~~~bash
sudo systemctl restart jenkins
~~~

## 12. Jenkins pipeline behavior

Jenkinsfile performs these stages:

1. Checkout source.
2. Build web, product, user, order, payment, and search images.
3. Log in to Docker Hub with the dockerhub credential.
4. Push build-number tags.
5. Create or update the ecommerce-secrets Kubernetes Secret.
6. Apply application Deployments, Services, and Ingress.
7. Set each Deployment to the current image tag.
8. Wait for all rollouts.
9. On failure, attempt rollout undo for each service.
10. Remove unused Docker layers.

The pipeline intentionally does not apply the local PostgreSQL files
k8s/02-postgres-storage.yaml and k8s/03-database.yaml. Production uses RDS.

## 13. Kubernetes resources

The Kubernetes directory contains:

| File | Resource |
| --- | --- |
| 00-namespace.yaml | ecommerce namespace |
| 01-secrets.yaml | Development placeholder Secret |
| 02-postgres-storage.yaml | Local PostgreSQL PVC |
| 03-database.yaml | Local PostgreSQL Deployment and Service |
| 04-product.yaml | Product Deployment and Service |
| 05-user.yaml | User Deployment and Service |
| 06-order.yaml | Order Deployment and Service |
| 07-payment.yaml | Payment Deployment and Service |
| 08-search.yaml | Search Deployment and Service |
| 09-web.yaml | Web Deployment and Service |
| 10-ingress.yaml | Nginx Ingress routing |

Apply application resources manually for testing:

~~~bash
kubectl apply -f k8s/00-namespace.yaml
kubectl apply -f k8s/01-secrets.yaml
kubectl apply -f k8s/04-product.yaml
kubectl apply -f k8s/05-user.yaml
kubectl apply -f k8s/06-order.yaml
kubectl apply -f k8s/07-payment.yaml
kubectl apply -f k8s/08-search.yaml
kubectl apply -f k8s/09-web.yaml
kubectl apply -f k8s/10-ingress.yaml
~~~

Do not use the placeholder Secret for production. Create it from a secure
environment or let Jenkins create it:

~~~bash
kubectl -n ecommerce create secret generic ecommerce-secrets \
  --from-literal=POSTGRES_HOST="$RDS_HOST" \
  --from-literal=POSTGRES_USER="$POSTGRES_USER" \
  --from-literal=POSTGRES_PASSWORD="$POSTGRES_PASSWORD" \
  --from-literal=POSTGRES_DB="$POSTGRES_DB" \
  --from-literal=JWT_SECRET="$JWT_SECRET" \
  --dry-run=client -o yaml | kubectl apply -f -
~~~

The user, order, and payment services read the RDS connection components from
the Secret. Internal service-to-service calls use Kubernetes DNS names such as
user:8000, order:8000, and product:8000.

## 14. RDS operation

RDS replaces the local database container in production. The effective URL is:

~~~text
postgresql://USER:PASSWORD@RDS_ENDPOINT:5432/DATABASE
~~~

Before the first deployment, verify that the RDS security group allows port 5432
from the K3s node security group:

~~~bash
getent hosts RDS_ENDPOINT
nc -vz RDS_ENDPOINT 5432
~~~

Do not make RDS public to solve a networking problem. Fix VPC routes and
security groups instead.

The repository does not include a database migration framework. Confirm that
the application startup code creates or migrates its tables, or add a
migration step before production rollout.

## 15. Nginx Ingress and ELB

10-ingress.yaml routes:

| Path | Service |
| --- | --- |
| / | web:8080 |
| /api/user | user:8000 |
| /api/order | order:8000 |
| /api/payment | payment:8000 |
| /api/search | search:8000 |

Terraform creates an ALB listener on port 80 and forwards to K3s NodePort 30080.
Nginx Ingress then routes traffic to the Kubernetes Services.

Change ecommerce.example.com in 10-ingress.yaml to the real hostname. Add a
Route 53 record pointing to the Terraform load_balancer_dns output.

The current Terraform configuration provides HTTP only. For HTTPS, create an
ACM certificate, validate it with Route 53, add an HTTPS listener on port 443,
and redirect HTTP to HTTPS.

## 16. Monitoring

Prometheus and Grafana are installed in the monitoring namespace:

~~~bash
kubectl -n monitoring get pods
kubectl -n monitoring get svc
~~~

Grafana uses NodePort 30030 in the current Ansible configuration. Keep it
private behind a VPN or restricted security group.

Recommended dashboards cover node CPU/memory, filesystem, K3s health, pod
restarts, ingress latency/errors, application latency, and RDS metrics.

The current application services do not expose custom Prometheus metrics. Add
metrics endpoints before creating detailed service-level alerts.

## 17. Verification

Check nodes and workloads:

~~~bash
kubectl get nodes -o wide
kubectl -n ecommerce get deployments
kubectl -n ecommerce get pods -o wide
kubectl -n ecommerce get services
kubectl -n ecommerce get ingress
~~~

Check rollouts:

~~~bash
for service in web product user order payment search; do
  kubectl -n ecommerce rollout status deployment/$service --timeout=180s
done
~~~

Check logs:

~~~bash
kubectl -n ecommerce logs deployment/payment --tail=100
kubectl -n ecommerce describe pod -l app=payment
~~~

Test the public endpoint after DNS is configured:

~~~bash
curl -I http://ecommerce.example.com/
curl -i 'http://ecommerce.example.com/api/search/search?q=phone'
~~~

## 18. Rollback

View deployment history:

~~~bash
kubectl -n ecommerce rollout history deployment/web
~~~

Roll back one service:

~~~bash
kubectl -n ecommerce rollout undo deployment/web
kubectl -n ecommerce rollout status deployment/web
~~~

A Deployment rollback does not undo an RDS schema change. Database changes must
be backward-compatible or have a separate tested migration and rollback plan.

## 19. Troubleshooting

### CreateContainerConfigError

The Secret is missing or does not contain all required keys:

~~~bash
kubectl -n ecommerce get secret ecommerce-secrets
kubectl -n ecommerce describe pod -l app=user
~~~

Recreate the Secret using the Jenkins credentials.

### RDS connection failure

Check the RDS endpoint, port 5432 security-group rule, node security group,
private subnet routes, credentials, and DNS resolution.

### Unhealthy ALB targets

Check ingress-nginx and NodePort 30080:

~~~bash
kubectl -n ingress-nginx get svc ingress-nginx-controller
curl -i http://WORKER_PUBLIC_IP:30080/
~~~

A timeout normally indicates a security-group, NodePort, or K3s networking
problem. The Terraform health check accepts the default Nginx 404 response.

### Jenkins cannot run Docker

Check group membership and service status:

~~~bash
id jenkins
sudo systemctl status docker jenkins
sudo systemctl restart jenkins
~~~

### Frontend loads but API requests fail

Inspect Ingress and Nginx logs:

~~~bash
kubectl -n ecommerce describe ingress ecommerce
kubectl -n ecommerce logs deployment/web --tail=100
kubectl -n ingress-nginx logs deployment/ingress-nginx-controller --tail=100
~~~

The frontend expects /api/user, /api/order, /api/payment, and /api/search. The
web image contains the matching reverse-proxy configuration.

## 20. Cleanup

Destroy the AWS environment only after confirming that data can be deleted:

~~~bash
cd terraform/aws
terraform destroy
~~~

The current Terraform development defaults use no final RDS snapshot and disable
deletion protection. Change those settings before production.

## 21. Security checklist

- Replace every placeholder secret.
- Do not commit terraform.tfvars, kubeconfigs, keys, or passwords.
- Restrict SSH, Jenkins, and Kubernetes API CIDRs.
- Use Docker Hub access tokens.
- Keep RDS private and encrypted.
- Add HTTPS with ACM and Route 53.
- Store Terraform state in an encrypted remote backend.
- Use AWS Secrets Manager or an equivalent Kubernetes secret workflow.
- Add image and dependency scanning to Jenkins.
- Pin release images or immutable digests instead of relying only on latest.
- Configure RDS backups and test restores.
- Configure S3 lifecycle, encryption, and least-privilege access.

