#!/usr/bin/env python3
"""
seed_dynamodb.py — Seed the Ember Kitchen DynamoDB tables with sample data.

Usage:
  python scripts/seed_dynamodb.py \\
      --reservations-table <table-name> \\
      --call-log-table     <table-name> \\
      [--region us-east-1] \\
      [--clear]

Discover table names from Terraform output:
  python scripts/seed_dynamodb.py --from-tf [--env demo] [--prefix rabindra]
"""
import argparse
import json
import subprocess
import sys
import uuid
from datetime import datetime, timedelta, timezone

import boto3
from boto3.dynamodb.conditions import Attr


# ── Sample data ───────────────────────────────────────────────────────────────

def _future(days: int, time_str: str) -> tuple[str, str]:
    d = (datetime.now(timezone.utc) + timedelta(days=days)).strftime("%Y-%m-%d")
    return d, time_str


RESERVATIONS = [
    {
        "guest_name": "Ram Sah",
        "guest_phone": "+447700900001",
        "date": _future(2, "19:00")[0],
        "time": "19:00",
        "party_size": 2,
        "dietary_requirements": ["vegetarian"],
        "status": "confirmed",
    },
    {
        "guest_name": "Ram Sah",
        "guest_phone": "+447700900001",
        "date": _future(7, "20:00")[0],
        "time": "20:00",
        "party_size": 4,
        "dietary_requirements": ["vegetarian"],
        "status": "confirmed",
    },
    {
        "guest_name": "Gita Sharma",
        "guest_phone": "+447700900002",
        "date": _future(3, "18:30")[0],
        "time": "18:30",
        "party_size": 3,
        "dietary_requirements": ["gluten-free"],
        "status": "confirmed",
    },
    {
        "guest_name": "Gita Sharma",
        "guest_phone": "+447700900002",
        "date": _future(10, "19:30")[0],
        "time": "19:30",
        "party_size": 6,
        "dietary_requirements": ["gluten-free", "dairy-free"],
        "status": "confirmed",
    },
    {
        "guest_name": "Diwas Thapa",
        "guest_phone": "+447700900003",
        "date": _future(1, "20:30")[0],
        "time": "20:30",
        "party_size": 2,
        "dietary_requirements": [],
        "status": "confirmed",
    },
    {
        "guest_name": "Diwas Thapa",
        "guest_phone": "+447700900003",
        "date": _future(5, "19:00")[0],
        "time": "19:00",
        "party_size": 5,
        "dietary_requirements": ["nut allergy"],
        "status": "confirmed",
    },
    {
        "guest_name": "Diwas Thapa",
        "guest_phone": "+447700900003",
        "date": _future(-1, "19:00")[0],  # yesterday — past booking
        "time": "19:00",
        "party_size": 3,
        "dietary_requirements": [],
        "status": "confirmed",
    },
    {
        "guest_name": "Ram Sah",
        "guest_phone": "+447700900001",
        "date": _future(4, "21:00")[0],
        "time": "21:00",
        "party_size": 8,
        "dietary_requirements": ["vegetarian"],
        "status": "cancelled",
    },
]

CALL_LOGS = [
    {
        "guest_name": "Ram Sah",
        "guest_phone": "+447700900001",
        "intent": "verify_booking",
        "outcome": "completed",
        "escalation_reason": "",
    },
    {
        "guest_name": "Gita Sharma",
        "guest_phone": "+447700900002",
        "intent": "modify_reservation",
        "outcome": "completed",
        "escalation_reason": "",
    },
    {
        "guest_name": "Diwas Thapa",
        "guest_phone": "+447700900003",
        "intent": "dietary_inquiry",
        "outcome": "escalated",
        "escalation_reason": "Guest reported severe nut allergy — requires chef consultation",
    },
    {
        "guest_name": "Unknown",
        "guest_phone": "+447700900099",
        "intent": "book_table",
        "outcome": "completed",
        "escalation_reason": "",
    },
]


# ── Helpers ───────────────────────────────────────────────────────────────────

def _tf_output(env: str, prefix: str) -> dict:
    result = subprocess.run(
        "terraform output -json",
        capture_output=True,
        text=True,
        cwd="terraform",
        shell=True,
    )
    if result.returncode != 0:
        print("ERROR: terraform output failed:", result.stderr.strip(), file=sys.stderr)
        sys.exit(1)
    return json.loads(result.stdout)


def _clear_table(table, description: str):
    print(f"  Clearing {description}...", end=" ", flush=True)
    scan = table.scan(ProjectionExpression=table.key_schema[0]["AttributeName"])
    pk = table.key_schema[0]["AttributeName"]
    with table.batch_writer() as batch:
        for item in scan["Items"]:
            batch.delete_item(Key={pk: item[pk]})
    print(f"deleted {len(scan['Items'])} items")


def _seed_reservations(table):
    now = datetime.now(timezone.utc).isoformat()
    with table.batch_writer() as batch:
        for r in RESERVATIONS:
            batch.put_item(Item={
                "reservation_id": str(uuid.uuid4()),
                "created_at": now,
                **r,
            })
    print(f"  Seeded {len(RESERVATIONS)} reservations")


def _seed_call_logs(table):
    now = datetime.now(timezone.utc).isoformat()
    with table.batch_writer() as batch:
        for log in CALL_LOGS:
            batch.put_item(Item={
                "call_id": str(uuid.uuid4()),
                "timestamp": now,
                **log,
            })
    print(f"  Seeded {len(CALL_LOGS)} call log entries")


# ── Main ──────────────────────────────────────────────────────────────────────

def main():
    parser = argparse.ArgumentParser(description="Seed Ember Kitchen DynamoDB tables")
    source = parser.add_mutually_exclusive_group(required=True)
    source.add_argument("--from-tf", action="store_true",
                        help="Auto-discover table names from terraform output")
    source.add_argument("--reservations-table", metavar="NAME",
                        help="Reservations DynamoDB table name")
    parser.add_argument("--call-log-table", metavar="NAME",
                        help="Call log DynamoDB table name (required unless --from-tf)")
    parser.add_argument("--env",    default="demo",      help="Terraform env (default: demo)")
    parser.add_argument("--prefix", default="rabindra",  help="Terraform prefix (default: rabindra)")
    parser.add_argument("--region", default="us-east-1", help="AWS region (default: us-east-1)")
    parser.add_argument("--clear",  action="store_true", help="Delete existing items before seeding")
    args = parser.parse_args()

    if args.from_tf:
        outputs = _tf_output(args.env, args.prefix)
        res_table_name = outputs.get("reservations_table_name", {}).get("value")
        log_table_name = outputs.get("call_log_table_name", {}).get("value")
        if not res_table_name or not log_table_name:
            print("ERROR: could not find table names in terraform output.", file=sys.stderr)
            print("  Run: terraform output  (from the terraform/ directory)", file=sys.stderr)
            sys.exit(1)
    else:
        res_table_name = args.reservations_table
        log_table_name = args.call_log_table
        if not log_table_name:
            parser.error("--call-log-table is required when not using --from-tf")

    dynamodb = boto3.resource("dynamodb", region_name=args.region)
    res_table = dynamodb.Table(res_table_name)
    log_table = dynamodb.Table(log_table_name)

    print(f"Reservations table : {res_table_name}")
    print(f"Call log table     : {log_table_name}")
    print(f"Region             : {args.region}")
    print()

    if args.clear:
        _clear_table(res_table, "reservations")
        _clear_table(log_table, "call log")
        print()

    print("Seeding...")
    _seed_reservations(res_table)
    _seed_call_logs(log_table)
    print()
    print("Done.")


if __name__ == "__main__":
    main()
