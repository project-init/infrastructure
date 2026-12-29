mock_provider "aws" {
  mock_resource "aws_alb" {
    defaults = { arn = "arn:aws:elasticloadbalancing:us-east-1:123456789012:loadbalancer/app/mock/1234567890abcdef" }
  }
  mock_resource "aws_lb_target_group" {
    defaults = { arn = "arn:aws:elasticloadbalancing:us-east-1:123456789012:targetgroup/mock/1234567890abcdef" }
  }
  mock_resource "aws_lb_listener" {
    defaults = { arn = "arn:aws:elasticloadbalancing:us-east-1:123456789012:listener/app/mock/1234567890abcdef/1234567890abcdef" }
  }
  mock_resource "aws_wafv2_web_acl" {
    defaults = { arn = "arn:aws:wafv2:us-east-1:123456789012:global/webacl/mock/12345678-1234-1234-1234-123456789012" }
  }
}

variables {
  environment             = "test"
  vpc_id                  = "vpc-12345678"
  ipv4_primary_cidr_block = "10.0.0.0/16"
  private_subnet_ids      = ["subnet-12345678"]
  domain                  = "example.com"
  hosted_zone_id          = "Z1234567890"
  acm_certificate_arn     = "arn:aws:acm:us-east-1:123456789012:certificate/12345678-1234-1234-1234-123456789012"
  secure_token            = "token"
}

run "default_policy_is_tls12_and_up" {
  command = plan
  assert {
    condition     = aws_lb_listener.https.ssl_policy == "ELBSecurityPolicy-TLS13-1-2-2021-06" && aws_lb_listener.https_prelive.ssl_policy == "ELBSecurityPolicy-TLS13-1-2-2021-06"
    error_message = "Both HTTPS listeners must default to ELBSecurityPolicy-TLS13-1-2-2021-06."
  }
}

run "custom_policy_applies_to_both_listeners" {
  command = plan
  variables {
    ssl_policy = "ELBSecurityPolicy-TLS13-1-3-2021-06"
  }
  assert {
    condition     = aws_lb_listener.https.ssl_policy == "ELBSecurityPolicy-TLS13-1-3-2021-06" && aws_lb_listener.https_prelive.ssl_policy == "ELBSecurityPolicy-TLS13-1-3-2021-06"
    error_message = "Both HTTPS listeners must use var.ssl_policy."
  }
}
