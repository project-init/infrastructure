locals {
  secure_token    = var.secure_token == "" ? data.aws_ssm_parameter.secure_token[0].value : var.secure_token
  api_domain_name = "${var.api_prefix}.${var.domain}"
  name            = coalesce(var.name_prefix, var.environment)
  origin_name     = var.name_prefix == null ? "internal-alb-vpc-origin" : "${var.name_prefix}-internal-alb-vpc-origin"

  # Route priorities sit below the default rules' 10. Explicit priorities are kept; routes without one fill the free
  # slots in key order.
  route_explicit   = { for k, r in var.path_routes : k => r.priority if r.priority != null }
  route_free_slots = [for p in range(1, 10) : p if !contains(values(local.route_explicit), p)]
  route_unset_keys = [for k in sort(keys(var.path_routes)) : k if !contains(keys(local.route_explicit), k)]
  route_priorities = merge(local.route_explicit, {
    for i, k in local.route_unset_keys : k => local.route_free_slots[i]
  })
}

########################################################################################################################
### Internal Load Balancer
########################################################################################################################

data "aws_ssm_parameter" "secure_token" {
  count = var.secure_token == "" ? 1 : 0
  name  = "/${local.name}/internal-alb/secure-token"
}

resource "aws_ssm_parameter" "secure_token" {
  name  = "/${local.name}/internal-alb/secure-token"
  type  = "SecureString"
  value = var.secure_token

  lifecycle {
    ignore_changes = [
      value,
    ]
  }
}

resource "aws_alb" "internal_load_balancer" {
  name                       = "${local.name}-internal-alb"
  internal                   = true
  load_balancer_type         = "application"
  subnets                    = var.private_subnet_ids
  security_groups            = [aws_security_group.internal_load_balancer.id]
  enable_deletion_protection = true

  tags = {
    Name = "${local.name}-internal-alb"
  }
}

resource "aws_lb_listener" "http" {
  load_balancer_arn = aws_alb.internal_load_balancer.arn
  port              = "80"
  protocol          = "HTTP"

  default_action {
    type = "redirect"

    redirect {
      port        = "443"
      protocol    = "HTTPS"
      status_code = "HTTP_301"
    }
  }
}

resource "aws_lb_listener" "https" {
  load_balancer_arn = aws_alb.internal_load_balancer.arn
  port              = "443"
  protocol          = "HTTPS"
  ssl_policy        = var.ssl_policy
  certificate_arn   = var.acm_certificate_arn

  default_action {
    type             = var.cloudfront_only ? "fixed-response" : "forward"
    target_group_arn = var.cloudfront_only ? null : aws_lb_target_group.api.arn

    dynamic "fixed_response" {
      for_each = var.cloudfront_only ? [1] : []
      content {
        content_type = "text/plain"
        message_body = "Forbidden"
        status_code  = "403"
      }
    }
  }
}

resource "aws_lb_listener" "https_prelive" {
  load_balancer_arn = aws_alb.internal_load_balancer.arn
  port              = "9001"
  protocol          = "HTTPS"
  ssl_policy        = var.ssl_policy
  certificate_arn   = var.acm_certificate_arn

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.api_prelive.arn
  }
}

resource "aws_lb_target_group" "api" {
  name             = "public-api-${local.name}-tg"
  target_type      = "ip"
  port             = 80
  protocol         = "HTTP"
  protocol_version = "HTTP1"
  vpc_id           = var.vpc_id

  health_check {
    healthy_threshold   = 2
    interval            = 5
    timeout             = 2
    protocol            = "HTTP"
    matcher             = 200
    unhealthy_threshold = 2
    path                = var.api_health_check_path
  }
}

resource "aws_lb_target_group" "api_prelive" {
  name             = "public-api-${local.name}-prelive-tg"
  target_type      = "ip"
  port             = 80
  protocol         = "HTTP"
  protocol_version = "HTTP1"
  vpc_id           = var.vpc_id

  health_check {
    healthy_threshold   = 2
    interval            = 5
    timeout             = 2
    protocol            = "HTTP"
    matcher             = 200
    unhealthy_threshold = 2
    path                = var.api_health_check_path
  }
}

