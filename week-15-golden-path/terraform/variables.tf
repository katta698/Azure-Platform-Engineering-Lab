variable "subscription_id" { type = string }
variable "tenant_id" { type = string }

variable "location" {
  type    = string
  default = "southcentralus"
}

variable "github_repo" {
  type    = string
  default = "katta698/Azure-Platform-Engineering-Lab"

  description = <<-EOT
    The repository allowed to deploy. It appears in the federated credential's
    subject, which is what makes the trust specific rather than "any GitHub
    workflow anywhere".
  EOT
}

variable "github_branch" {
  type        = string
  default     = "main"
  description = "Only this branch may deploy. A PR from a fork cannot assume the identity."
}

variable "bootstrap_image" {
  type    = string
  default = "mcr.microsoft.com/k8se/quickstart:latest"

  description = <<-EOT
    The image the app starts life with, and the only part of this week
    Terraform is NOT the source of truth for.

    The platform cannot create an app pointing at an image the pipeline has
    not built yet, and the pipeline cannot push to a registry that does not
    exist. The shell is created with a public image and the workflow replaces
    it; `ignore_changes` on the image stops Terraform reverting every deploy.
    That split -- platform owns the shell, pipeline owns the image -- is the
    pattern, not a workaround for it.
  EOT
}

variable "daily_quota_gb" {
  type        = number
  default     = 0.5
  description = "Ingestion stops at the cap rather than billing past it."
}
