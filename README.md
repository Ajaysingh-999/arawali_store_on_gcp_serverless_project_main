# ShopNova – Serverless E-Commerce on Google Cloud

Terraform + GitHub Actions port of the AWS "ShopNova" serverless storefront to **Google Cloud**.
Every AWS service was replaced by its GCP equivalent and every resource was renamed accordingly.

## AWS → GCP mapping

| Layer | AWS (original) | Google Cloud (this repo) |
|---|---|---|
| Edge / WAF | AWS WAF (managed rules + rate limit) | **Cloud Armor** (OWASP SQLi/XSS/LFI/RCE rules + 200 req/min/IP throttle) |
| CDN + routing | CloudFront | **Global external Application Load Balancer + Cloud CDN** (managed HTTPS certificate, HTTP→HTTPS redirect) |
| Frontend hosting | S3 (private, OAC) | **Cloud Storage** bucket behind a CDN backend bucket |
| API | API Gateway HTTP API | Load-balancer **URL map** (`/api/products*`, `/api/cart*`, `/api/orders*`) → serverless NEGs |
| Compute | Lambda (python3.12) | **Cloud Run functions (2nd gen)**, python312 |
| Products + cart DB | DynamoDB (+ GSI, TTL) | **Firestore** (native mode, TTL policy on `carts.expire_at`) |
| Orders DB | RDS MySQL + RDS Proxy | **Cloud SQL for MySQL** (private IP) via Cloud SQL Python Connector |
| Private networking | VPC, subnets, gateway endpoints | **VPC + Serverless VPC Access connector + private services access** |
| Login | Amazon Cognito | **Identity Platform** (Firebase Auth backend), e-mail + password, e-mail verification link |
| Events / queue | EventBridge bus + rule → SQS (+ DLQ) | **Pub/Sub** topic → push subscriptions (+ dead-letter topic) |
| Order e-mail | Lambda `notifier` + SMTP + SSM Parameter Store | Cloud Run function `notifier` + SMTP + **Secret Manager** |
| Secrets | Secrets Manager / SSM | **Secret Manager** |
| IAM | IAM roles per Lambda | **Service accounts per function** |
| Monitoring | CloudWatch alarms + dashboard + SNS e-mail | **Cloud Monitoring** alert policies + dashboard + e-mail channel |
| IaC state | S3 backend | **GCS backend** |
| CI/CD | GitHub Actions + AWS keys / OIDC | GitHub Actions + service-account key / **Workload Identity Federation** |

## Architecture

```mermaid
flowchart LR
  U[Users] --> LB[Global HTTPS Load Balancer<br/>+ Cloud Armor + Cloud CDN]
  LB -->|default| GCS[(Cloud Storage frontend)]
  LB -->|/api/products*| CAT[Function: catalog]
  LB -->|/api/cart*| CART[Function: cart]
  LB -->|/api/orders*| ORD[Function: orders<br/>VPC connector]
  CAT --> FSP[(Firestore products)]
  CART --> FSC[(Firestore carts)]
  CART -->|CheckoutRequested| PS[Pub/Sub topic: checkout]
  PS -->|push + DLQ| PROC[Function: order-processor<br/>VPC connector]
  PS -->|push| NOTIF[Function: notifier] --> SMTP[SMTP server email]
  PROC --> SQL[(Cloud SQL MySQL<br/>private IP)]
  ORD --> SQL
  U -. login .-> IDP[Identity Platform]
  GH[GitHub Actions] -->|terraform apply, gcloud storage rsync| LB
```

## Repo layout

```
terraform/          all infrastructure (VPC, Cloud SQL, Firestore, functions, Pub/Sub, LB, Armor, IAM, monitoring ...)
app/catalog         product catalog function            (Firestore)
app/cart            cart function + checkout publisher  (Firestore, Pub/Sub, token check in auth.py)
app/orders          orders API + order-processor        (Cloud SQL; one source, two entry points)
app/notifier        order confirmation e-mail over SMTP
frontend/           static ShopNova UI
data/products.json  seed data
scripts/            seed_products.py, bootstrap_gcp.sh
.github/workflows   deploy.yml, pr-plan.yml, destroy.yml, bucket.yml
```

## Prerequisites

- A Google Cloud project with **billing enabled** (you need Owner on it for the one-time setup)
- A GitHub account and this repo pushed to GitHub
- `gcloud` CLI for the bootstrap step (optional: Terraform ≥ 1.5 and Python 3.12 for local checks)

