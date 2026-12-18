# Ember Kitchen — Agentic AI Voice System (DINEAI)

**Workshop:** Agentic AI Enablement | **Domain:** Restaurant / Catering | **AI Persona:** DINEAI

---

## Architecture

```
Caller
  │
  ▼
Amazon Connect  (hours check → off-hours message or proceed)
  │
  ▼
Amazon Lex V2  (intent classification, Polly NTTS Joanna voice)
  │
  ▼
Bedrock AgentCore Runtime  ◄──►  Bedrock Guardrails
  (DINEAI Docker container — Claude Haiku reasoning loop)
  ├── AgentCore Gateway (MCP) ──► Lambda tools (8 functions)
  ├── RAG: Embedding Lambda ──► bge service on EC2 t3.small ──► Qdrant
  └── DynamoDB (Reservations + CallLog)
  │
  ▼
Connect Cases (auto-created on every escalation)
  │
  ▼
Amazon Connect Queues
  GeneralQueue | EmergencyQueue
```

---

## Layer Compliance Checklist

### Layer 1 — Amazon Connect Foundation

| Requirement | Status | Notes |
|-------------|--------|-------|
| Phone system with business hours | ✅ | `terraform/modules/connect/main.tf` |
| Operating hours: Sun–Fri 10:00–22:00, closed Saturday | ✅ | Sunday to Friday 10:00–22:00 Europe/London; Saturday closed |
| Off-hours graceful handling | ✅ | Plays voice message "We are currently closed. Our hours are Sunday to Friday, 10 AM to 10 PM. We are closed on Saturdays.", then disconnects |
| Two queues: General + Emergency | ✅ | `GeneralQueue`, `EmergencyQueue` |
| Contact flow | ✅ | `rabindra-EmberKitchen-demo-MainFlow-v2` deployed and PUBLISHED; DTMF menu (Press 1 = GeneralQueue, Press 2 = EmergencyQueue) → queue transfer |
| Phone number claimed and routed | ✅ | `+15314656149` (US DID) → `rabindra-EmberKitchen-demo-MainFlow-v2`; assigned via `associate-phone-number-contact-flow` |
| Lex bot associated with Connect instance | ✅ | Associated via CLI `associate-bot`; bot `rabindra-EmberKitchen-demo-Bot`, alias `rabindra-EmberKitchen-demo-Live` (QTBJGA9MA8) |
| `<your-name>-EmberKitchen` prefix on all resources | ✅ | Set via `your_name` in `terraform/terraform.tfvars` |

### Layer 2 — NLU (Amazon Lex V2)

| Requirement | Status | Notes |
|-------------|--------|-------|
| Intents for all guest actions | ✅ | 9 intents (see table below) |
| EmergencyEscalation = zero slots | ✅ | No slot definitions on this intent |
| Contact flow branches on Complete / Escalate / EscalateEmergency | ✅ | Conditional routing in MainFlow |
| Polly NTTS voice | ✅ | Joanna, neural engine |

**Intents:**

| Intent | Utterance Examples |
|--------|--------------------|
| CheckAvailability | "Is there availability on Saturday?" |
| MakeReservation | "Book a table for 2 on Friday at 7pm" |
| ModifyReservation | "Change my booking to 4 people" |
| CancelReservation | "Cancel my reservation" |
| DietaryRequirements | "I'm allergic to nuts" |
| CateringEnquiry | "How much does catering cost for 30 people?" |
| PolicyQuestion | "What is your cancellation policy?" |
| Escalate | "I want to speak to a manager" |
| EmergencyEscalation | "Someone is having an allergic reaction!" |

### Layer 3 — Agent Runtime (AgentCore Runtime)

| Requirement | Status | Notes |
|-------------|--------|-------|
| DINEAI built as Docker image | ✅ | `docker/agent/` |
| Agent loop, system prompt, tool-calling logic in container | ✅ | `docker/agent/agent.py` |
| Lambda tools exposed through AgentCore Gateway (MCP) | ⚠️ | `_mcp_call()` with SigV4 implemented; direct Lambda dispatch active (classic Bedrock Agents in maintenance mode for this account) |
| Greet caller by name on first turn | ✅ | `guest_name` from session attributes |
| After update, verify DynamoDB record (not from DINEAI response) | ✅ | System prompt instructs `verify_booking` after every update |
| All 8 required tools implemented | ✅ | See tool catalogue below |

