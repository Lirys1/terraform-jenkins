terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
    tls = {
      source  = "hashicorp/tls"
      version = "~> 4.0"
    }
  }
}

provider "aws" {
  region = var.region
}

variable "region" {
  type    = string
  default = "us-east-1"
}

variable "vpc_x" {
  type = number
}

variable "instance_type" {
  type = string
}

variable "ami_id" {
  type    = string
  default = "ami-0fc5d935ebf8bc3bc"
}

resource "tls_private_key" "hermes" {
  algorithm = "RSA"
  rsa_bits  = 4096
}

resource "tls_private_key" "access_key" {
  algorithm = "RSA"
  rsa_bits  = 4096
}

resource "aws_key_pair" "acces_admin" {
  key_name   = "cle-orion-admin"
  public_key = tls_private_key.hermes.public_key_openssh
}

resource "aws_key_pair" "acces_interne" {
  key_name   = "cle-orion-interne"
  public_key = tls_private_key.access_key.public_key_openssh
}

resource "aws_vpc" "socle" {
  cidr_block           = "10.${var.vpc_x}.0.0/16"
  enable_dns_support   = true
  enable_dns_hostnames = true
  tags = { Name = "vpc-orion" }
}

resource "aws_subnet" "facade" {
  vpc_id                  = aws_vpc.socle.id
  cidr_block              = "10.${var.vpc_x}.1.0/24"
  map_public_ip_on_launch = true
  availability_zone       = "us-east-1a"
  tags = { Name = "subnet-public-orion" }
}

resource "aws_subnet" "arriere_a" {
  vpc_id            = aws_vpc.socle.id
  cidr_block        = "10.${var.vpc_x}.2.0/24"
  availability_zone = "us-east-1a"
  tags = { Name = "subnet-private-a-orion" }
}

resource "aws_subnet" "arriere_b" {
  vpc_id            = aws_vpc.socle.id
  cidr_block        = "10.${var.vpc_x}.3.0/24"
  availability_zone = "us-east-1b"
  tags = { Name = "subnet-private-b-orion" }
}

resource "aws_subnet" "arriere_c" {
  vpc_id            = aws_vpc.socle.id
  cidr_block        = "10.${var.vpc_x}.4.0/24"
  availability_zone = "us-east-1c"
  tags = { Name = "subnet-private-c-orion" }
}

resource "aws_internet_gateway" "porte" {
  vpc_id = aws_vpc.socle.id
  tags   = { Name = "igw-orion" }
}

resource "aws_eip" "sortie_nat" {
  domain = "vpc"
}

resource "aws_nat_gateway" "tunnel_nat" {
  allocation_id = aws_eip.sortie_nat.id
  subnet_id     = aws_subnet.facade.id
  depends_on    = [aws_internet_gateway.porte]
  tags = { Name = "nat-orion" }
}

resource "aws_route_table" "vers_internet" {
  vpc_id = aws_vpc.socle.id
  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.porte.id
  }
  tags = { Name = "rt-public-orion" }
}

resource "aws_route_table_association" "facade_pub" {
  subnet_id      = aws_subnet.facade.id
  route_table_id = aws_route_table.vers_internet.id
}

resource "aws_route_table" "vers_nat" {
  vpc_id = aws_vpc.socle.id
  route {
    cidr_block     = "0.0.0.0/0"
    nat_gateway_id = aws_nat_gateway.tunnel_nat.id
  }
  tags = { Name = "rt-private-orion" }
}

resource "aws_route_table_association" "prive_a" {
  subnet_id      = aws_subnet.arriere_a.id
  route_table_id = aws_route_table.vers_nat.id
}

resource "aws_route_table_association" "prive_b" {
  subnet_id      = aws_subnet.arriere_b.id
  route_table_id = aws_route_table.vers_nat.id
}

resource "aws_route_table_association" "prive_c" {
  subnet_id      = aws_subnet.arriere_c.id
  route_table_id = aws_route_table.vers_nat.id
}

