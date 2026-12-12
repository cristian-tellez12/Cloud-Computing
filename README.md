[README.md](https://github.com/user-attachments/files/36248688/README.md)
# Cloud Computing Final Project: Snake on Azure with Terraform

A browser-based Snake game, deployed to Microsoft Azure with Terraform. This repo also contains Terraform for deploying the same app to AWS and Google Cloud (GCP). Those two are written but not deployed.

## The app

A single-page Snake game served by a small Node.js server.

- Choose a map size, number of apples, and a color theme from the start menu
- Controls: arrow keys or WASD, swipe on a phone, Space to go back to the menu after a game over
- The page title shows which environment is running (for example "Snake (dev)"), read from the `ENVIRONMENT` setting

Files are in `app/`: `index.html` (the game), `server.js` (serves the page, listens on the port Azure provides), and `package.json`.

## Repo layout

| Path | What it is |
|---|---|
| `main.tf`, `providers.tf`, `variables.tf`, `outputs.tf` | Azure Terraform (deployed) |
| `environments/` | Per-environment variable files (dev and prod) |
| `app/` | The application source code |
| `aws/` | AWS Terraform (written, not deployed) |
| `gcp/` | GCP Terraform (written, not deployed) |

## Azure (deployed)

Terraform creates:

- Resource group
- Log Analytics workspace and Application Insights (monitoring)
- App Service plan and Linux web app running Node.js
- Storage account
- Optional Azure SQL and PostgreSQL servers, off by default (`enable_sql`, `enable_postgres`) because this app does not use a database

Dev and prod are separate Terraform workspaces, each with its own variable file in `environments/`. A precondition in `main.tf` stops you from applying with the wrong workspace. A random suffix keeps globally unique names from colliding.

### How it was deployed

```
az login
terraform init
terraform workspace select dev
terraform plan  "-var-file=environments/dev.tfvars"
terraform apply "-var-file=environments/dev.tfvars"
```

Terraform builds the infrastructure only, so the code is uploaded separately as a zip:

```
cd app
zip app.zip index.html server.js package.json
az webapp deploy --resource-group rg-webapp-dev --name app-webapp-dev-lm2by --src-path app.zip --type zip
```

(On Windows PowerShell, use `Compress-Archive -Path index.html, server.js, package.json -DestinationPath app.zip -Force` for the zip step.)

Live URL while it was running: https://app-webapp-dev-lm2by.azurewebsites.net

The Azure resources were torn down after submission with `terraform destroy` to save credits, so that URL may no longer work.

## AWS and GCP (written, not deployed)

These mirror the Azure setup. They were checked with `terraform init -backend=false` and `terraform validate`, which need no cloud account, but they were never applied.

| Azure | AWS (`aws/`) | GCP (`gcp/`) |
|---|---|---|
| App Service plan + Linux web app | Elastic Beanstalk (Node.js) | Cloud Run |
| Application Insights + Log Analytics | CloudWatch log group | Cloud Logging (automatic with Cloud Run) |
| Storage account | S3 bucket, public access blocked | Cloud Storage bucket, public access prevented |
| Azure SQL / PostgreSQL | RDS PostgreSQL (optional) | Cloud SQL PostgreSQL (optional) |

Notes:

- The GCP version runs a container, so `container_image` defaults to Google's hello-world placeholder. A real deployment would build this app into an image and point the variable at it. It also needs a `project_id` value.
- Some settings are shortcuts for a class project, such as skipping the final database snapshot and disabling deletion protection. They would be changed for production.

## Cleaning up

```
terraform workspace select dev
terraform destroy "-var-file=environments/dev.tfvars"
```

Repeat for any other workspace that was deployed, then confirm in the Azure portal that the resource groups are gone.
