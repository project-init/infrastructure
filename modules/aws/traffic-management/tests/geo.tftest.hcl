mock_provider "aws" {
  mock_resource "aws_alb" { defaults = { arn = "arn:aws:elasticloadbalancing:us-east-1:123456789012:loadbalancer/app/mock/1234567890abcdef" } }
  mock_resource "aws_lb_target_group" { defaults = { arn = "arn:aws:elasticloadbalancing:us-east-1:123456789012:targetgroup/mock/1234567890abcdef" } }
  mock_resource "aws_lb_listener" { defaults = { arn = "arn:aws:elasticloadbalancing:us-east-1:123456789012:listener/app/mock/1234567890abcdef/1234567890abcdef" } }
  mock_resource "aws_wafv2_web_acl" { defaults = { arn = "arn:aws:wafv2:us-east-1:123456789012:global/webacl/mock/12345678-1234-1234-1234-123456789012" } }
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

run "default_whitelists_us" {
  command = plan
  assert {
    condition     = one(aws_cloudfront_distribution.alb_distribution.restrictions).geo_restriction[0].restriction_type == "whitelist" && one(one(aws_cloudfront_distribution.alb_distribution.restrictions).geo_restriction[0].locations) == "US"
    error_message = "The default must whitelist only US."
  }
}

run "multiple_countries" {
  command = plan
  variables {
    allowed_country_codes = ["US", "KE"]
  }
  assert {
    condition     = one(aws_cloudfront_distribution.alb_distribution.restrictions).geo_restriction[0].restriction_type == "whitelist" && one(aws_cloudfront_distribution.alb_distribution.restrictions).geo_restriction[0].locations == toset(["US", "KE"])
    error_message = "CloudFront must whitelist exactly US and KE."
  }
}

run "empty_allows_all" {
  command = plan
  variables {
    allowed_country_codes = []
  }
  assert {
    condition     = one(aws_cloudfront_distribution.alb_distribution.restrictions).geo_restriction[0].restriction_type == "none" && length(one(aws_cloudfront_distribution.alb_distribution.restrictions).geo_restriction[0].locations) == 0
    error_message = "An empty list must use none with no locations."
  }
}

run "rate_limit_has_no_scope_down" {
  command = plan
  variables {
    ip_rate_limit = 500
  }
  assert {
    condition     = length(one([for r in aws_wafv2_web_acl.waf.rule : r if r.name == "IPRateLimit"]).statement[0].rate_based_statement[0].scope_down_statement) == 0
    error_message = "IPRateLimit must have no scope-down statement."
  }
  assert {
    condition     = one([for r in aws_wafv2_web_acl.waf.rule : r if r.name == "IPRateLimit"]).statement[0].rate_based_statement[0].limit == 500
    error_message = "IPRateLimit must use var.ip_rate_limit."
  }
}

run "invalid_code_rejected" {
  command = plan
  variables {
    allowed_country_codes = ["usa"]
  }
  expect_failures = [var.allowed_country_codes]
}
