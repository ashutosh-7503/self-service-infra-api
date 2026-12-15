output "arn" {
  value = aws_sqs_queue.main.arn
}

output "queue_url" {
  value = aws_sqs_queue.main.url
}

output "dlq_arn" {
  value = var.dead_letter_queue ? aws_sqs_queue.dlq[0].arn : null
}
