
variable "container_image" {
  description = "Image URI used by the MiniStack ECS task."
  type        = string
  default     = "localhost:4566/s3-item-watcher:local"
}
