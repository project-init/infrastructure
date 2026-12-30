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

run "defaults_keep_the_single_app_shape" {
  command = plan
  assert {
    condition     = aws_alb.internal_load_balancer.name == "test-internal-alb" && aws_ssm_parameter.secure_token.name == "/test/internal-alb/secure-token" && aws_cloudfront_vpc_origin.alb.vpc_origin_endpoint_config[0].name == "internal-alb-vpc-origin"
    error_message = "Without name_prefix, names must not change, or existing load balancers are replaced."
  }
  assert {
    condition     = aws_lb_listener.https.default_action[0].type == "forward" && length(aws_security_group_rule.internal_load_balancer_https_ingress) == 1
    error_message = "Without cloudfront_only, the VPC must keep its access."
  }
  assert {
    condition     = aws_cloudfront_distribution.alb_distribution.viewer_certificate[0].acm_certificate_arn == var.acm_certificate_arn
    error_message = "Without cloudfront_certificate_arn, CloudFront must serve acm_certificate_arn."
  }
}

run "name_prefix_replaces_environment" {
  command = plan
  variables {
    name_prefix = "example"
  }
  assert {
    condition = alltrue([
      aws_alb.internal_load_balancer.name == "example-internal-alb",
      aws_lb_target_group.api.name == "public-api-example-tg",
      aws_security_group.internal_load_balancer.name == "example-internal-alb-sg",
      aws_ssm_parameter.secure_token.name == "/example/internal-alb/secure-token",
      aws_cloudfront_vpc_origin.alb.vpc_origin_endpoint_config[0].name == "example-internal-alb-vpc-origin",
      aws_wafv2_web_acl.waf.name == "waf-example",
    ])
    error_message = "Every name must come from name_prefix, or a second application in the account collides."
  }
}

run "cloudfront_only_closes_every_other_way_in" {
  command = plan
  variables {
    cloudfront_only = true
  }
  assert {
    condition     = aws_lb_listener.https.default_action[0].type == "fixed-response" && aws_lb_listener.https.default_action[0].fixed_response[0].status_code == "403"
    error_message = "A request without the secure token must get a 403."
  }
  assert {
    condition     = length(aws_security_group_rule.internal_load_balancer_http_ingress) + length(aws_security_group_rule.internal_load_balancer_https_ingress) + length(aws_security_group_rule.internal_load_balancer_https_prelive_ingress) == 0
    error_message = "No rule may admit the VPC."
  }
}

run "another_region_keeps_cloudfronts_parts_in_us_east_1" {
  command = plan
  variables {
    acm_certificate_arn        = "arn:aws:acm:us-east-2:123456789012:certificate/12345678-1234-1234-1234-123456789012"
    cloudfront_certificate_arn = "arn:aws:acm:us-east-1:123456789012:certificate/87654321-1234-1234-1234-123456789012"
  }
  assert {
    condition     = aws_cloudfront_distribution.alb_distribution.viewer_certificate[0].acm_certificate_arn == var.cloudfront_certificate_arn && aws_lb_listener.https.certificate_arn == var.acm_certificate_arn && aws_wafv2_web_acl.waf.region == "us-east-1"
    error_message = "CloudFront must get the us-east-1 certificate and WAF, and the load balancer its own region's certificate."
  }
}

run "additional_hosts_reach_the_api" {
  command = plan
  variables {
    additional_hosts = ["portal.example.com", "staff.example.com"]
  }
  assert {
    condition     = { for h, r in aws_lb_listener_rule.additional_host : h => r.priority } == { "portal.example.com" = 11, "staff.example.com" = 12 }
    error_message = "Each additional host must get a rule and a priority of its own."
  }
  assert {
    condition = alltrue([
      for r in values(aws_lb_listener_rule.additional_host) :
      contains(flatten([for c in r.condition : [for h in c.http_header : h.http_header_name]]), "X-Allow")
    ])
    error_message = "An additional host must need the secure token too."
  }
}
