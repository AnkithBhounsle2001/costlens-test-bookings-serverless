# Bookings API on Azure

A small serverless app on Azure: an API that creates and reads bookings, and a report that totals them. The AWS version
is on the `aws` branch.

![Architecture](architecture-azure.png)

| Part | Azure service | File |
|---|---|---|
| API gateway: Entra ID token and subscription key required, rate limit | API Management, Consumption tier | `apim.tf` |
| Bookings API, bookings report, load generator | Azure Functions, Flex Consumption plan | `functions.tf`, `src/` |
| Bookings store | Cosmos DB for NoSQL | `cosmos.tf` |
| API identity and app identities | Microsoft Entra ID, managed identities, Cosmos DB data roles | `identity.tf` |
| Logs and metrics | Log Analytics, Application Insights | `main.tf` |
| Monthly cost alert | Cost Management budget | `budget.tf` |

## API

| Request | Does |
|---|---|
| `POST /v1/bookings` | Creates a booking from `customer_id`, `service` and optional `notes` |
| `GET /v1/bookings/{booking_id}` | Reads one booking |
| `GET /v1/bookings?day=2026-01-31` | Lists up to 50 bookings of a day, today if left out |

Bookings are deleted automatically after 7 days. Only the load generator can call the API: API Management and the API app
both check that the Microsoft Entra ID token comes from its managed identity.

## Tags

Every resource that supports tags gets these, set once in `variables.tf`: `env`, `owner`, `product`, `cost-center`,
`backup`, `managed-by`, `auto-stop`, `expiration-date`. `product` must be different for each architecture.

## Access you need

- **Contributor** on the subscription, or on one resource group (then set `create_resource_group = false`).
  No role assignments are needed: the apps reach storage with its connection string and Cosmos DB through its own data roles.
- Permission to create an **app registration** in Microsoft Entra ID.
- These resource providers registered in the subscription: `Microsoft.ApiManagement`, `Microsoft.DocumentDB`,
  `Microsoft.Web`, `Microsoft.Storage`, `Microsoft.Insights`, `Microsoft.OperationalInsights`, `Microsoft.ManagedIdentity`,
  `Microsoft.Consumption`.
- The region must offer the Flex Consumption plan: `az functionapp list-flexconsumption-locations -o table`.

## Deploy

You need Terraform 1.10 or later and the Azure CLI. Run these in PowerShell from this folder.

1. Sign in and pick the subscription:

   ```powershell
   az login
   az account set --subscription "<subscription ID>"
   ```

2. Create a storage account for the Terraform state. This is needed once and is shared by every architecture;
   each one keeps its own state file (`key` in `backend.hcl`).

   ```powershell
   $tags = "env=prod", "owner=ankith", "product=bookings-api", "cost-center=cc-101", "backup=false", "managed-by=manual", "auto-stop=false", "expiration-date=never"
   az group create --name finops-costlens-tfstate --location centralindia --tags $tags
   az storage account create --name <state storage account name> --resource-group finops-costlens-tfstate --location centralindia --sku Standard_LRS --min-tls-version TLS1_2 --allow-blob-public-access false --tags $tags
   az storage container create --name tfstate --account-name <state storage account name> --auth-mode key
   ```

3. Copy `terraform.tfvars.example` to `terraform.tfvars` and `backend.hcl.example` to `backend.hcl`, and fill them in.
   Git ignores both copies.

4. Create the infrastructure:

   ```powershell
   $env:TF_DATA_DIR = "$env:LOCALAPPDATA\terraform-data\bookings-api-azure"   # keeps downloads out of synced folders
   terraform init "-backend-config=backend.hcl"
   terraform plan "-out=bookings.tfplan"
   terraform apply bookings.tfplan
   ```

   Terraform works only in the subscription in `terraform.tfvars`.

5. Upload the function code: `.\deploy-code.ps1`. Azure installs the Python packages for each app.

## Stop or remove

- Stop the load generator and the report: set `traffic_enabled = false` in `terraform.tfvars`, then plan and apply.
  Cosmos DB still costs money while it holds its capacity.
- Remove everything except the state storage: `terraform destroy`. This deletes the bookings.
- API Management keeps a deleted instance for 48 hours, and its name can't be reused until then. To remove it at once:
  `az apim deletedservice purge --service-name <name> --location centralindia`.

## Test

None of these need an Azure subscription.

```powershell
python -m pytest -q
terraform init "-backend=false"
terraform validate
terraform test
```