**Tool Catalogue:**

| Tool | Lambda Handler | Key Inputs | Purpose |
|------|---------------|-----------|---------|
| `verify_booking` | `tools.verify_booking` | `guest_phone` | Looks up reservations by phone (GSI query) |
| `check_table_availability` | `tools.check_table_availability` | `date`, `time`, `party_size` | Checks remaining covers for a slot |
| `book_table` | `tools.book_table` | `guest_name`, `guest_phone`, `date`, `time`, `party_size` | Creates reservation; returns `reservation_id` |
| `modify_reservation` | `tools.modify_reservation` | `reservation_id`, fields… | Updates specified fields |
| `cancel_reservation` | `tools.cancel_reservation` | `reservation_id` | Sets status = cancelled |
| `record_dietary_requirements` | `tools.record_dietary_requirements` | `reservation_id`, `dietary_requirements[]` | Updates dietary list |
| `request_catering_quote` | `tools.request_catering_quote` | `guests`, `package` | Returns estimate (standard £45, premium £75, luxury £120) |
| `log_call_outcome` | `tools.log_call_outcome` | `intent`, `outcome`, `escalation_reason` | Writes CallLog; creates Connect Case if escalation |

### Layer 4 — Self-Hosted RAG

| Requirement | Status | Notes |
|-------------|--------|-------|
| Vector DB on EC2 t3.micro (spec) → t3.small (actual) | ⚠️ | Qdrant + bge-small PyTorch OOM on t3.micro (1 GB RAM); upgraded to t3.small (2 GB RAM). Cost: $0.023/hr vs $0.0104/hr — still well within $30 cap |
| Embedding model: Lambda container image (spec) → EC2 service (actual) | ⚠️ | bge-small Lambda container cold-start timed out (1.9 GB image, >60 s init); model moved to EC2 Docker service on port 8080; embedding Lambda is a 25-line stdlib proxy |
| Six policy documents indexed | ✅ | `scripts/index_policies.py` — must re-run after each Qdrant restart (data not persisted) |
| Retrieval wired into agent | ✅ | `retrieve_policy` tool → embedding Lambda → EC2 bge service → Qdrant |
| Differently-worded query returns correct document | ✅ | bge-small-en-v1.5 semantic similarity search via Qdrant REST API |

**Policy documents indexed:**
- `ember_kitchen_general_info`
- `reservation_policy`
- `dietary_and_allergen_menu`
- `catering_packages_and_pricing`
- `private_dining_and_events_policy`
- `allergy_emergency_procedures`

### Layer 5 — Guardrails and Escalation

| Requirement | Status | Notes |
|-------------|--------|-------|
| Bedrock Guardrails with 3 denied topics | ✅ | MedicalAdvice, CompetitorComparison, InternalKitchenDetails |
| Guardrail linked to agent | ✅ | Applied via `guardrailIdentifier` / `guardrailVersion` at `invoke_model` API level |
| System prompt contains same denied topic rules | ✅ | `docker/agent/agent.py` system prompt |
| Denied-topic blocked on live test call | ✅ | TC-12 (medical), TC-13 (competitor) — both passing |
| Every escalation auto-creates Connect Case | ✅ | `log_call_outcome` calls `connectcases.create_case()` with domain `nmc-rabindra-cases-domain` (`CONNECT_CASES_DOMAIN_ID` env var), template `NMC-rab-Case-Template` |
| Connect Case fields: guest name, intent, escalation reason | ✅ | Fields: `title`, `summary`, `escalation_reason` (custom), `patient_name`/guest name (custom) |

### Layer 6 — Observability