resource "aws_lb_listener_rule" "api" {
  listener_arn = aws_lb_listener.https.arn
  priority     = 10

  action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.api.arn
  }

  condition {
    http_header {
      http_header_name = "X-Allow"
      values           = [local.secure_token]
    }
  }

  condition {
    host_header {
      values = [local.api_domain_name]
    }
  }
}

# A rule for each host, since AWS limits how many values one rule may match.
resource "aws_lb_listener_rule" "additional_host" {
  for_each = toset(var.additional_hosts)

  listener_arn = aws_lb_listener.https.arn
  priority     = 11 + index(var.additional_hosts, each.value)

  action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.api.arn
  }

  condition {
    http_header {
      http_header_name = "X-Allow"
      values           = [local.secure_token]
    }
  }

  condition {
    host_header {
      values = [each.value]
    }
  }
}

resource "aws_lb_listener_rule" "api_prelive" {
  listener_arn = aws_lb_listener.https_prelive.arn
  priority     = 10

  action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.api_prelive.arn
  }

  condition {
    host_header {
      values = [local.api_domain_name]
    }
  }
}

resource "aws_lb_target_group" "route" {
  for_each = var.path_routes

  name             = "${each.key}-${local.name}-tg"
  target_type      = "ip"
  port             = 80
  protocol         = "HTTP"
  protocol_version = "HTTP1"
  vpc_id           = var.vpc_id

  health_check {
    healthy_threshold   = 2
    interval            = 5
    timeout             = 2
    protocol            = "HTTP"
    matcher             = 200
    unhealthy_threshold = 2
    path                = each.value.health_check_path
  }

  lifecycle {
    precondition {
      condition     = length("${each.key}-${local.name}-prelive-tg") <= 32
      error_message = "The route name and environment make a target group name over 32 characters."
    }
  }
}

resource "aws_lb_target_group" "route_prelive" {
  for_each = var.path_routes

  name             = "${each.key}-${local.name}-prelive-tg"
  target_type      = "ip"
  port             = 80
  protocol         = "HTTP"
  protocol_version = "HTTP1"
  vpc_id           = var.vpc_id

  health_check {
    healthy_threshold   = 2
    interval            = 5
    timeout             = 2
    protocol            = "HTTP"
    matcher             = 200
    unhealthy_threshold = 2
    path                = each.value.health_check_path
  }
}

resource "aws_lb_listener_rule" "route" {
  for_each = var.path_routes

  listener_arn = aws_lb_listener.https.arn
  priority     = local.route_priorities[each.key]

  action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.route[each.key].arn
  }

  condition {
    path_pattern {
      values = each.value.path_patterns
    }
  }

  condition {
    http_header {
      http_header_name = "X-Allow"
      values           = [local.secure_token]
    }
  }

  condition {
    host_header {
      values = [local.api_domain_name]
    }
  }
}

resource "aws_lb_listener_rule" "route_prelive" {
  for_each = var.path_routes

  listener_arn = aws_lb_listener.https_prelive.arn
  priority     = local.route_priorities[each.key]

  action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.route_prelive[each.key].arn
  }

  condition {
    path_pattern {
      values = each.value.path_patterns
    }
  }

  condition {
    host_header {
      values = [local.api_domain_name]
    }
  }
}

# The security group allows traffic from CloudFront and, unless cloudfront_only is set, from across the VPC.
resource "aws_security_group" "internal_load_balancer" {
  name        = "${local.name}-internal-alb-sg"
  description = "Allow inbound and outbound traffic to/from the ${local.name} internal ALB."
  vpc_id      = var.vpc_id

  tags = {
    Name = "${local.name}-internal-alb-sg"
  }
}

