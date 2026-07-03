# GCP Billing Kill Switch

## Prerequisites

- A Google Cloud Project
- Billing Account attached to the project
- Owner access to the project and Billing Account
- Cloud Shell (recommended)

---

## Installation

### 1. Clone the repository

```bash
git clone https://github.com/nayanbamnote/kill-switch-gcp.git
cd kill-switch-gcp
```

### 2. Make the installer executable

```bash
chmod +x install.sh
```

### 3. Run the installer

```bash
./install.sh
```

You will be prompted for:

- Project ID
- Billing Account ID
- Budget Amount : 1,00,00,000

Example:

```
Project ID: my-gcp-project
Billing Account ID: 000000-111111-222222
Budget Amount: 1000
```

---

## What the installer creates

- Enables required Google Cloud APIs
- Creates required Service Accounts
- Grants IAM permissions
- Grants Billing Administrator role
- Creates Pub/Sub Topic
- Deploys Cloud Function (Gen2)
- Configures Cloud Run authentication
- Creates/Updates Pub/Sub Push Subscription
- Creates Billing Budget connected to Pub/Sub

---

## Verify

After completion, verify:

- Cloud Function deployed
- Pub/Sub Topic created
- Pub/Sub Subscription created
- Billing Budget created
- Authentication enabled on the function

---

## Re-running

The installer is idempotent.

Running it again will:

- Skip existing resources
- Update existing subscriptions
- Redeploy the Cloud Function
- Create the Billing Budget only if it does not already exist


------------

Going forward (recommended workflow)

Local PC (development):

git add .
git commit -m "Added Cloud Function deployment"
git push

Cloud Shell (testing):

git reset --hard HEAD
git pull
chmod +x install.sh
./install.sh

This ensures Cloud Shell is always a clean copy of your repository.