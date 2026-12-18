#!/usr/bin/env bash
# test_connect.sh — Verify Amazon Connect instance, queues, and contact flow.
#
# Uses AWS SSO profile: 834283091954_PowerUsers_IAM
#
# Tests:
#   admin  — describe instance, list queues, list contact flows
#   login  — simulate agent login (list users, describe routing profile)
#
# Usage:
#   ./scripts/test_connect.sh [admin|login|all]
set -euo pipefail

PROFILE="834283091954_PowerUsers_IAM"
REGION="us-east-1"
PREFIX="rabindra-EmberKitchen-demo"

AWS="aws --profile $PROFILE --region $REGION"

log()  { echo "[connect-test] $*"; }
ok()   { echo "[connect-test] ✓ $*"; }
fail() { echo "[connect-test] ✗ $*" >&2; exit 1; }

# ── Resolve Connect instance ID ───────────────────────────────────────────────

get_instance_id() {
  $AWS connect list-instances --query \
    "InstanceSummaryList[?InstanceAlias=='${PREFIX}'].Id | [0]" \
    --output text
}

# ── Admin tests ───────────────────────────────────────────────────────────────

test_admin() {
  log "=== ADMIN TESTS (profile: $PROFILE) ==="

  log "Listing Connect instances..."
  $AWS connect list-instances \
    --query "InstanceSummaryList[?contains(InstanceAlias,'EmberKitchen')].[InstanceAlias,Id,InstanceStatus]" \
    --output table

  INSTANCE_ID=$(get_instance_id)
  [[ -z "$INSTANCE_ID" || "$INSTANCE_ID" == "None" ]] && fail "Instance '${PREFIX}' not found."
  ok "Instance ID: $INSTANCE_ID"

  log "Describing instance..."
  $AWS connect describe-instance --instance-id "$INSTANCE_ID" \
    --query "Instance.[InstanceAlias,InstanceStatus,InboundCallsEnabled,OutboundCallsEnabled]" \
    --output table

  log "Listing queues..."
  $AWS connect list-queues --instance-id "$INSTANCE_ID" \
    --query "QueueSummaryList[?contains(Name,'EmberKitchen')].[Name,QueueType,Arn]" \
    --output table

  log "Listing contact flows..."
  $AWS connect list-contact-flows --instance-id "$INSTANCE_ID" \
    --query "ContactFlowSummaryList[?contains(Name,'EmberKitchen')].[Name,ContactFlowType,Arn]" \
    --output table

  log "Listing hours of operation..."
  $AWS connect list-hours-of-operations --instance-id "$INSTANCE_ID" \
    --query "HoursOfOperationSummaryList[?contains(Name,'EmberKitchen')].[Name,Arn]" \
    --output table

  ok "Admin tests complete."
}

# ── Login user tests ──────────────────────────────────────────────────────────

test_login() {
  log "=== LOGIN USER TESTS (profile: $PROFILE) ==="

  INSTANCE_ID=$(get_instance_id)
  [[ -z "$INSTANCE_ID" || "$INSTANCE_ID" == "None" ]] && fail "Instance '${PREFIX}' not found."

  log "Listing Connect users..."
  $AWS connect list-users --instance-id "$INSTANCE_ID" \
    --query "UserSummaryList[].[Username,Arn]" \
    --output table

  log "Listing routing profiles..."
  $AWS connect list-routing-profiles --instance-id "$INSTANCE_ID" \
    --query "RoutingProfileSummaryList[].[Name,RoutingProfileId]" \
    --output table

  log "Listing security profiles..."
  $AWS connect list-security-profiles --instance-id "$INSTANCE_ID" \
    --query "SecurityProfileSummaryList[].[Name,Id]" \
    --output table

  ok "Login user tests complete."
}

# ── Dispatcher ────────────────────────────────────────────────────────────────

MODE=${1:-all}
case "$MODE" in
  admin) test_admin ;;
  login) test_login ;;
  all)   test_admin; test_login ;;
  *) echo "Usage: $0 [admin|login|all]"; exit 1 ;;
esac
