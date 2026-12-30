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

run "default_has_no_routes" {
  command = plan
  assert {
    condition     = length(aws_lb_listener_rule.route) == 0 && length(aws_lb_listener_rule.route_prelive) == 0 && length(aws_lb_target_group.route) == 0
    error_message = "Without path_routes the module must create no route resources."
  }
  assert {
    condition     = length(output.path_route_target_group_arns) == 0
    error_message = "Without path_routes the output must be empty."
  }
}

run "one_route_has_rules_on_both_listeners" {
  command = plan
  variables {
    path_routes = {
      admin = {
        path_patterns     = ["/admin/*"]
        health_check_path = "/admin/health"
      }
    }
  }
  assert {
    condition     = aws_lb_listener_rule.route["admin"].priority < 10 && aws_lb_listener_rule.route_prelive["admin"].priority < 10
    error_message = "Route rules must be evaluated before the default rules at priority 10."
  }
  assert {
    condition     = length([for c in aws_lb_listener_rule.route["admin"].condition : c if length(c.http_header) == 1 && one(c.http_header).http_header_name == "X-Allow"]) == 1
    error_message = "The live route rule must require the X-Allow header."
  }
  assert {
    condition     = length([for c in aws_lb_listener_rule.route["admin"].condition : c if length(c.path_pattern) == 1]) == 1 && length([for c in aws_lb_listener_rule.route["admin"].condition : c if length(c.host_header) == 1]) == 1
    error_message = "The live route rule must match the path and host."
  }
  assert {
    condition     = length([for c in aws_lb_listener_rule.route_prelive["admin"].condition : c if length(c.path_pattern) == 1]) == 1 && length([for c in aws_lb_listener_rule.route_prelive["admin"].condition : c if length(c.host_header) == 1]) == 1
    error_message = "The prelive route rule must match the path and host."
  }
  assert {
    condition     = aws_lb_target_group.route["admin"].name == "admin-test-tg" && aws_lb_target_group.route_prelive["admin"].name == "admin-test-prelive-tg"
    error_message = "Route target groups must be named for the route and environment."
  }
}

run "priorities_do_not_collide" {
  command = plan
  variables {
    path_routes = {
      a = { path_patterns = ["/a/*"], health_check_path = "/h" }
      b = { path_patterns = ["/b/*"], health_check_path = "/h", priority = 1 }
    }
  }
  assert {
    condition     = aws_lb_listener_rule.route["a"].priority == 2 && aws_lb_listener_rule.route["b"].priority == 1
    error_message = "A route without a priority must take a free slot."
  }
}

run "priority_ten_rejected" {
  command = plan
  variables {
    path_routes = {
      admin = { path_patterns = ["/admin/*"], health_check_path = "/h", priority = 10 }
    }
  }
  expect_failures = [var.path_routes]
}

run "empty_patterns_rejected" {
  command = plan
  variables {
    path_routes = {
      admin = { path_patterns = [], health_check_path = "/h" }
    }
  }
  expect_failures = [var.path_routes]
}