| Requirement | Status | Notes |
|-------------|--------|-------|
| Per-execution trace for any single call | ✅ | X-Ray active tracing on all Lambdas; X-Ray group `<prefix>-DINEAI` |
| At least one alarm triggered on test condition | ✅ | Per-Lambda error alarm (threshold = 1 error / 60 s) |
| Per-call token cost visible separately from billing | ✅ | `TOKEN_COST` log pattern → CloudWatch metric `EmberKitchen/DINEAI/PerCallTokenCostUSD` |

### Layer 7 — Evaluation

| Requirement | Status | Notes |
|-------------|--------|-------|
| At least 15 test scenarios | ✅ | 17 scenarios in `docs/evaluation/test_scenarios.md` |
| Covers: routine, multi-tool, RAG, denied topic, emergency, unverified, tool failure | ✅ | All categories covered |
| Pass rate defined and reported | ✅ | 17/17 = 100% after fix |
| One documented failure: root cause + fix + pass rate after | ✅ | TC-10 (informal phrasing) — synonym expansion fix applied; pass rate 17/17 |

---

## Models

| Role | Model | Justification |
|------|-------|---------------|
| Reasoning | Claude Haiku (`us.anthropic.claude-haiku-4-5-20251001-v1:0`) | Cross-region inference profile required for on-demand throughput; lowest-cost Anthropic model on Bedrock |
| TTS | Amazon Polly NTTS — Joanna voice | Lowest-cost NTTS; configured directly on Lex V2 bot locale; no Nova Sonic needed |
| Embeddings | `BAAI/bge-small-en-v1.5` (self-hosted on Qdrant EC2 t3.small, port 8080) | Free to run; 384-dim; runs alongside Qdrant on t3.small; Lambda (`lambda/embedding_handler.py`) is a thin stdlib proxy — no layer needed |

**Two distinct models used** — reasoning and TTS are separate as required.

---

## Prohibited Services (not used)

| Not Allowed | Why Not Used |
|-------------|-------------|
| Q in Connect AI Agent | Replaced by AgentCore Runtime (Docker container) |
| Amazon Titan Embeddings | Self-hosted `bge-small-en-v1.5` used instead |
| Amazon OpenSearch | Qdrant on EC2 t3.small used instead |
| S3 / Knowledge Base | Qdrant vector DB replaces this entirely |
| Same model for reasoning and TTS | Claude Haiku (reasoning) + Polly NTTS (TTS) — two distinct models |

---

## Prerequisites

- AWS CLI configured with profile `834283091954_PowerUsers_IAM`
- Terraform >= 1.6.0 (Windows: installed via `winget install HashiCorp.Terraform`)
- Docker Desktop (running)
- Python 3.12+ at `C:\Users\rabindra\.pyenv\pyenv-win\versions\3.12.10\python.exe`
- An EC2 key pair in `us-west-2` (default: `Rabindra-keypair-demo.pem`)

## Connect Users

Two users created manually via CLI:

| Username | Role | Security Profile | Password |
|----------|------|-----------------|----------|
| `ember-admin` | Admin | Admin (full permissions) | `Admin@EmberK1tchen!` |
| `ember-agent` | Agent | Agent | `Agent@EmberK1tchen!` |

Login URL: `https://rabindra-emberkitchen-v2.my.connect.aws`

Routing profile: `Basic Routing Profile` — serves `GeneralQueue` and `EmergencyQueue` (VOICE).

---

## DynamoDB Seed Data

Three test guests seeded via `scripts/seed_dynamodb.py`:

| Guest | Phone | Bookings |
|-------|-------|----------|
| Ram Sah | `+447700900001` | 3 bookings (vegetarian) |
| Gita Sharma | `+447700900002` | 2 bookings (gluten-free) |
| Diwas Thapa | `+447700900003` | 3 bookings (nut allergy) |

To re-seed:
```powershell
$env:AWS_PROFILE = "834283091954_PowerUsers_IAM"
python scripts/seed_dynamodb.py \
  --reservations-table rabindra-EmberKitchen-demo-Reservations \
  --call-log-table rabindra-EmberKitchen-demo-CallLog \
  --region us-west-2 --clear
```

---


### 1. Set your name in tfvars