resource "aws_security_group" "sg_bastion" {
  name   = "sentinelle"
  vpc_id = aws_vpc.socle.id

  ingress {
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = { Name = "sentinelle" }
}

resource "aws_security_group" "sg_frontal" {
  name   = "portail"
  vpc_id = aws_vpc.socle.id

  ingress {
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  ingress {
    from_port       = 22
    to_port         = 22
    protocol        = "tcp"
    security_groups = [aws_security_group.sg_bastion.id]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = { Name = "portail" }
}

resource "aws_security_group" "sg_workers" {
  name   = "forgerons"
  vpc_id = aws_vpc.socle.id

  ingress {
    from_port       = 80
    to_port         = 80
    protocol        = "tcp"
    security_groups = [aws_security_group.sg_frontal.id]
  }

  ingress {
    from_port       = 22
    to_port         = 22
    protocol        = "tcp"
    security_groups = [aws_security_group.sg_bastion.id]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = { Name = "forgerons" }
}

resource "aws_instance" "bastion" {
  ami                    = var.ami_id
  instance_type          = var.instance_type
  subnet_id              = aws_subnet.facade.id
  vpc_security_group_ids = [aws_security_group.sg_bastion.id]
  key_name               = aws_key_pair.acces_admin.key_name

  user_data = <<-SHELL
#!/bin/bash
mkdir -p /home/ec2-user/.ssh
cp /home/ec2-user/.ssh/authorized_keys /home/ec2-user/.ssh/cle_interne
chmod 600 /home/ec2-user/.ssh/cle_interne
chown ec2-user:ec2-user /home/ec2-user/.ssh/cle_interne
SHELL

  tags = { Name = "bastion-orion" }
}

locals {
  script_web = <<-SHELL
#!/bin/bash
apt update -y
apt install -y apache2
systemctl enable --now apache2
echo "<h1>$(hostname -s)</h1>" > /var/www/html/index.html
SHELL
}

resource "aws_instance" "web_nord" {
  ami                    = var.ami_id
  instance_type          = var.instance_type
  subnet_id              = aws_subnet.arriere_a.id
  vpc_security_group_ids = [aws_security_group.sg_workers.id]
  key_name               = aws_key_pair.acces_interne.key_name
  user_data              = local.script_web
  tags = { Name = "web-a-orion" }
}

resource "aws_instance" "web_centre" {
  ami                    = var.ami_id
  instance_type          = var.instance_type
  subnet_id              = aws_subnet.arriere_b.id
  vpc_security_group_ids = [aws_security_group.sg_workers.id]
  key_name               = aws_key_pair.acces_interne.key_name
  user_data              = local.script_web
  tags = { Name = "web-b-orion" }
}

resource "aws_instance" "web_sud" {
  ami                    = var.ami_id
  instance_type          = var.instance_type
  subnet_id              = aws_subnet.arriere_c.id
  vpc_security_group_ids = [aws_security_group.sg_workers.id]
  key_name               = aws_key_pair.acces_interne.key_name
  user_data              = local.script_web
  tags = { Name = "web-c-orion" }
}

resource "aws_instance" "frontal" {
  ami                    = var.ami_id
  instance_type          = var.instance_type
  subnet_id              = aws_subnet.facade.id
  vpc_security_group_ids = [aws_security_group.sg_frontal.id]
  key_name               = aws_key_pair.acces_interne.key_name

  depends_on = [
    aws_instance.web_nord,
    aws_instance.web_centre,
    aws_instance.web_sud
  ]

  user_data = <<EOF
#cloud-config
package_update: true
package_upgrade: true

packages:
  - nginx

write_files:
  - path: /etc/nginx/conf.d/repartiteur.conf
    content: |
      upstream pool_web {
        server ${aws_instance.web_nord.private_ip};
        server ${aws_instance.web_centre.private_ip};
        server ${aws_instance.web_sud.private_ip};
      }
      server {
        listen 80;
        location / {
          proxy_pass http://pool_web;
          proxy_set_header Host \$host;
          proxy_set_header X-Real-IP \$remote_addr;
        }
      }

runcmd:
  - systemctl enable nginx
  - systemctl restart nginx
EOF

  tags = { Name = "frontal-orion" }
}

output "ip_bastion" {
  value = aws_instance.bastion.public_ip
}

output "ip_frontal" {
  value = aws_instance.frontal.public_ip
}

output "ips_web" {
  value = {
    web_a = aws_instance.web_nord.private_ip
    web_b = aws_instance.web_centre.private_ip
    web_c = aws_instance.web_sud.private_ip
  }
}
