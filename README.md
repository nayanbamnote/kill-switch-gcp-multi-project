# GCP Billing Kill Switch

## Prerequisites

- A Google Cloud host project for the kill switch resources
- One or more monitor projects linked to the same Billing Account
- Billing Account attached to the monitor projects
- Owner access to the host project, monitor projects, and Billing Account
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

- Host Project ID
- Billing Account ID
- Budget Amount : 1,00,00,000
- Monitor Project IDs

The host project is where the Cloud Function, Pub/Sub topic, and service accounts are deployed. Keep it separate from the monitor projects when possible so the kill switch stays available after billing is detached.

Monitor project IDs can be entered as a comma-separated list, or one ID per line. Submit a blank line when finished.

The budget tracks the **combined** spend of the selected monitor projects only. Host project spend is excluded unless the host project is also listed as a monitor project.

If the host project ID is also entered as a monitor project, the installer warns you and the function detaches that host project last.

Example:

```
Host Project ID: my-kill-switch-host
Billing Account ID: 000000-111111-222222
Budget Amount: 1000
Monitor Project IDs:
> project-a,project-b,project-c,project-d
>
```

---

## What the installer creates

- Enables required Google Cloud APIs on the host project
- Creates required Service Accounts on the host project
- Grants IAM permissions on the host project
- Grants Billing Administrator role on the Billing Account
- Creates Pub/Sub Topic on the host project
- Deploys Cloud Function (Gen2) on the host project
- Configures Cloud Run authentication
- Creates/Updates Pub/Sub Push Subscription
- Creates or updates a Billing Budget filtered to the monitor projects and connected to Pub/Sub

The function service account uses Billing Account Administrator to read billing status and detach the monitor projects. Extra Project Billing Manager grants are not added on each monitor project.

When the combined monitor-project spend exceeds the budget, the Cloud Function detaches every selected monitor project from the Billing Account.

---

## Verify

After completion, verify:

- Cloud Function deployed on the host project
- Pub/Sub Topic created
- Pub/Sub Subscription created
- Billing Budget created and filtered to the monitor projects
- Authentication enabled on the function

---

## Re-running

The installer is idempotent.

Running it again will:

- Skip existing resources
- Update existing subscriptions
- Redeploy the Cloud Function
- Update the Billing Budget amount and monitor-project filters if the budget already exists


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