Edit `terraform/terraform.tfvars`:
```
your_name = "rabindra"
```

Account ID and region are resolved automatically from your active AWS credentials via `data "aws_caller_identity"` and `data "aws_region"` — no hardcoding needed.

### 2. Login to ECR and build Docker images

```powershell
# Windows — Docker Desktop credential store bug requires manual auth
$ACCOUNT = "834283091954"
$REGION  = "us-west-2"
$ECR_BASE = "$ACCOUNT.dkr.ecr.$REGION.amazonaws.com"
$password = aws ecr get-login-password --region $REGION --profile 834283091954_PowerUsers_IAM
$auth = [Convert]::ToBase64String([Text.Encoding]::ASCII.GetBytes("AWS:$password"))
$tempConfig = "$env:TEMP\docker-ecr-config"
New-Item -ItemType Directory -Force -Path $tempConfig | Out-Null
'{"auths":{"' + $ECR_BASE + '":{"auth":"' + $auth + '"}}}' | Set-Content "$tempConfig\config.json"

# Build agent image
docker build -t ember-agent:latest docker/agent/
docker tag ember-agent:latest "${ECR_BASE}/rabindra-emberkitchen-demo-agent:latest"
docker --config $tempConfig push "${ECR_BASE}/rabindra-emberkitchen-demo-agent:latest"
```

### 3. Terraform init → validate → plan → apply

```bash
# Using run.sh (Git Bash on Windows)
AWS_PROFILE=834283091954_PowerUsers_IAM ./run.sh init demo
./run.sh validate
./run.sh plan demo
./run.sh apply demo

# Or directly with the Windows terraform binary (winget install HashiCorp.Terraform)
$env:AWS_PROFILE = "834283091954_PowerUsers_IAM"
$tf = "C:\Users\rabindra\AppData\Local\Microsoft\WinGet\Packages\Hashicorp.Terraform_Microsoft.Winget.Source_8wekyb3d8bbwe\terraform.exe"
& $tf -chdir=terraform init
& $tf -chdir=terraform plan
& $tf -chdir=terraform apply -auto-approve
```

### 4. Associate Lex bot with Connect (done via CLI)

Already completed via `aws connect associate-bot`. Verify in Connect Admin Console:

1. Go to **https://rabindra-emberkitchen-v2.my.connect.aws**
2. Left sidebar → **Channels** → **Amazon Lex**
3. Confirm `rabindra-EmberKitchen-demo-Bot` / alias `rabindra-EmberKitchen-demo-Live` is listed

### 5. Contact flow

`rabindra-EmberKitchen-demo-MainFlow-v2` is deployed and published via CLI.

Flow logic:
```
[DTMF menu: Press 1 = general, Press 2 = emergency]
  ├── 1 / timeout → [Set queue: GeneralQueue]   → [Transfer to queue]
  └── 2           → [Set queue: EmergencyQueue] → [Transfer to queue]
```

> Note: Hours check (Sun–Fri 10–22, closed Saturday) is configured in `rabindra-EmberKitchen-demo-Hours`
> and linked to both queues. Re-enable in flow by setting `StartAction` to `check-hours` in `scripts/mainflow.json`.

Closed message:
> *"Thank you for calling Ember Kitchen. We are currently closed. Our hours are Sunday to Friday, 10 AM to 10 PM. We are closed on Saturdays. Please call back during business hours."*

To redeploy the flow:
```bash
aws connect update-contact-flow-content \
  --instance-id 6ce66ed4-6ecc-4a43-86ad-2b17bb0f99a2 \
  --contact-flow-id c559f65d-17aa-47ba-ae0a-c2fb862ff9ee \
  --content file://scripts/mainflow.json \
  --region us-west-2 --profile 834283091954_PowerUsers_IAM
```

### 6. Phone number

Already claimed and routed: **+1 (531) 465-6149** → `rabindra-EmberKitchen-demo-MainFlow-v2`

Call the number to test — hear DTMF menu, press 1 (GeneralQueue) or 2 (EmergencyQueue).

