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

run "size_restrictions_body_is_counted" {
  command = plan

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

  assert {
    condition = length([
      for o in one([for r in aws_wafv2_web_acl.waf.rule : r if r.name == "AWS-AWSManagedRulesCommonRuleSet"]).statement[0].managed_rule_group_statement[0].rule_action_override :
      o if o.name == "SizeRestrictions_BODY" && length(o.action_to_use[0].count) == 1
    ]) == 1
    error_message = "SizeRestrictions_BODY must be overridden to count so later rules still run."
  }

  assert {
    condition = length([
      for r in aws_wafv2_web_acl.waf.rule : r
      if length(flatten([for o in r.statement[0].managed_rule_group_statement[*].rule_action_override : [for x in o : x if length(x.action_to_use[0].allow) > 0]])) > 0
    ]) == 0
    error_message = "No rule_action_override may use allow, which skips later rules."
  }
}

run "anonymous_ip_rule_is_present_by_default" {
  command = plan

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

  assert {
    condition     = length([for r in aws_wafv2_web_acl.waf.rule : r if r.name == "AWS-AWSManagedRulesAnonymousIpList"]) == 1
    error_message = "AWSManagedRulesAnonymousIpList must be present when block_anonymous_ips is left at its default."
  }
}

run "anonymous_ip_rule_is_removed_when_disabled" {
  command = plan

  variables {
    environment             = "test"
    vpc_id                  = "vpc-12345678"
    ipv4_primary_cidr_block = "10.0.0.0/16"
    private_subnet_ids      = ["subnet-12345678"]
    domain                  = "example.com"
    hosted_zone_id          = "Z1234567890"
    acm_certificate_arn     = "arn:aws:acm:us-east-1:123456789012:certificate/12345678-1234-1234-1234-123456789012"
    secure_token            = "token"
    block_anonymous_ips     = false
  }

  assert {
    condition     = length([for r in aws_wafv2_web_acl.waf.rule : r if r.name == "AWS-AWSManagedRulesAnonymousIpList"]) == 0
    error_message = "AWSManagedRulesAnonymousIpList must be removed when block_anonymous_ips is false."
  }
}