> **Cost warning.** Unlike the AWS version (almost everything scales to zero) a few GCP pieces are always-on:
> the load balancer forwarding rules, Cloud Armor policy, the Cloud SQL instance (`db-f1-micro`) and the
> Serverless VPC Access connector (2 × e2-micro). Expect very roughly **$60–80 per month** while it is deployed
> (check the Google Cloud pricing calculator for your region). Run the **Destroy** workflow when you are done.

---

## Step-by-step setup

> **Different region?** The default region is `us-central1`. To use another one (e.g. `asia-south1` Mumbai), change `GCP_REGION` and `TF_VAR_region`
> in the four workflow files and pass the same region as the 3rd argument of `bootstrap_gcp.sh`. Pick a region that supports Firestore, Cloud SQL and Cloud Run functions.

### Step 1 – Push the code to GitHub

```bash
cd gcp-serverless-ecommerce-smtp
git init
git add .
git commit -m "Initial commit: serverless e-commerce on Google Cloud"
git branch -M main
git remote add origin https://github.com/<your-username>/serverless-ecommerce-gcp.git
git push -u origin main
```

The first push starts the **Deploy** workflow and it fails until Steps 2–4 are done. That is expected; re-run it afterwards.

### Step 2 – Bootstrap Google Cloud (service account + state bucket, one time)

```bash
gcloud auth login
bash scripts/bootstrap_gcp.sh <PROJECT_ID> <STATE_BUCKET_NAME> us-central1
```

The script enables the bootstrap APIs, creates the deploy service account `github-actions-shopnova` (role `Owner` – fine for a learning
project, see "Tighten permissions"), creates the versioned Terraform state bucket and writes a key file `sa-key.json`.

Prefer no long-lived key? Use **Option B (Workload Identity Federation)** below instead of the key.

### Step 3 – Add GitHub secrets

Repo → **Settings → Secrets and variables → Actions → New repository secret**:

| Secret name | Value |
|---|---|
| `GCP_PROJECT_ID` | your project ID |
| `GCP_SA_KEY` | the full contents of `sa-key.json` (then delete the file) |
| `TF_STATE_BUCKET` | state bucket name from Step 2 |
| `ALARM_EMAIL` | e-mail that receives Cloud Monitoring alerts |
| `SMTP_HOST` | SMTP server, e.g. `smtp.gmail.com` or `smtp.sendgrid.net` |
| `SMTP_PORT` | `587` (STARTTLS) or `465` (SSL). **Port 25 is blocked on Google Cloud** |
| `SMTP_USERNAME` | SMTP login (Gmail: your address; SendGrid: `apikey`) |
| `SMTP_PASSWORD` | SMTP password (Gmail: 16-character **App Password**; SendGrid: the API key) |
| `SMTP_FROM_EMAIL` | "From" address of order e-mails (must be allowed by your SMTP provider) |
| `CUSTOM_DOMAIN` | *(optional)* your own domain. Leave unset to get `https://<ip>.sslip.io` automatically |

### Step 4 – Run the deployment

1. Repo → **Actions → Deploy → Run workflow** (or push to `main`).
2. The pipeline: `terraform init` → `validate` → `plan` → `apply` → seed Firestore products → write `frontend/config.js` (API key) → upload `frontend/` to Cloud Storage → invalidate Cloud CDN.
3. First run takes about **15–25 minutes** (Cloud SQL, VPC connector and 5 function builds are the slow parts).
4. The run **Summary** shows the **Site URL** and the load balancer IP.

### Step 5 – Wait for the HTTPS certificate (first deploy only)

The Google-managed certificate needs **10–60 minutes** after the load balancer exists. Until it is `ACTIVE` the browser shows an SSL error.

```bash
gcloud compute ssl-certificates list --global --project <PROJECT_ID>   # MANAGED_STATUS must become ACTIVE
```

With a **custom domain**: create an `A` record pointing to the `load_balancer_ip` output; the certificate is issued once DNS resolves.

### Step 6 – Verify

Open the Site URL, then:

1. **Create account** with an e-mail you can read → click the **verification link** in the e-mail (it opens the storefront and verifies the address) → **Log in**.
2. Add products to the cart → **Checkout**.
3. Within seconds you get the **order confirmation e-mail** and the order appears under **My orders** (stored in Cloud SQL).

API checks from a terminal (public endpoints need no login):

