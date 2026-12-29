#!/bin/bash

set -euo pipefail

#############################################
# Colors
#############################################

RED='\033[0;31m'
GREEN='\033[0;32m'
BLUE='\033[1;34m'
YELLOW='\033[1;33m'
NC='\033[0m'

#############################################
# Helper Functions
#############################################

wait_for_service_account() {

    local EMAIL="$1"

    echo "Waiting for $EMAIL..."

    until gcloud iam service-accounts describe "$EMAIL" >/dev/null 2>&1
    do
        sleep 2
    done

    echo "✓ $EMAIL is ready."

}

trim() {
    local VALUE="$1"
    VALUE="${VALUE#"${VALUE%%[![:space:]]*}"}"
    VALUE="${VALUE%"${VALUE##*[![:space:]]}"}"
    printf '%s' "$VALUE"
}

contains_target_id() {
    local NEEDLE="$1"
    local ID

    for ID in "${TARGET_IDS[@]+"${TARGET_IDS[@]}"}"; do
        if [ "$ID" = "$NEEDLE" ]; then
            return 0
        fi
    done

    return 1
}

add_target_id() {
    local ID
    ID="$(trim "$1")"

    if [ -z "$ID" ]; then
        return
    fi

    if contains_target_id "$ID"; then
        return
    fi

    TARGET_IDS+=("$ID")
}

add_target_ids_from_input() {
    local INPUT="$1"
    local PART
    local OLD_IFS="$IFS"

    IFS=','
    for PART in $INPUT; do
        add_target_id "$PART"
    done
    IFS="$OLD_IFS"
}

#############################################
# Banner
#############################################

echo -e "${BLUE}"
echo "======================================"
echo " GCP Billing Kill Switch Installer"
echo "======================================"
echo -e "${NC}"

#############################################
# Input
#############################################

read -p "Host Project ID: " HOST_PROJECT_ID
read -p "Billing Account ID: " BILLING_ACCOUNT
read -p "Budget Amount (USD): " BUDGET

HOST_PROJECT_ID="$(trim "$HOST_PROJECT_ID")"
BILLING_ACCOUNT="$(trim "$BILLING_ACCOUNT")"
BUDGET="$(trim "$BUDGET")"

echo "Monitor Project IDs:"
echo "  Enter comma-separated IDs, or one ID per line. Submit a blank line when finished."

TARGET_IDS=()

while true; do
    read -r -p "> " MONITOR_INPUT || true
    MONITOR_INPUT="$(trim "$MONITOR_INPUT")"

    if [ -z "$MONITOR_INPUT" ]; then
        break
    fi

    add_target_ids_from_input "$MONITOR_INPUT"
done

#############################################
# Validate input
#############################################

if [ -z "$HOST_PROJECT_ID" ]; then
    echo -e "${RED}Host Project ID is required.${NC}"
    exit 1
fi

if [ "${#TARGET_IDS[@]}" -eq 0 ]; then
    echo -e "${RED}At least one monitor project ID is required.${NC}"
    exit 1
fi

if ! gcloud projects describe "$HOST_PROJECT_ID" >/dev/null 2>&1; then
    echo -e "${RED}Unable to describe host project: $HOST_PROJECT_ID${NC}"
    exit 1
fi

for TARGET_ID in "${TARGET_IDS[@]}"; do
    if [ -z "$TARGET_ID" ]; then
        echo -e "${RED}Monitor project ID cannot be empty.${NC}"
        exit 1
    fi

    if ! gcloud projects describe "$TARGET_ID" >/dev/null 2>&1; then
        echo -e "${RED}Unable to describe monitor project: $TARGET_ID${NC}"
        exit 1
    fi
done

if contains_target_id "$HOST_PROJECT_ID"; then
    echo -e "${YELLOW}Warning: host project $HOST_PROJECT_ID is also in the monitor list and will be detached last.${NC}"
fi

TARGET_PROJECT_IDS=""
FILTER_PROJECTS=""

for TARGET_ID in "${TARGET_IDS[@]}"; do
    if [ -z "$TARGET_PROJECT_IDS" ]; then
        TARGET_PROJECT_IDS="$TARGET_ID"
        FILTER_PROJECTS="projects/$TARGET_ID"
    else
        TARGET_PROJECT_IDS="$TARGET_PROJECT_IDS,$TARGET_ID"
        FILTER_PROJECTS="$FILTER_PROJECTS,projects/$TARGET_ID"
    fi
done

REGION="us-central1"

#############################################
# Configure project
#############################################

echo -e "${GREEN}Setting project...${NC}"

gcloud config set project "$HOST_PROJECT_ID"

PROJECT_NUMBER=$(gcloud projects describe "$HOST_PROJECT_ID" \
--format="value(projectNumber)")

echo "Project Number: $PROJECT_NUMBER"

#############################################
# Enable APIs
#############################################

echo -e "${GREEN}Enabling APIs...${NC}"

gcloud services enable \
cloudbilling.googleapis.com \
billingbudgets.googleapis.com \
pubsub.googleapis.com \
cloudfunctions.googleapis.com \
run.googleapis.com \
artifactregistry.googleapis.com \
cloudbuild.googleapis.com \
eventarc.googleapis.com \
iam.googleapis.com

#############################################
# Variables
#############################################

FUNCTION_SA="billing-kill-switch-sa"
INVOKER_SA="kill-switch-invoker-sa"

TOPIC="budget-alert-topic"

FUNCTION="billing-kill-switch-func"

SUBSCRIPTION="billing-kill-switch-sub"

#############################################
# Create Service Accounts
#############################################

echo -e "${GREEN}Creating service accounts...${NC}"

if ! gcloud iam service-accounts describe \
$FUNCTION_SA@$HOST_PROJECT_ID.iam.gserviceaccount.com \
>/dev/null 2>&1
then

gcloud iam service-accounts create $FUNCTION_SA \
--display-name="Billing Kill Switch"

fi

if ! gcloud iam service-accounts describe \
$INVOKER_SA@$HOST_PROJECT_ID.iam.gserviceaccount.com \
>/dev/null 2>&1
then

gcloud iam service-accounts create $INVOKER_SA \
--display-name="Kill Switch Invoker"

fi

#############################################
# Wait for IAM propagation
#############################################

wait_for_service_account \
"$FUNCTION_SA@$HOST_PROJECT_ID.iam.gserviceaccount.com"

wait_for_service_account \
"$INVOKER_SA@$HOST_PROJECT_ID.iam.gserviceaccount.com"

#############################################
# IAM Roles
#############################################

echo -e "${GREEN}Granting IAM roles...${NC}"

gcloud projects add-iam-policy-binding $HOST_PROJECT_ID \
--member="serviceAccount:$FUNCTION_SA@$HOST_PROJECT_ID.iam.gserviceaccount.com" \
--role="roles/billing.projectManager"

gcloud projects add-iam-policy-binding $HOST_PROJECT_ID \
--member="serviceAccount:$INVOKER_SA@$HOST_PROJECT_ID.iam.gserviceaccount.com" \
--role="roles/run.invoker"

#############################################
# Billing Administrator
#############################################

echo -e "${GREEN}Grant Billing Administrator...${NC}"

gcloud beta billing accounts add-iam-policy-binding \
$BILLING_ACCOUNT \
--member="serviceAccount:$FUNCTION_SA@$HOST_PROJECT_ID.iam.gserviceaccount.com" \
--role="roles/billing.admin"

#############################################
# PubSub Topic
#############################################

echo -e "${GREEN}Creating Pub/Sub Topic...${NC}"

if ! gcloud pubsub topics describe "$TOPIC" >/dev/null 2>&1
then
    gcloud pubsub topics create "$TOPIC"
else
    echo "Pub/Sub topic already exists."
fi

#############################################
# Grant Cloud Build Builder Role
#############################################

echo -e "${GREEN}Granting Cloud Build Builder role...${NC}"

BUILD_SA="${PROJECT_NUMBER}-compute@developer.gserviceaccount.com"

gcloud projects add-iam-policy-binding "$HOST_PROJECT_ID" \
--member="serviceAccount:$BUILD_SA" \
--role="roles/cloudbuild.builds.builder"

#############################################
# Deploy Cloud Function
#############################################

echo -e "${GREEN}Deploying Cloud Function...${NC}"

gcloud functions deploy $FUNCTION \
--gen2 \
--runtime=python312 \
--region=$REGION \
--source=. \
--entry-point=stop_billing \
--trigger-http \
--service-account=$FUNCTION_SA@$HOST_PROJECT_ID.iam.gserviceaccount.com \
--set-env-vars="^|^HOST_PROJECT_ID=$HOST_PROJECT_ID|TARGET_PROJECT_IDS=$TARGET_PROJECT_IDS" \
--max-instances=1 \
--no-allow-unauthenticated

#############################################
# Get Function URL
#############################################

echo -e "${GREEN}Getting Function URL...${NC}"

FUNCTION_URL=$(gcloud functions describe "$FUNCTION" \
  --gen2 \
  --region="$REGION" \
  --format="value(url)")

echo "Function URL: $FUNCTION_URL"

#############################################
# Grant Cloud Run Invoker
#############################################

echo -e "${GREEN}Granting Cloud Run Invoker permission...${NC}"

gcloud run services add-iam-policy-binding "$FUNCTION" \
--region="$REGION" \
--member="serviceAccount:$INVOKER_SA@$HOST_PROJECT_ID.iam.gserviceaccount.com" \
--role="roles/run.invoker"

#############################################
# Create / Update Pub/Sub Push Subscription
#############################################

echo -e "${GREEN}Configuring Pub/Sub Push Subscription...${NC}"

if gcloud pubsub subscriptions describe "$SUBSCRIPTION" >/dev/null 2>&1
then

    echo "Subscription already exists. Updating..."

    gcloud pubsub subscriptions update "$SUBSCRIPTION" \
        --push-endpoint="$FUNCTION_URL" \
        --push-auth-service-account="$INVOKER_SA@$HOST_PROJECT_ID.iam.gserviceaccount.com" \
        --expiration-period=never

else

    echo "Creating subscription..."

    gcloud pubsub subscriptions create "$SUBSCRIPTION" \
        --topic="$TOPIC" \
        --push-endpoint="$FUNCTION_URL" \
        --push-auth-service-account="$INVOKER_SA@$HOST_PROJECT_ID.iam.gserviceaccount.com" \
        --expiration-period=never

fi

#############################################
# Create / Update Billing Budget
#############################################

echo -e "${GREEN}Configuring Billing Budget...${NC}"

BUDGET_NAME="Billing Kill Switch Budget"

EXISTING_BUDGET=$(gcloud beta billing budgets list \
    --billing-account="$BILLING_ACCOUNT" \
    --filter="displayName=\"$BUDGET_NAME\"" \
    --format="value(name)" | head -n 1)

if [ -n "$EXISTING_BUDGET" ]; then

    echo "Billing budget already exists. Updating amount and project filters..."

    gcloud beta billing budgets update "$EXISTING_BUDGET" \
        --billing-account="$BILLING_ACCOUNT" \
        --budget-amount="$BUDGET" \
        --filter-projects="$FILTER_PROJECTS" \
        --all-updates-rule-pubsub-topic="projects/$HOST_PROJECT_ID/topics/$TOPIC"

else

    echo "Creating billing budget..."

    gcloud beta billing budgets create \
        --billing-account="$BILLING_ACCOUNT" \
        --display-name="$BUDGET_NAME" \
        --budget-amount="$BUDGET" \
        --calendar-period=year \
        --credit-types-treatment=exclude-all-credits \
        --threshold-rule=percent=1.0 \
        --filter-projects="$FILTER_PROJECTS" \
        --all-updates-rule-pubsub-topic="projects/$HOST_PROJECT_ID/topics/$TOPIC"

fi

#############################################
# Finished
#############################################

echo

echo -e "${GREEN}"
echo "======================================"
echo "Installation Complete"
echo "======================================"

echo "Host Project : $HOST_PROJECT_ID"
echo "Monitor      : $TARGET_PROJECT_IDS"
echo "Billing      : $BILLING_ACCOUNT"
echo "Budget       : $BUDGET"

echo -e "${NC}"
