# GCP Billing Kill Switch

This project deploys a billing kill switch in a host Google Cloud project. It tracks the **combined** spend of the monitor projects you select. When that shared budget is exceeded, it detaches every selected monitor project from the billing account.

## Prerequisites

- A Google Cloud host project for the Cloud Function, Pub/Sub topic, and service accounts
- One or more monitor projects linked to the same billing account
- The billing account ID, in the form `000000-111111-222222`
- Owner access to the host project, the monitor projects, and the billing account
- `gcloud` installed and authenticated
- Cloud Shell (recommended)

Keep the host project separate from the monitor projects when possible. The host project stays billed so the kill switch remains available after the monitor projects are detached.

---

## Installation

### 1. Clone the repository

```bash
git clone https://github.com/nayanbamnote/kill-switch-gcp-multi-project.git
cd kill-switch-gcp-multi-project
```

### 2. Authenticate and confirm access

```bash
gcloud auth login
gcloud auth list
```

Confirm that the signed-in account can access the host project, each monitor project, and the billing account.

### 3. Make the installer executable

```bash
chmod +x install.sh
```

### 4. Run the installer

```bash
./install.sh
```

You will be prompted for:

- Host Project ID
- Billing Account ID
- Budget Amount (USD)
- Monitor Project IDs

Enter monitor project IDs as a comma-separated list, or one ID per line. Submit a blank line when finished. At least one monitor project is required.

The budget tracks only the selected monitor projects. Host project spend is excluded unless the host project is also listed as a monitor project.

If the host project ID is also entered as a monitor project, the installer warns you and the function detaches that host project last.

Example:

```
Host Project ID: my-kill-switch-host
Billing Account ID: 000000-111111-222222
Budget Amount (USD): 1000
Monitor Project IDs:
  Enter comma-separated IDs, or one ID per line. Submit a blank line when finished.
> project-a,project-b,project-c,project-d
>
```

---

## What the installer creates

On the host project:

- Enables the required Google Cloud APIs
- Creates the `billing-kill-switch-sa` and `kill-switch-invoker-sa` service accounts
- Grants host-project IAM roles, including `roles/billing.projectManager` for the function service account
- Creates the `budget-alert-topic` Pub/Sub topic
- Deploys the `billing-kill-switch-func` Cloud Function (Gen2) in `us-central1`
- Configures authenticated Cloud Run invocation
- Creates or updates the `billing-kill-switch-sub` Pub/Sub push subscription

On the billing account:

- Grants `roles/billing.admin` to the function service account
- Creates or updates the `Billing Kill Switch Budget` budget, filtered to the monitor projects and connected to the host Pub/Sub topic

The function uses Billing Account Administrator to read billing status and detach the monitor projects. It does not add extra Project Billing Manager grants on each monitor project.

When the combined monitor-project spend exceeds the budget, the Cloud Function detaches every selected monitor project from the billing account.

---

## Verify

After installation, confirm:

```bash
gcloud config set project HOST_PROJECT_ID

gcloud functions describe billing-kill-switch-func --gen2 --region=us-central1
gcloud pubsub topics describe budget-alert-topic
gcloud pubsub subscriptions describe billing-kill-switch-sub
gcloud beta billing budgets list --billing-account=BILLING_ACCOUNT_ID
```

Check that:

- The Cloud Function is deployed on the host project
- The function requires authentication
- The Pub/Sub topic and subscription exist
- The billing budget exists and is filtered to the monitor projects

---

## Re-running

The installer is idempotent.

Running it again will:

- Skip existing service accounts, topic, and other host resources
- Update the existing Pub/Sub subscription
- Redeploy the Cloud Function with the current host and monitor project IDs
- Update the billing budget amount and monitor-project filters if the budget already exists

---

## Recommended workflow

Local development:

```bash
git add .
git commit -m "Describe the change"
git push
```

Cloud Shell testing:

```bash
git clone https://github.com/nayanbamnote/kill-switch-gcp-multi-project.git
cd kill-switch-gcp-multi-project
chmod +x install.sh
./install.sh
```

If the repository is already cloned in Cloud Shell:

```bash
git pull
chmod +x install.sh
./install.sh
```
