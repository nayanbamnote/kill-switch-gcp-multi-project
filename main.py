import base64
import json
import os

from googleapiclient import discovery

HOST_PROJECT_ID = os.getenv("HOST_PROJECT_ID")
TARGET_PROJECT_IDS = os.getenv("TARGET_PROJECT_IDS")


def _parse_target_project_ids(raw_ids):
    if not raw_ids:
        return []

    project_ids = []
    seen = set()

    for part in raw_ids.split(","):
        project_id = part.strip()
        if not project_id or project_id in seen:
            continue
        seen.add(project_id)
        project_ids.append(project_id)

    return project_ids


def _ordered_target_project_ids(project_ids, host_project_id):
    non_host_ids = [
        project_id for project_id in project_ids if project_id != host_project_id
    ]

    if host_project_id and host_project_id in project_ids:
        return non_host_ids + [host_project_id]

    return non_host_ids


def stop_billing(request):
    request_json = request.get_json(silent=True)

    base64_data = request_json["message"]["data"]
    budget_data = json.loads(base64.b64decode(base64_data).decode("utf-8"))

    cost_amount = budget_data["costAmount"]
    budget_amount = budget_data["budgetAmount"]
    if cost_amount <= budget_amount:
        print(f"No action necessary. (Current cost: {cost_amount})")
        return {"status": "no action required - current cost is lower than budget."}

    target_project_ids = _parse_target_project_ids(TARGET_PROJECT_IDS)
    if not target_project_ids:
        print("No project specified with environment variable")
        return {"status": "error: No project specified with environment variable"}

    billing = discovery.build(
        "cloudbilling",
        "v1",
        cache_discovery=False,
    )

    projects = billing.projects()
    ordered_project_ids = _ordered_target_project_ids(
        target_project_ids, HOST_PROJECT_ID
    )

    results = []
    any_failed = False
    any_action_needed = False

    for project_id in ordered_project_ids:
        project_name = f"projects/{project_id}"
        billing_enabled = __is_billing_enabled(project_name, projects)

        if billing_enabled:
            any_action_needed = True
            disabled = __disable_billing_for_project(project_name, projects)
            if disabled:
                results.append({"project": project_id, "status": "detached"})
            else:
                any_failed = True
                results.append({"project": project_id, "status": "failed"})
        else:
            print("Billing already disabled")
            results.append({"project": project_id, "status": "already disabled"})

    if any_failed:
        return {"status": "completed with errors", "projects": results}

    if not any_action_needed:
        return {
            "status": "no action required - billing already disabled",
            "projects": results,
        }

    return {"status": "done", "projects": results}


def __is_billing_enabled(project_name, projects):
    """
    Determine whether billing is enabled for a project
    @param {string} project_name Name of project to check if billing is enabled
    @return {bool} Whether project has billing enabled or not
    """
    try:
        res = projects.getBillingInfo(name=project_name).execute()
        return res["billingEnabled"]
    except KeyError:
        # If billingEnabled isn't part of the return, billing is not enabled
        return False
    except Exception:
        print(
            "Unable to determine if billing is enabled on specified project, assuming billing is enabled"
        )
        return True


def __disable_billing_for_project(project_name, projects):
    """
    Disable billing for a project by removing its billing account
    @param {string} project_name Name of project disable billing on
    @return {bool} Whether billing was disabled successfully
    """
    body = {"billingAccountName": ""}  # Disable billing
    try:
        res = projects.updateBillingInfo(name=project_name, body=body).execute()
        print(f"Billing disabled: {json.dumps(res)}")
        return True
    except Exception:
        print("Failed to disable billing, possibly check permissions")
        return False
