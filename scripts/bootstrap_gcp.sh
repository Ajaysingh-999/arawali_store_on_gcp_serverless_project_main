#!/usr/bin/env bash
# One-time setup for GitHub Actions deployments (replaces README steps "access keys" + "state bucket").
#
# Usage:  bash scripts/bootstrap_gcp.sh <PROJECT_ID> <STATE_BUCKET_NAME> [REGION]
# Needs:  gcloud CLI, logged in as a project Owner (gcloud auth login), billing enabled on the project.
# Output: sa-key.json  (-> GitHub secret GCP_SA_KEY; delete the file afterwards)
set -euo pipefail

PROJECT_ID="${1:?usage: bootstrap_gcp.sh <PROJECT_ID> <STATE_BUCKET_NAME> [REGION]}"
BUCKET="${2:?usage: bootstrap_gcp.sh <PROJECT_ID> <STATE_BUCKET_NAME> [REGION]}"
REGION="${3:-us-central1}"
SA_NAME="github-actions-shopnova"
SA_EMAIL="${SA_NAME}@${PROJECT_ID}.iam.gserviceaccount.com"

gcloud config set project "$PROJECT_ID" >/dev/null

echo "==> Enabling bootstrap APIs"
gcloud services enable \
  serviceusage.googleapis.com cloudresourcemanager.googleapis.com \
  iam.googleapis.com storage.googleapis.com

echo "==> Creating deploy service account $SA_EMAIL"
gcloud iam service-accounts describe "$SA_EMAIL" >/dev/null 2>&1 || \
  gcloud iam service-accounts create "$SA_NAME" --display-name "GitHub Actions - ShopNova"

# Owner is the quickest way to get started (like AdministratorAccess on AWS).
# Tighten it later: see "Tighten permissions" in the README.
gcloud projects add-iam-policy-binding "$PROJECT_ID" \
  --member "serviceAccount:${SA_EMAIL}" --role roles/owner --condition=None >/dev/null

echo "==> Creating Terraform state bucket gs://$BUCKET"
gcloud storage buckets describe "gs://$BUCKET" >/dev/null 2>&1 || {
  gcloud storage buckets create "gs://$BUCKET" --location "$REGION" \
    --uniform-bucket-level-access --public-access-prevention
  gcloud storage buckets update "gs://$BUCKET" --versioning
}

echo "==> Creating service account key sa-key.json"
gcloud iam service-accounts keys create sa-key.json --iam-account "$SA_EMAIL"

cat <<MSG

Done. Add these GitHub secrets (Settings -> Secrets and variables -> Actions):
  GCP_PROJECT_ID  = $PROJECT_ID
  TF_STATE_BUCKET = $BUCKET
  GCP_SA_KEY      = (the full contents of sa-key.json)
Then delete sa-key.json from your machine.
MSG
