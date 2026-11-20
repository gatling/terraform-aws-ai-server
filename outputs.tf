output "load_balancer_dns_name" {
  description = "DNS name of the load balancer, which the public base URL's host must point to."
  value       = aws_lb.gatling_load_balancer.dns_name
}

output "load_balancer_zone_id" {
  description = "Route 53 hosted zone ID of the load balancer, for an alias record."
  value       = aws_lb.gatling_load_balancer.zone_id
}

output "url" {
  description = "The server's public base URL, with no trailing slash: MCP clients connect to it followed by /mcp."
  value       = trimsuffix(var.server.public_base_url, "/")
}
