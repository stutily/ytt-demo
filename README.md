# YTT to Terraform Demo

This project demonstrates how to use [YTT (YAML Templating Tool)](https://carvel.dev/ytt/) to generate standardized Terraform configurations for multiple teams and environments in GCP.

## Project Structure

```
.
├── README.md                 # This documentation
├── schema.yaml               # YTT data schema for validation
├── render.sh                 # Main rendering script
├── configs/                  # Team and environment configurations
│   └── sales/                # Example team: Sales
│       ├── base.yaml         # Shared configuration for all environments
│       ├── dev.yaml          # Development environment overrides
│       └── prod.yaml         # Production environment overrides
├── templates/                # YTT templates that generate Terraform files
│   ├── 00_validate.txt       # Input validation (runs first, no output)
│   ├── terraform.txt         # Provider and backend configuration
│   ├── buckets.txt           # Cloud Storage bucket resources
│   ├── cloudsql.txt          # Cloud SQL database resources
│   ├── serviceaccount.txt    # Service account resources
│   └── iam.txt               # IAM binding resources
└── render/                   # Output directory for generated Terraform
    └── sales/
        ├── dev/              # Development environment Terraform files
        └── prod/             # Production environment Terraform files
```

## Requirements

- [ytt](https://carvel.dev/ytt/) >= 0.45.0 - For YAML templating
- [terraform](https://www.terraform.io/) >= 1.0 (optional) - For validation and formatting
- bash >= 4.0

### Installing YTT

```bash
# macOS
brew tap carvel-dev/carvel
brew install ytt

# Linux
curl -L https://carvel.dev/install.sh | K14SIO_INSTALL_BIN_DIR=/usr/local/bin bash

# Or download directly from GitHub releases
curl -L -o ytt https://github.com/carvel-dev/ytt/releases/download/v0.49.0/ytt-linux-amd64
chmod +x ytt
sudo mv ytt /usr/local/bin/
```

## Configuration Structure

### Base Configuration (`configs/<team>/base.yaml`)

Contains shared values that are common across all environments:

```yaml
#@ load("@ytt:data", "data")
#@data/values
---
team: sales

buckets:
  - name: example-logs
  - name: example-data

databases:
  - name: example-db
    engine: POSTGRES_15
    tier: db-custom-1-3840

service_accounts:
  - name: example-app
  - name: example-ci

iam:
  - member: serviceAccount:example-app@${project}.iam.gserviceaccount.com
    role: roles/storage.admin
```

### Environment Configuration (`configs/<team>/dev.yaml`, `prod.yaml`)

Environment-specific overrides that extend the base configuration:

```yaml
#@ load("@ytt:overlay", "overlay")

#@data/values
---
# REQUIRED: GCP Project ID
project: sales-dev

# Additional buckets - appended to base buckets
#@overlay/match missing_ok=True
buckets:
  #@overlay/append
  - name: example-dev-testing
```

## How Configuration Merging Works

YTT uses overlays to merge configuration files:

1. **Scalar values** (strings, numbers, booleans): Environment config **replaces** base config
2. **Arrays** with `#@overlay/append`: Environment items are **appended** to base items
3. **Objects**: Environment config **merges** with base config

### Example: Bucket Merging

- Base has: `example-logs`, `example-data`
- Dev adds: `example-dev-testing`
- Prod adds: `example-backups`

**Result for Dev:** 3 buckets (`example-logs`, `example-data`, `example-dev-testing`)
**Result for Prod:** 3 buckets (`example-logs`, `example-data`, `example-backups`)

## Validation

The rendering process validates that:

1. **`project` is required** for environment configs (dev/prod) but not for base
2. **`team` name must be set**
3. **All resource names must be non-empty**
4. **IAM bindings must have both `member` and `role`**

If validation fails, the rendering will stop with an error message:

```
ytt: Error: Evaluating text template:
- fail: project must be set for environment configurations
    in validate_not_empty
      00_validate.txt:10 | fail("{} must be set for environment configurations".format(field_name))
```

## Usage

### Render All Configurations

```bash
./render.sh all
```

This will:
1. Find all teams in `configs/`
2. For each team, find all environment configs (excluding `base.yaml`)
3. Render YTT templates with merged configuration
4. Format the output with `terraform fmt` (if terraform is available)
5. Validate with `terraform validate` (if terraform is available)

### Render a Specific Team/Environment

```bash
./render.sh render sales dev
./render.sh render sales prod
```

### Clean Rendered Files

```bash
./render.sh clean
```

### View Help

```bash
./render.sh help
```

## Generated Terraform Resources

### `terraform.tf`
- Terraform version constraints
- Google Cloud provider configuration
- GCS backend for state storage (bucket name: `{project}-tfstate`)
- Local variables for project and team

**Note:** The GCS backend bucket (`{project}-tfstate`) must be created before running `terraform init`. You can create it manually or with a bootstrap script.

### `buckets.tf`
- `google_storage_bucket` resources
- Versioning enabled
- 90-day lifecycle policy
- Uniform bucket-level access

### `cloudsql.tf`
- `google_sql_database_instance` resources
- `google_sql_database` resources
- Backup configuration
- Private networking

### `serviceaccount.tf`
- `google_service_account` resources

### `iam.tf`
- `google_project_iam_member` resources

## Adding a New Team

1. Create a new directory: `configs/<team-name>/`
2. Create `base.yaml` with shared configuration
3. Create environment files: `dev.yaml`, `prod.yaml`, etc.
4. Run `./render.sh all` or `./render.sh render <team-name> <env>`

### Example: Adding a Marketing Team

```bash
mkdir -p configs/marketing

# Create base.yaml
cat > configs/marketing/base.yaml << 'EOF'
#@ load("@ytt:data", "data")
#@data/values
---
team: marketing

buckets:
  - name: marketing-assets
  - name: marketing-reports

service_accounts:
  - name: marketing-app

iam:
  - member: serviceAccount:marketing-app@${project}.iam.gserviceaccount.com
    role: roles/storage.objectViewer
EOF

# Create dev.yaml
cat > configs/marketing/dev.yaml << 'EOF'
#@ load("@ytt:overlay", "overlay")

#@data/values
---
project: marketing-dev
EOF

# Render
./render.sh render marketing dev
```

## Customizing Templates

Templates are located in `templates/` and use YTT text templating syntax:

- `(@= expression @)` - Outputs the value of an expression
- `(@ for item in list: @)` / `(@ end @)` - Loops
- `(@- ... -@)` - Trims whitespace
- `(@ load("@ytt:data", "data") @)` - Loads the data module

### Example: Customizing the Bucket Template

Edit `templates/buckets.txt`:

```hcl
(@ load("@ytt:data", "data") @)
# Cloud Storage Bucket Resources

(@ for bucket in data.values.buckets: @)
resource "google_storage_bucket" "(@= bucket.name.replace("-", "_") @)" {
  name     = "${local.project}-(@= bucket.name @)"
  location = "US"
  # Add your customizations here
}
(@ end @)
```

## Schema Reference

The schema (`schema.yaml`) defines the structure and defaults for configuration values:

| Field | Type | Required | Default | Description |
|-------|------|----------|---------|-------------|
| `team` | string | Yes | `""` | Team name |
| `project` | string | Yes (env only) | `null` | GCP project ID |
| `buckets` | array | No | `[]` | List of bucket configs |
| `buckets[].name` | string | Yes | `""` | Bucket name |
| `databases` | array | No | `[]` | List of database configs |
| `databases[].name` | string | Yes | `""` | Database name |
| `databases[].engine` | string | No | `"POSTGRES_15"` | Database engine |
| `databases[].tier` | string | No | `"db-custom-1-3840"` | Instance tier |
| `service_accounts` | array | No | `[]` | List of service account configs |
| `service_accounts[].name` | string | Yes | `""` | Service account ID |
| `iam` | array | No | `[]` | List of IAM bindings |
| `iam[].member` | string | Yes | `""` | IAM member |
| `iam[].role` | string | Yes | `""` | IAM role |

## Edge Cases and Considerations

### Project Validation
- The `project` field is **required** for environment configs (dev, prod, etc.)
- The `project` field is **not required** for base.yaml (it won't be rendered directly)
- If you try to render with only base.yaml, validation will fail

### IAM Member Substitution
- IAM members can use `${project}` placeholder
- The placeholder is replaced with the actual project ID during rendering
- Example: `serviceAccount:app@${project}.iam.gserviceaccount.com` becomes `serviceAccount:app@sales-dev.iam.gserviceaccount.com`

### Resource Naming
- Hyphens in resource names are converted to underscores for Terraform resource identifiers
- The actual GCP resource names preserve hyphens
- Example: bucket name `example-logs` creates resource `google_storage_bucket.example_logs` with name `${local.project}-example-logs`

### Empty Arrays
- Empty arrays in configs are valid and will result in no resources of that type
- Base config can define common resources; env configs can override with empty arrays if needed

## Troubleshooting

### "project must be set for environment configurations"
Ensure your environment config (dev.yaml, prod.yaml) includes a `project` field with a non-empty value.

### "bucket name cannot be empty"
Check that all bucket entries have a `name` field with a value. The actual error will read: "bucket name must be set for environment configurations".

### YTT rendering fails with overlay errors
Ensure overlay annotations are properly formatted:
- `#@overlay/match missing_ok=True` before the parent key
- `#@overlay/append` before array items you want to add

### Terraform validation fails
This is separate from YTT rendering. Check:
1. Generated `.tf` files for syntax errors
2. That terraform is properly installed
3. That you have network access for provider downloads

## License

MIT License