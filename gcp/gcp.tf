# ---------------------------------------------------------------------------
# GCP version of the Azure setup (written, NOT deployed).
# Azure App Service  -> Cloud Run
# Application Insights / Log Analytics -> Cloud Logging + Cloud Monitoring
#                       (Cloud Run sends logs there automatically)
# Storage account    -> Cloud Storage bucket
# Azure SQL/Postgres -> Cloud SQL PostgreSQL (optional)
# ---------------------------------------------------------------------------

terraform {
  required_version = ">= 1.5"
  required_providers {
    google = { source = "hashicorp/google", version = "~> 6.0" }
    random = { source = "hashicorp/random", version = "~> 3.6" }
  }
}

provider "google" {
  project = var.project_id
  region  = var.region
}

# ---------------------------------------------------------------------------
# Variables
# ---------------------------------------------------------------------------
variable "project_id" {
  type        = string
  description = "The GCP project ID to deploy into"
}

variable "project" {
  type    = string
  default = "cloudcomputing"
}

variable "environment" {
  type    = string
  default = "dev"
}

variable "region" {
  type    = string
  default = "us-central1"
}

variable "container_image" {
  type        = string
  description = "Container image for the app. Placeholder is Google's hello-world image."
  default     = "us-docker.pkg.dev/cloudrun/container/hello"
}

variable "enable_postgres" {
  type    = bool
  default = false
}

# ---------------------------------------------------------------------------
# Naming and labels (GCP calls tags "labels")
# ---------------------------------------------------------------------------
resource "random_string" "suffix" {
  length  = 5
  upper   = false
  special = false
}

locals {
  name   = "${var.project}-${var.environment}"
  suffix = random_string.suffix.result
  labels = {
    project     = var.project
    environment = var.environment
    managed_by  = "terraform"
  }
}

# ---------------------------------------------------------------------------
# Turn on the APIs this config needs
# ---------------------------------------------------------------------------
resource "google_project_service" "apis" {
  for_each = toset([
    "run.googleapis.com",
    "sqladmin.googleapis.com",
    "monitoring.googleapis.com",
    "logging.googleapis.com",
  ])
  service            = each.value
  disable_on_destroy = false
}

# ---------------------------------------------------------------------------
# Service account the app runs as
# ---------------------------------------------------------------------------
resource "google_service_account" "app" {
  account_id   = "sa-${local.name}"
  display_name = "Runtime identity for ${local.name}"
}

# ---------------------------------------------------------------------------
# Storage: Cloud Storage bucket (private)
# ---------------------------------------------------------------------------
resource "google_storage_bucket" "storage" {
  name                        = "${local.name}-${local.suffix}"
  location                    = var.region
  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"
  force_destroy               = true # fine for a class project
  labels                      = local.labels
}

resource "google_storage_bucket_iam_member" "app_storage" {
  bucket = google_storage_bucket.storage.name
  role   = "roles/storage.objectAdmin"
  member = "serviceAccount:${google_service_account.app.email}"
}

# ---------------------------------------------------------------------------
# Web app: Cloud Run service
# ---------------------------------------------------------------------------
resource "google_cloud_run_v2_service" "app" {
  name     = "app-${local.name}"
  location = var.region
  labels   = local.labels

  template {
    service_account = google_service_account.app.email

    scaling {
      min_instance_count = 0 # scales to zero when idle
      max_instance_count = 2
    }

    containers {
      image = var.container_image

      env {
        name  = "ENVIRONMENT"
        value = var.environment
      }

      # Only added when the database is enabled.
      dynamic "env" {
        for_each = var.enable_postgres ? [1] : []
        content {
          name  = "DB_HOST"
          value = google_sql_database_instance.postgres[0].public_ip_address
        }
      }
    }
  }

  depends_on = [google_project_service.apis]
}

# Make the app publicly reachable over HTTPS.
resource "google_cloud_run_v2_service_iam_member" "public" {
  name     = google_cloud_run_v2_service.app.name
  location = google_cloud_run_v2_service.app.location
  role     = "roles/run.invoker"
  member   = "allUsers"
}

# ---------------------------------------------------------------------------
# OPTIONAL: Cloud SQL PostgreSQL. Turn on with enable_postgres = true.
# ---------------------------------------------------------------------------
resource "random_password" "db" {
  count   = var.enable_postgres ? 1 : 0
  length  = 24
  special = false
}

resource "google_sql_database_instance" "postgres" {
  count               = var.enable_postgres ? 1 : 0
  name                = "psql-${local.name}-${local.suffix}"
  database_version    = "POSTGRES_16"
  region              = var.region
  deletion_protection = false # fine for a class project, not for production

  settings {
    tier        = "db-f1-micro"
    user_labels = local.labels

    ip_configuration {
      ipv4_enabled = true
    }
  }

  depends_on = [google_project_service.apis]
}

resource "google_sql_database" "appdb" {
  count    = var.enable_postgres ? 1 : 0
  name     = "appdb"
  instance = google_sql_database_instance.postgres[0].name
}

resource "google_sql_user" "admin" {
  count    = var.enable_postgres ? 1 : 0
  name     = "psqladmin"
  instance = google_sql_database_instance.postgres[0].name
  password = random_password.db[0].result
}

# ---------------------------------------------------------------------------
# Outputs
# ---------------------------------------------------------------------------
output "app_url" {
  value = google_cloud_run_v2_service.app.uri
}

output "storage_bucket" {
  value = google_storage_bucket.storage.name
}