resource "aws_security_group_rule" "internal_load_balancer_http_ingress" {
  count = var.cloudfront_only ? 0 : 1

  type              = "ingress"
  from_port         = 80
  to_port           = 80
  protocol          = "tcp"
  cidr_blocks       = [var.ipv4_primary_cidr_block]
  security_group_id = aws_security_group.internal_load_balancer.id
}

resource "aws_security_group_rule" "internal_load_balancer_https_ingress" {
  count = var.cloudfront_only ? 0 : 1

  type              = "ingress"
  from_port         = 443
  to_port           = 443
  protocol          = "tcp"
  cidr_blocks       = [var.ipv4_primary_cidr_block]
  security_group_id = aws_security_group.internal_load_balancer.id
}

resource "aws_security_group_rule" "internal_load_balancer_https_prelive_ingress" {
  count = var.cloudfront_only ? 0 : 1

  type              = "ingress"
  from_port         = 9001
  to_port           = 9001
  protocol          = "tcp"
  cidr_blocks       = [var.ipv4_primary_cidr_block]
  security_group_id = aws_security_group.internal_load_balancer.id
}

data "aws_ec2_managed_prefix_list" "cloudfront_prefix_list" {
  name = "com.amazonaws.global.cloudfront.origin-facing"
}

resource "aws_security_group_rule" "internal_load_balancer_https_ingress_cloudfront" {
  security_group_id = aws_security_group.internal_load_balancer.id
  type              = "ingress"
  protocol          = "tcp"
  from_port         = 443
  to_port           = 443
  prefix_list_ids   = [data.aws_ec2_managed_prefix_list.cloudfront_prefix_list.id]
}

resource "aws_security_group_rule" "internal_load_balancer_egress" {
  type              = "egress"
  from_port         = 0
  to_port           = 0
  protocol          = "-1"
  security_group_id = aws_security_group.internal_load_balancer.id
  cidr_blocks       = ["0.0.0.0/0"]
  ipv6_cidr_blocks  = ["::/0"]
}

########################################################################################################################
### Cloudfront
########################################################################################################################

resource "aws_cloudfront_vpc_origin" "alb" {
  vpc_origin_endpoint_config {
    name                   = local.origin_name
    arn                    = aws_alb.internal_load_balancer.arn
    http_port              = 80
    https_port             = 443
    origin_protocol_policy = "https-only"

    origin_ssl_protocols {
      items    = ["TLSv1.2"]
      quantity = 1
    }
  }

  timeouts {
    # This takes a long time so give it the extra length timeout.
    create = "30m"
  }
}

resource "aws_cloudfront_distribution" "alb_distribution" {
  enabled         = true
  is_ipv6_enabled = true
  aliases         = [local.api_domain_name]

  # Use the cheapest US based option initially. 200 gives more countries, and ALL gives all. Each "upgrade" costs more.
  price_class = "PriceClass_100"

  web_acl_id = aws_wafv2_web_acl.waf.arn

  origin {
    domain_name = aws_alb.internal_load_balancer.dns_name
    origin_id   = local.origin_name

    vpc_origin_config {
      vpc_origin_id = aws_cloudfront_vpc_origin.alb.id
    }

    # Add a custom HTTP header to authenticate requests from CloudFront
    custom_header {
      name  = "X-Allow"
      value = local.secure_token
    }
  }

  default_cache_behavior {
    target_origin_id       = local.origin_name
    viewer_protocol_policy = "redirect-to-https"

    min_ttl     = 0
    default_ttl = 0
    max_ttl     = 0

    forwarded_values {
      query_string = true
      headers      = ["*"]

      cookies {
        forward = "all"
      }
    }

    allowed_methods = ["GET", "HEAD", "POST", "PUT", "PATCH", "OPTIONS", "DELETE"]
    cached_methods  = ["GET", "HEAD", "OPTIONS"]
  }

  restrictions {
    geo_restriction {
      restriction_type = length(var.allowed_country_codes) > 0 ? "whitelist" : "none"
      locations        = var.allowed_country_codes
    }
  }

  viewer_certificate {
    acm_certificate_arn      = coalesce(var.cloudfront_certificate_arn, var.acm_certificate_arn)
    ssl_support_method       = "sni-only"
    minimum_protocol_version = "TLSv1.2_2021"
  }
}