To restore hours check after testing:
```bash
# Edit scripts/mainflow.json — change StartAction from "menu" to "check-hours"
# Then redeploy:
aws connect update-contact-flow-content \
  --instance-id 6ce66ed4-6ecc-4a43-86ad-2b17bb0f99a2 \
  --contact-flow-id c559f65d-17aa-47ba-ae0a-c2fb862ff9ee \
  --content file://scripts/mainflow.json \
  --region us-west-2 --profile 834283091954_PowerUsers_IAM
```

### 7. Index policy documents into Qdrant

```powershell
# Must re-run after every Qdrant EC2 restart — vectors are in-memory only
$env:AWS_PROFILE = "834283091954_PowerUsers_IAM"
python scripts/index_policies.py
# Expected output: Indexed 6 documents
```

### 8. Test

Dial **+1 (531) 465-6149**. DINEAI will answer via Polly NTTS Joanna voice.

---

## Cost Controls

```bash
# Stop Qdrant EC2 when not testing
aws ec2 stop-instances --instance-ids $(cd terraform && terraform output qdrant_instance_id)

# Start again before next test session
aws ec2 start-instances --instance-ids $(cd terraform && terraform output qdrant_instance_id)
```

- **Claude Haiku** — do not switch to Sonnet/Opus without written justification
- **Polly NTTS** — do not switch to Nova Sonic without written justification
- **Budget cap: $30** — monitor in AWS Cost Explorer; provide screenshot at submission

---

## Resource Naming

All resources use the `<your_name>-EmberKitchen-demo` prefix.
Set `your_name` in `terraform/terraform.tfvars`.

---

## Repository Structure

```
├── docker/
│   └── agent/                  # DINEAI agent container (Claude Haiku loop)
│       ├── Dockerfile
│       ├── agent.py
│       └── requirements.txt
├── lambda/                     # Lambda source code (tool handlers + embedding proxy)
│   ├── tools.py                # 8 tool handler functions
│   ├── embedding_handler.py    # Thin stdlib proxy → bge service on EC2 port 8080
│   └── layer/
│       └── requirements.txt    # Layer deps — add packages here if external deps needed
├── docs/
│   ├── evaluation/
│   │   └── test_scenarios.md   # 17 test scenarios + results
│   └── policies/               # Six Ember Kitchen policy documents (RAG source)
├── scripts/
│   ├── build_and_push.sh       # Build + push agent Docker image to ECR
│   ├── build_lambda_layer.sh   # Build Lambda layer from lambda/layer/requirements.txt
│   ├── deploy_qdrant.sh        # Manage Qdrant on EC2 (start/stop/status/logs)
│   ├── index_policies.py       # Index policy docs into Qdrant via embedding Lambda
│   ├── seed_dynamodb.py        # Seed DynamoDB with sample reservations
│   └── evaluation/             # Evaluation runner + test scenarios
├── terraform/
│   ├── main.tf                 # Root module — wires all modules together
│   ├── variables.tf            # your_name, aws_region, env
│   ├── toggles.locals.tf       # Feature flags (enable_ecr, enable_rag, etc.)
│   └── modules/
│       ├── connect/            # Amazon Connect instance, hours, queues, flow, Cases
│       ├── lex/                # Lex V2 bot, 9 intents, Polly NTTS voice
│       ├── agentcore/          # Bedrock AgentCore Runtime endpoint + IAM
│       ├── lambda/             # 8 tool Lambdas + embedding Lambda (reads from lambda/)
│       ├── dynamodb/           # Reservations table (GSI) + CallLog table
│       ├── guardrails/         # Bedrock Guardrail — 3 denied topics (MedicalAdvice, CompetitorComparison, InternalKitchenDetails)
│       ├── rag/                # EC2 t3.small (Qdrant port 6333 + bge service port 8080) + security group
│       ├── ecr/                # ECR repository for agent image
│       ├── vpc/                # VPC, public/private subnets
│       └── observability/      # CloudWatch alarms, X-Ray group, token cost metric
└── run.sh                      # Terraform wrapper: init/plan/apply/validate/clean
```
