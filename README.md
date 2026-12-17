# Bookings API

A small serverless app on AWS: an API that creates and reads bookings, and a report that totals them.

![Architecture](architecture.png)

| Part | AWS service | File |
|---|---|---|
| API, signed requests only | API Gateway | `api.tf` |
| Bookings API, bookings report, load generator | Lambda | `lambda.tf`, `src/` |
| Bookings table | DynamoDB | `dynamodb.tf` |
| Schedules for the load generator and the report | EventBridge Scheduler | `schedules.tf` |
| Permissions | IAM | `iam.tf` |
| Monthly cost alert | AWS Budgets | `budget.tf` |

## API

| Request | Does |
|---|---|
| `POST /bookings` | Creates a booking from `customer_id`, `service` and optional `notes` |
| `GET /bookings/{booking_id}` | Reads one booking |
| `GET /bookings?day=2026-01-31` | Lists up to 50 bookings of a day, today if left out |

Bookings are deleted automatically after about 7 days. Requests must be signed with AWS credentials from the same account.

## Tags

Every resource that supports tags gets these, set once in `variables.tf`: `env`, `owner`, `product`, `cost-center`, `backup`, `managed-by`,
`auto-stop`, `expiration-date`. `product` must be different for each architecture.

## Deploy

You need Terraform 1.10 or later, AWS CLI v2, and a role in the account that can create IAM roles.

1. Sign in: `aws configure sso --profile bookings` the first time, later `aws sso login --profile bookings`.
2. Create a private, versioned S3 bucket for the Terraform state. This is needed once.
3. Copy `terraform.tfvars.example` to `terraform.tfvars` and `backend.hcl.example` to `backend.hcl`, and fill them in. Git ignores both copies.
4. Run, in PowerShell:

```powershell
$env:AWS_PROFILE = "bookings"
$env:TF_DATA_DIR = "$env:LOCALAPPDATA\terraform-data\bookings-api"   # keeps downloads out of synced folders
terraform init "-backend-config=backend.hcl"
terraform plan "-out=bookings.tfplan"
terraform apply bookings.tfplan
```

Terraform stops if you are signed in to a different account from the one in `terraform.tfvars`.

## Stop or remove

- Stop the load generator and the report: set `traffic_enabled = false` in `terraform.tfvars`, then plan and apply. The table still costs money.
- Remove everything except the state bucket: `terraform destroy`. This deletes the bookings.

## Test

None of these need an AWS account.

```powershell
python -m pytest -q
terraform init "-backend=false"
terraform validate
terraform test
```