########################################################################################################################
### Route53
########################################################################################################################

resource "aws_route53_record" "domain" {
  name = local.api_domain_name
  type = "A"

  alias {
    name                   = aws_cloudfront_distribution.alb_distribution.domain_name
    zone_id                = aws_cloudfront_distribution.alb_distribution.hosted_zone_id
    evaluate_target_health = true
  }

  zone_id = var.hosted_zone_id
}

########################################################################################################################
### WAF
########################################################################################################################

resource "aws_wafv2_web_acl" "waf" {
  region      = "us-east-1" # AWS keeps CLOUDFRONT-scoped web ACLs only here.
  name        = "waf-${local.name}"
  description = "WAF for ${local.name} Cloudfront"
  scope       = "CLOUDFRONT"

  default_action {
    allow {}
  }

  rule {
    name     = "AWS-AWSManagedRulesCommonRuleSet"
    priority = 0

    override_action {
      none {}
    }

    statement {
      managed_rule_group_statement {
        name        = "AWSManagedRulesCommonRuleSet"
        vendor_name = "AWS"

        rule_action_override {
          # Must be count, not allow: allow is a terminating action, so oversized bodies would skip every later rule
          # (IP reputation, SQLi, anonymous IP, rate limit). count lets them through but keeps evaluating the rest.
          action_to_use {
            count {}
          }
          name = "SizeRestrictions_BODY"
        }
      }
    }
    visibility_config {
      cloudwatch_metrics_enabled = var.waf_metrics_enabled
      metric_name                = "AWS-AWSManagedRulesCommonRuleSet"
      sampled_requests_enabled   = false
    }
  }

  rule {
    name     = "AWS-AWSManagedRulesAmazonIpReputationList"
    priority = 1

    override_action {
      none {}
    }

    statement {
      managed_rule_group_statement {
        name        = "AWSManagedRulesAmazonIpReputationList"
        vendor_name = "AWS"
      }
    }
    visibility_config {
      cloudwatch_metrics_enabled = var.waf_metrics_enabled
      metric_name                = "AWS-AWSManagedRulesAmazonIpReputationList"
      sampled_requests_enabled   = false
    }
  }

  rule {
    name     = "AWS-AWSManagedRulesSQLiRuleSet"
    priority = 2

    override_action {
      none {}
    }

    statement {
      managed_rule_group_statement {
        name        = "AWSManagedRulesSQLiRuleSet"
        vendor_name = "AWS"
      }
    }
    visibility_config {
      cloudwatch_metrics_enabled = var.waf_metrics_enabled
      metric_name                = "AWS-AWSManagedRulesSQLiRuleSet"
      sampled_requests_enabled   = false
    }
  }

  dynamic "rule" {
    for_each = var.block_anonymous_ips ? [1] : []

    content {
      name     = "AWS-AWSManagedRulesAnonymousIpList"
      priority = 3

      override_action {
        none {}
      }

      statement {
        managed_rule_group_statement {
          name        = "AWSManagedRulesAnonymousIpList"
          vendor_name = "AWS"
        }
      }

      visibility_config {
        cloudwatch_metrics_enabled = var.waf_metrics_enabled
        metric_name                = "AWS-AWSManagedRulesAnonymousIpList"
        sampled_requests_enabled   = false
      }
    }
  }

  rule {
    name     = "IPRateLimit"
    priority = 4

    action {
      block {}
    }

    statement {
      rate_based_statement {
        limit              = var.ip_rate_limit
        aggregate_key_type = "IP"
      }
    }

    visibility_config {
      cloudwatch_metrics_enabled = var.waf_metrics_enabled
      metric_name                = "IPRateLimit"
      sampled_requests_enabled   = false
    }
  }

  visibility_config {
    cloudwatch_metrics_enabled = var.waf_metrics_enabled
    metric_name                = "WAF-Metrics"
    sampled_requests_enabled   = false
  }
}