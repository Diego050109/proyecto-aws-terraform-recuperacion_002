terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
}

provider "aws" {
  region = "us-east-1"
}

# ---------------- RED BASICA ----------------

resource "aws_vpc" "main" {
  cidr_block           = "10.0.0.0/16"
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = { Name = "prueba-vpc-2" }
}

resource "aws_internet_gateway" "igw" {
  vpc_id = aws_vpc.main.id
  tags   = { Name = "prueba-igw-2" }
}

resource "aws_subnet" "public" {
  vpc_id                  = aws_vpc.main.id
  cidr_block              = "10.0.1.0/24"
  map_public_ip_on_launch = true
  availability_zone       = "us-east-1a"
  tags                    = { Name = "prueba-public-subnet-1-2" }
}

resource "aws_subnet" "public2" {
  vpc_id                  = aws_vpc.main.id
  cidr_block              = "10.0.2.0/24"
  map_public_ip_on_launch = true
  availability_zone       = "us-east-1b"
  tags                    = { Name = "prueba-public-subnet-2-2" }
}

resource "aws_route_table" "rt" {
  vpc_id = aws_vpc.main.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.igw.id
  }

  tags = { Name = "prueba-public-rt-2" }
}

resource "aws_route_table_association" "a" {
  subnet_id      = aws_subnet.public.id
  route_table_id = aws_route_table.rt.id
}

resource "aws_route_table_association" "a2" {
  subnet_id      = aws_subnet.public2.id
  route_table_id = aws_route_table.rt.id
}

# ---------------- SECURITY GROUPS ----------------

# SG del ALB (internet -> ALB)
resource "aws_security_group" "alb_sg" {
  name   = "prueba-alb-sg-2"
  vpc_id = aws_vpc.main.id

  ingress {
    description = "HTTP from internet"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = { Name = "prueba-alb-sg-2" }
}

# SG de las instancias (HTTP solo desde ALB)
resource "aws_security_group" "ec2_sg" {
  name   = "prueba-ec2-sg-2"
  vpc_id = aws_vpc.main.id

  ingress {
    description = "SSH access"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  ingress {
    description     = "HTTP from ALB"
    from_port       = 80
    to_port         = 80
    protocol        = "tcp"
    security_groups = [aws_security_group.alb_sg.id]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = { Name = "prueba-ec2-sg-2" }
}

# ---------------- AMI ----------------

data "aws_ami" "amazon_linux" {
  most_recent = true
  owners      = ["amazon"]

  filter {
    name   = "name"
    values = ["al2023-ami-*-x86_64"]
  }
}

# ---------------- LAUNCH TEMPLATE ----------------

resource "aws_launch_template" "lt" {
  name_prefix   = "prueba-lt-2-"
  image_id      = data.aws_ami.amazon_linux.id
  instance_type = "t2.micro"
  key_name = "nueva-key"


  vpc_security_group_ids = [aws_security_group.ec2_sg.id]

  user_data = base64encode(<<EOF
#!/bin/bash
dnf update -y
dnf install -y httpd
systemctl enable httpd
systemctl start httpd
echo "Hola desde AutoScaling" > /var/www/html/index.html
EOF
  )

  tag_specifications {
    resource_type = "instance"
    tags = {
      Name = "prueba-asg-ec2-2"
    }
  }
}

# ---------------- LOAD BALANCER ----------------

resource "aws_lb" "alb" {
  name               = "prueba-alb-2"
  internal           = false
  load_balancer_type = "application"

  security_groups = [aws_security_group.alb_sg.id]
  subnets         = [aws_subnet.public.id, aws_subnet.public2.id]

  tags = { Name = "prueba-alb-2" }
}

resource "aws_lb_target_group" "tg" {
  name     = "prueba-tg-2"
  port     = 80
  protocol = "HTTP"
  vpc_id   = aws_vpc.main.id

  health_check {
    path                = "/"
    matcher             = "200"
    interval            = 30
    timeout             = 5
    healthy_threshold   = 2
    unhealthy_threshold = 2
  }

  tags = { Name = "prueba-tg-2" }
}

resource "aws_lb_listener" "listener" {
  load_balancer_arn = aws_lb.alb.arn
  port              = 80
  protocol          = "HTTP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.tg.arn
  }
}

# ---------------- AUTO SCALING GROUP ----------------

resource "aws_autoscaling_group" "asg" {
  name             = "prueba-asg-2"
  desired_capacity = 5
  max_size         = 5
  min_size         = 5

  vpc_zone_identifier       = [aws_subnet.public.id, aws_subnet.public2.id]
  target_group_arns         = [aws_lb_target_group.tg.arn]
  health_check_type         = "ELB"
  health_check_grace_period = 60

  launch_template {
    id      = aws_launch_template.lt.id
    version = "$Latest"
  }

  tag {
    key                 = "Name"
    value               = "prueba-asg-instance-2"
    propagate_at_launch = true
  }

  depends_on = [aws_lb_listener.listener]
}

output "alb_dns" {
  value = aws_lb.alb.dns_name
}





# ---------------- DB SERVER (EC2 + Docker) ----------------

resource "aws_security_group" "db_sg" {
  name   = "prueba-db-sg"
  vpc_id = aws_vpc.main.id

  ingress {
    description = "SSH"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  ingress {
    description = "MySQL"
    from_port   = 3306
    to_port     = 3306
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  ingress {
    description = "MongoDB"
    from_port   = 27017
    to_port     = 27017
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = { Name = "prueba-db-sg" }
}

resource "aws_instance" "db" {
  ami                    = data.aws_ami.amazon_linux.id
  instance_type          = "t2.micro"
  subnet_id              = aws_subnet.public.id
  vpc_security_group_ids = [aws_security_group.db_sg.id]
  key_name = "nueva-key"


  user_data = <<-EOF
#!/bin/bash
dnf update -y
dnf install -y docker
systemctl enable docker
systemctl start docker

# Esperar a que Docker esté listo
sleep 10

# Crear red Docker (si ya existe no falla)
docker network create app-net || true

# MySQL
docker rm -f mysql || true
docker run -d --name mysql \
  --network app-net \
  -e MYSQL_ROOT_PASSWORD=Root12345! \
  -e MYSQL_DATABASE=appdb \
  -p 3306:3306 \
  mysql:8

# MongoDB
docker rm -f mongo || true
docker run -d --name mongo \
  --network app-net \
  -p 27017:27017 \
  mongo:6
EOF

  tags = {
    Name = "prueba-db-server"
  }
}

output "db_public_ip" {
  value = aws_instance.db.public_ip
}