```bash
SITE=https://<your-site-host>
curl "$SITE/api/products"
curl "$SITE/api/products?category=electronics"
curl "$SITE/api/products?q=lamp"
curl -i "$SITE/api/cart"          # -> 401 Unauthorized without a token (expected)
```

### Step 7 – Destroy when finished

Actions → **Destroy** → Run workflow → type `destroy`. Afterwards delete the state bucket and the `github-actions-shopnova` service account manually.
(If the first destroy reports that the VPC/peering is still in use, simply run it again after a few minutes.)

---

## Option B – Workload Identity Federation instead of a key (recommended for real projects)

```bash
PROJECT_ID=<project-id>; PROJECT_NUMBER=$(gcloud projects describe $PROJECT_ID --format='value(projectNumber)')
REPO=<github-user>/<repo>

gcloud iam workload-identity-pools create github --project $PROJECT_ID --location global
gcloud iam workload-identity-pools providers create-oidc github-provider --project $PROJECT_ID --location global \
  --workload-identity-pool github --issuer-uri "https://token.actions.githubusercontent.com" \
  --attribute-mapping "google.subject=assertion.sub,attribute.repository=assertion.repository" \
  --attribute-condition "assertion.repository=='${REPO}'"

gcloud iam service-accounts add-iam-policy-binding github-actions-shopnova@${PROJECT_ID}.iam.gserviceaccount.com \
  --role roles/iam.workloadIdentityUser \
  --member "principalSet://iam.googleapis.com/projects/${PROJECT_NUMBER}/locations/global/workloadIdentityPools/github/attribute.repository/${REPO}"
```

Then add secrets `GCP_WIF_PROVIDER` = `projects/<PROJECT_NUMBER>/locations/global/workloadIdentityPools/github/providers/github-provider`
and `GCP_DEPLOY_SA` = `github-actions-shopnova@<PROJECT_ID>.iam.gserviceaccount.com`. In every workflow, replace the `credentials_json:` line of the
`google-github-actions/auth` step with the two commented lines below it (`workload_identity_provider`, `service_account`), and delete the `GCP_SA_KEY` secret.

## Tighten permissions (optional)

`Owner` is the quickest way to get going. Once it works, replace it with: `roles/compute.admin`, `roles/run.admin`, `roles/cloudfunctions.admin`,
`roles/cloudsql.admin`, `roles/datastore.owner`, `roles/pubsub.admin`, `roles/secretmanager.admin`, `roles/storage.admin`, `roles/vpcaccess.admin`,
`roles/servicenetworking.networksAdmin`, `roles/monitoring.admin`, `roles/firebaseauth.admin`, `roles/serviceusage.serviceUsageAdmin`,
`roles/apikeys.admin`, `roles/iam.serviceAccountAdmin`, `roles/iam.serviceAccountUser`, `roles/resourcemanager.projectIamAdmin`.

## How the key design choices differ from the AWS version

- **No API Gateway.** The load balancer's URL map routes each `/api/...` path straight to its function (serverless NEG). JWT checking moved **into the functions**
  (`app/cart/auth.py`, `app/orders/auth.py`): they verify the Identity Platform ID token and require `email_verified`. Per-IP throttling is done by Cloud Armor.
- **Functions are public at the IAM layer but reachable only through the load balancer** (`ingress = ALLOW_INTERNAL_AND_GCLB`). Push-triggered functions
  (`order-processor`, `notifier`) accept calls only from the Pub/Sub push service account.
- **Search without OpenSearch (unchanged idea).** Products live in Firestore. Category browsing uses an indexed equality filter; the name search is a
  substring match in the function – fine for a small catalogue.
- **Cloud SQL instead of RDS + RDS Proxy.** Cloud SQL has no RDS-Proxy equivalent on the Enterprise edition, so connections are bounded by
  `max_instance_count = 5` and `max_instance_request_concurrency = 1` on the two orders functions. The DB password is stored in **Secret Manager** and injected
  as an env var (the AWS version used IAM auth tokens). The `orders` table is created automatically on first connection and now has a unique `message_id`
  so a redelivered Pub/Sub message cannot create a duplicate order.
- **Login by verification link, not 6-digit code.** Identity Platform sends a link; the e-mail's link points back to the storefront (`callback_uri` in `auth.tf`)
  and `frontend/index.html` completes the verification (`?mode=verifyEmail&oobCode=…`). Passwords need ≥ 8 characters (checked in the browser).
