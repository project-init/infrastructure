########################################################################################################################
### Load Balancer
########################################################################################################################

output "internal_lb_name" {
  value       = aws_alb.internal_load_balancer.name
  description = "The name of the internal load balancer."
}

output "internal_lb_dns_name" {
  value       = aws_alb.internal_load_balancer.dns_name
  description = "The DNS name of the internal load balancer."
}

output "internal_lb_zone_id" {
  value       = aws_alb.internal_load_balancer.zone_id
  description = "The Zone ID of the internal load balancer."
}

output "internal_lb_security_group_id" {
  value       = aws_security_group.internal_load_balancer.id
  description = "The Security Group ID of the internal load balancer."
}

output "internal_lb_https_listener_arn" {
  value       = aws_lb_listener.https.arn
  description = "The HTTPS Listener ARN of the internal load balancer."
}

output "internal_lb_https_prelive_listener_arn" {
  value       = aws_lb_listener.https_prelive.arn
  description = "The HTTPS Listener ARN of the internal load balancer."
}

output "api_target_group_arn" {
  value       = aws_lb_target_group.api.arn
  depends_on  = [aws_lb_listener.https, aws_lb_listener_rule.api] # ECS refuses a target group that no load balancer uses yet.
  description = "The ARN for the target group managing the API service."
}

output "api_prelive_target_group_arn" {
  value       = aws_lb_target_group.api_prelive.arn
  description = "The ARN for the target group managing the Prelive API service."
}

output "path_route_target_group_arns" {
  value = {
    for k, _ in var.path_routes : k => {
      live    = aws_lb_target_group.route[k].arn
      prelive = aws_lb_target_group.route_prelive[k].arn
    }
  }
  description = "The live and prelive target group ARNs of each path route, keyed by route name."
}

########################################################################################################################
### WAF
########################################################################################################################

output "wafv2_web_acl_arn" {
  value       = aws_wafv2_web_acl.waf.arn
  description = "The ARN of the WAF."
}

########################################################################################################################
### Cloudfront
########################################################################################################################

output "vpc_origin_id" {
  value       = aws_cloudfront_vpc_origin.alb.id
  description = "The ID of the CloudFront VPC origin for the internal load balancer, for another distribution to send requests to."
}