- **Checkout flow:** `POST /api/cart/checkout` → cart function publishes `CheckoutRequested` to Pub/Sub → subscription `orders-sub` pushes to
  `order-processor` (retry with backoff, **5** attempts, then the `orders-dlq` topic – Pub/Sub's minimum, SQS used 3) → Cloud SQL. The same message is pushed by
  `notifier-sub` to `notifier`, which sends the confirmation through your SMTP server.
- **Frontend bucket is public-read.** Cloud CDN backend buckets read objects anonymously, so the static assets are world-readable (the AWS version kept S3
  private via OAC). Nothing but the static frontend lives in that bucket.
- **Cloud Armor covers the API backends**, not the static bucket (Cloud Armor WAF rules attach to backend services).
- **Single domain:** the load balancer serves the frontend and `/api/*` from one host, so no CORS is needed.
- **HTTPS host:** without `CUSTOM_DOMAIN` the site uses `https://<ip-with-dashes>.sslip.io` (a free wildcard-DNS service) so a Google-managed certificate can be issued
  without owning a domain. For anything real, use your own domain.

## Troubleshooting

| Symptom | Fix |
|---|---|
| Browser SSL error right after deploy | Managed certificate still `PROVISIONING` (10–60 min). See Step 5 |
| `CONFIGURATION_NOT_FOUND` / Identity Platform error on apply | Open Console → **Identity Platform** → **Enable** once for the project, then re-run Deploy |
| `Error 403 ... constraints/iam.allowedPolicyMemberDomains` on `allUsers` | Your organization blocks public invokers/buckets. Ask an admin for an exception on this project (the API functions and frontend bucket need `allUsers`) |
| Function build fails with permission errors | IAM changes can take a minute: re-run Deploy. The build service account `…-build` gets `logging.logWriter`, `artifactregistry.writer`, `storage.objectViewer` |
| `Database already exists` for Firestore `(default)` | The project already has a default database. Import it: `terraform import google_firestore_database.default "projects/<PROJECT_ID>/databases/(default)"` |
| `/api/orders` returns 500 or times out | Check logs of `shopnova-dev-orders` / `…-order-processor` in Cloud Run. Usual causes: VPC connector not ready yet, Cloud SQL still creating, wrong DB user/password |
| Orders never appear | Check the `shopnova-dev-orders-sub` subscription and the `…-orders-dlq-sub` dead-letter subscription in Pub/Sub; the `order-processor` logs show the insert error |
| No confirmation e-mail | Check `shopnova-dev-notifier` logs: `SMTPAuthenticationError` = wrong username/password (Gmail needs an App Password); `SMTPSenderRefused` = From address not allowed; timeout = wrong host/port (port 25 is blocked) |
| Verification link opens the wrong page | Identity Platform → Settings → e-mail template "action URL" must be `https://<your site host>/` (set by `callback_uri` in `auth.tf`) |
| `401 Unauthorized` in the UI | Token expired, or e-mail not yet verified; log out and log in again |
| Stale frontend after deploy | The workflow invalidates the CDN cache (`--async`); wait a minute and hard-refresh |
| Cloud SQL name error on re-create | Instance names are reserved for about a week after deletion; the random suffix in the name avoids this |
| `destroy` fails on VPC / peering | Re-run Destroy after a few minutes (Cloud SQL/connector release the network asynchronously) |

## Local commands (optional)

```bash
gcloud auth application-default login
export TF_VAR_project_id=<project-id> TF_VAR_alarm_email=you@example.com \
       TF_VAR_smtp_host=smtp.gmail.com TF_VAR_smtp_username=you@gmail.com \
       TF_VAR_smtp_password=<app-password> TF_VAR_smtp_from_email=you@gmail.com

cd terraform
terraform init -backend-config="bucket=<STATE_BUCKET>" -backend-config="prefix=shopnova/dev"
terraform fmt -recursive
terraform validate
terraform plan
terraform apply

# seed products + deploy the frontend by hand
cd ..
pip install -r scripts/requirements.txt && GOOGLE_CLOUD_PROJECT=<project-id> python scripts/seed_products.py
echo "window.APP_CONFIG={apiKey:'$(cd terraform && terraform output -raw api_key)'};" > frontend/config.js
gcloud storage rsync frontend "gs://$(cd terraform && terraform output -raw frontend_bucket)" --recursive --delete-unmatched-destination-objects
```

After the first successful run you may commit `terraform/.terraform.lock.hcl` to pin provider versions.
