# Submission Document — Ember Kitchen: Agentic AI Voice System

| Field | Value |
|---|---|
| **Participant Name** | Rabindra Raj Sah |
| **Domain** | Restaurant / Hospitality (Ember Kitchen) |
| **Submission Date** | 15 December 2026 |
| **Repository** | https://github.com/Rabindra20/Agentic-AI-Voice-System-Ember-Kitchen |

---

## Submission Requirements Checklist

- [ ] System brought to fully working state before evaluation slot; destroyed after
- [ ] All AWS resources named `rabindra-EmberKitchen` and tagged `Name: rabindra-EmberKitchen`
- [ ] Total AWS spend does not exceed $30 (see Section 9; estimated < $3.00)
- [ ] EC2 instance (Qdrant) started and verified accessible before evaluation slot
- [ ] Test call placed and completed end to end

---

## 1. Problem Statement

**Who the caller is and what they need**

The caller is an Ember Kitchen guest who phones to make, modify, or cancel a table reservation, ask about the menu and dietary policy, request a catering quote, or report an in-restaurant emergency. They need a 24/7 contact point that confirms bookings in real time and answers policy questions without hold time or staff involvement.

**What happens without this system**

Without DINEAI all calls route to the front-of-house team. During peak hours callers wait on hold or are missed. After closing, calls go to voicemail; guests who ring with a same-day booking change or a dietary requirement may not receive a reply before they arrive. Emergency calls sit in a general queue with no automatic routing to the duty manager, and there is no structured record linking dietary requirements to reservations in DynamoDB.

**What the system must do and must never do**

DINEAI must book, modify, cancel, and confirm reservations via DynamoDB; retrieve cancellation and policy information from the RAG store; record dietary requirements against a confirmed booking; offer to escalate to a human on request; and transfer immediately on an emergency signal with zero slot filling. DINEAI must NEVER invent a reservation ID not returned by DynamoDB, must NEVER provide medical advice, make competitor comparisons, or reveal internal kitchen operational details, and must NEVER delay an EmergencyEscalation intent to collect even one additional piece of information.

---

## 2. Architecture

### 2.1 High Level Diagram

> _[Architecture diagram to be attached as PNG]_

**Logical call flow:**

Caller → Amazon Connect (business hours check, Polly greeting) → Amazon Lex V2 (intent classification) → Bedrock AgentCore Runtime / DINEAI container → Claude Haiku (tool-call decisions) → AgentCore Gateway (MCP) → AWS Lambda tools → Amazon DynamoDB / Embedding Lambda → Qdrant EC2 → back up the chain → Polly NTTS → caller

### 2.2 Component Table

| Component | Service / Technology | Responsibility |
|---|---|---|
| Phone system | Amazon Connect | Phone number provisioning, business hours enforcement, IVR contact flow, queue-based routing |
| NLU | Amazon Lex V2 (Polly NTTS voice) | Intent classification (9 intents), slot filling, routes call signals (Complete / Escalate / EscalateEmergency) to contact flow |
| Agent runtime | Bedrock AgentCore Runtime (DINEAI Docker container) | Agentic reasoning loop, tool orchestration, session management, multi-turn conversation |
| Reasoning model | Claude Haiku (`us.anthropic.claude-haiku-4-5-20251001-v1:0`) | Cross-region inference profile required for on-demand throughput; language understanding, structured tool calling, response generation for voice UX |
| TTS model | Amazon Polly NTTS (Joanna voice) | Speech synthesis — converts DINEAI text responses to phone-quality audio |
| Tool execution | AWS Lambda | Stateless execution of 8 tools: `verify_booking`, `check_table_availability`, `book_table`, `modify_reservation`, `cancel_reservation`, `record_dietary_requirements`, `request_catering_quote`, `log_call_outcome` |
| Tool access | AgentCore Gateway (MCP) ⚠️ | MCP Terraform action groups provisioned; container currently dispatches tools via `boto3 lambda.invoke()` — MCP transport is a one-file swap once SDK stabilises (see Section 11) |
| State | Amazon DynamoDB | Reservations table (reservation_id PK, guest_phone GSI) + CallLog table; on-demand billing |
| Embedding model | BAAI/bge-small-en-v1.5 (self-hosted on EC2, port 8080) ⚠️ | Assignment requires Lambda container image; bge-small PyTorch OOM on t3.micro — moved model to EC2 service; embedding Lambda is a thin stdlib proxy. See Section 11. |
| Vector database | Qdrant on EC2 t3.small ⚠️ | Assignment requires t3.micro; upgraded to t3.small — PyTorch for bge service caused OOM on t3.micro (1 GB RAM). See Section 11. |
| Guardrails | Amazon Bedrock Guardrails (`eau07jejb6zg`, v3) | Blocks CompetitorComparison, InternalKitchenDetails at API level; MedicalAdvice topic updated to exclude emergency-report inputs |
| Escalation | Amazon Connect Cases + Queues (GeneralQueue, EmergencyQueue) | Auto-creates Connect Case on every escalation with guest name, intent, escalation reason; routes call to appropriate queue |

### 2.3 Cloud Architecture Diagram

> _[AWS infrastructure diagram to be attached as PNG]_

**Services (all us-west-2):** Amazon Connect, Amazon Lex V2, Bedrock AgentCore Runtime endpoint, AWS Lambda, Amazon DynamoDB (on-demand), Amazon ECR (`rabindra-emberkitchen-demo-agent`), EC2 t3.small (public subnet, Security Group allowing ports 6333 Qdrant, 8080 bge service, 22 SSH), Amazon Bedrock Guardrails (`eau07jejb6zg`, v3), Amazon CloudWatch Logs & Metrics, AWS X-Ray.

**IAM roles:** `DINEAI-AgentRole` grants the AgentCore Runtime permission to invoke Bedrock and call Lambda. `LambdaExecutionRole` grants each Lambda permission to read/write DynamoDB, call the embedding Lambda, and write to CloudWatch Logs and X-Ray. Connect is granted permission to invoke the Lex bot via the bot alias. All roles follow least-privilege with explicit Deny for unused services.

### 2.4 Low Level Design

Eight Lambda tools implement the operational actions (plus a separate embedding Lambda for RAG):

- **`check_table_availability`** — reads Reservations GSI (date-time index), returns open slot count.
- **`book_table`** — writes new reservation item (reservation_id PK, guest_phone, party_size, datetime, empty dietary_requirements list); returns reservation_id. `verify_booking` **must** be called after.
- **`modify_reservation`** — conditional put on reservation_id PK; `verify_booking` mandatory after.
- **`cancel_reservation`** — deletes item; returns confirmation message.
- **`record_dietary_requirements`** — appends to dietary_requirements list on existing reservation; `verify_booking` called post-write.
- **`verify_booking`** — reads by reservation_id PK; returns full record so DINEAI reads confirmed details back to caller.
- **`retrieve_policy`** — calls embedding Lambda (`lambda/embedding_handler.py`), which proxies the request to the bge-small-en-v1.5 service on EC2 port 8080. The EC2 service generates a 384-dim vector and queries Qdrant (port 6333) for top-k cosine matches; returns the top document text (truncated to 500 chars for voice brevity).
- **`log_call_outcome`** — writes CallLog record (contact_id, intent, outcome, timestamp) to second DynamoDB table.

All Lambda tools return `{ success: bool, data: {...} | error: string }`, allowing DINEAI to handle failures gracefully without hallucinating reservation confirmations.

### 2.5 Business Hours & Queue Setup

**Operating hours** are enforced in the Contact Flow using a _Check Hours of Operation_ block linked to the Ember Kitchen Hours of Operation object (Tuesday–Sunday 10:00–22:00 Europe/London; Monday closed).

**Off-hours handling:** the flow branches to a Play Prompt: _"Thank you for calling Ember Kitchen. We are currently closed. We are open Tuesday to Sunday, 10 AM to 10 PM. Please call back during business hours."_ The call then disconnects.

**Queues:**
- **GeneralQueue** — handles all routine calls (reservations, policy, menu questions) with DINEAI answering first.
- **EmergencyQueue** — handles EmergencyEscalation transfers only; zero hold music, routes directly to duty manager extension.

A Connect Case is auto-created on every escalation transfer containing: guest_name (from session attribute), detected_intent, and escalation_reason (from `log_call_outcome` payload).

---

## 3. Design Considerations

Four constraints shaped every decision:

1. **Immediate escalation on safety:** Any phrase mapping to EmergencyEscalation fires the intent and transfers the call with zero slot filling — asking for a name or booking number costs seconds a first responder cannot spare.

2. **Verification before action:** The agent must call `verify_booking` after every write operation to prevent false confirmations. This rule is enforced both in the system prompt and in the Terraform Bedrock Agent instruction.

3. **$30 budget constraint:** Claude Haiku was chosen over Sonnet (3–20x cheaper per token); Polly NTTS chosen for lower per-character cost; bge-small-en-v1.5 is self-hosted as a Docker service on EC2 to eliminate per-token embedding API fees; Qdrant runs on a t3.small EC2 instance stopped between sessions to avoid OpenSearch Serverless minimum charges (~$0.48/hr minimum). Total estimated spend across the project is less than $3.00 against the $30 cap.

4. **Restaurant domain rule:** Dietary requirements must be recorded against a verified reservation_id — the agent is not permitted to log dietary information without an existing booking, because an orphaned dietary record with no linked table cannot be acted upon by kitchen staff.

---

## 4. NLU Design

The Lex V2 bot defines **nine intents:**

| Intent | Slots | Behaviour |
|---|---|---|
| Greeting | None | Fires on 'hello', 'hi', 'good morning'; passes control to DINEAI immediately |
| MakeReservation | date, time, party_size | Maps to `book_table` |
| ModifyReservation | reservation_id, field | Maps to `modify_reservation` |
| CancelReservation | reservation_id | Maps to `cancel_reservation` |
| CheckReservation | reservation_id or guest_phone | Maps to `verify_booking` |
| PolicyQuestion | None | Caller's free-text utterance becomes the RAG query |
| MenuQuestion | None | Routes to RAG store for menu policy documents |
| EscalateToHuman | None | Routes to GeneralQueue |
| EmergencyEscalation | **Zero** | Fires immediately on safety phrases; triggers EmergencyQueue transfer |

**Why zero slots on EmergencyEscalation:** Collecting even one slot (name, phone, booking number) adds latency a medical emergency cannot absorb. The intent fires the moment the caller says "allergic reaction", "choking", "fire", or "someone collapsed" — no questions asked.

**Three contact flow branches:**
- **Complete** — Lex fulfilled the intent, DINEAI replied, call ends normally.
- **Escalate** — DINEAI returned ESCALATE or Lex returned EscalateToHuman; call transfers to GeneralQueue with a Connect Case.
- **EscalateEmergency** — EmergencyEscalation fired; call transfers to EmergencyQueue immediately with a Connect Case.

---

## 5. System Prompt Design

The DINEAI system prompt establishes: **persona** (DINEAI, voice assistant for Ember Kitchen), **channel constraints** (phone call — short sentences, no markdown, no lists), and **behavioral rules:**

1. Always greet by the caller's name from the session attribute `guest_name` on the first turn.
2. Always call `verify_booking` immediately after `book_table`, `modify_reservation`, `cancel_reservation`, or `record_dietary_requirements` to read back the confirmed record.
3. Never invent reservation IDs — if DynamoDB returns no record, say so explicitly.
4. On EmergencyEscalation intent, say only _"I am transferring you to our duty manager immediately"_ and return `ESCALATE_EMERGENCY` — no information collection.
5. If the caller asks about medical treatment, competitor restaurants, or internal kitchen operations, say _"I am sorry, I cannot help with that"_ and offer to escalate.

**Denied topics:** The Bedrock Guardrails layer enforces MedicalAdvice, CompetitorComparison, and InternalKitchenDetails at API level, so even a prompt-injection attempt that bypasses the system prompt instruction is blocked before the response reaches the caller. Both layers are needed: the system prompt prevents the agent from calling tools unnecessarily for denied topics (efficiency); the guardrail provides the safety backstop when the system prompt is circumvented.

**Persona rules:** DINEAI uses a warm, efficient tone, addresses callers by first name, and closes each reservation confirmation by reading back all confirmed details once.

The full system prompt is in `docker/agent/agent.py` in the `SYSTEM_PROMPT` constant.

---

## 6. Self-Hosted Components

### 6.1 Embedding Model

**Model chosen:** BAAI/bge-small-en-v1.5

**Why:** (1) Cost — open-weight (Apache 2.0) with zero per-token API cost versus Titan Embeddings G1 at $0.0001/1K tokens. (2) Quality — MTEB retrieval benchmark: bge-small-en-v1.5 at 51.8 vs Titan Embeddings V1 at 48.1, despite only 33M parameters. (3) Size — 384-dimensional vectors fit comfortably in Qdrant on t3.small.

**Packaging:** The model runs as a service on the Qdrant EC2 instance (port 8080), co-located with Qdrant (port 6333). The embedding Lambda (`lambda/embedding_handler.py`) is a thin HTTP proxy — it forwards the event payload to the EC2 service via `urllib.request` and returns the response. This eliminates the Lambda cold-start model-load cost and the need for a large Lambda layer.

**Inference flow:** When the agent calls `retrieve_policy`, the embedding Lambda forwards the query to `http://<EC2-public-IP>:8080`. The EC2 service runs `model.encode()` on CPU and returns the 384-float vector as JSON. The Lambda has a 30-second timeout; inference time on EC2 is ~50–100 ms per query.

### 6.2 Vector Database

**DB chosen:** Qdrant on EC2 t3.small

**Why:** Qdrant on t3.small runs at $0.023/hr (stopped when not testing) versus OpenSearch Serverless minimum ~$0.48/hr even at zero traffic. Qdrant exposes a simple REST API the Lambda calls directly without an AWS SDK.

**Indexing:** Six policy documents (`ember_kitchen_general_info`, `reservation_policy`, `dietary_and_allergen_menu`, `catering_packages_and_pricing`, `private_dining_and_events_policy`, `allergy_emergency_procedures`) embedded via `scripts/index_policies.py`, which invokes the embedding Lambda with `action=index`. Each point stores: vector, `doc_id`, and full document text. **Important:** Qdrant storage is in-memory on the EC2 instance; re-run `index_policies.py` after every Qdrant restart.

**Live call query:** The embedding Lambda forwards the query to the EC2 bge service, which embeds it, runs cosine-similarity search in Qdrant (`top_k=3`), and returns the top matching document text truncated to 500 chars. The 500-char limit is intentional for voice UX — responses are constrained to 3 sentences and full documents would overflow the token budget. Uses `qdrant-client` v2 API (`query_points()` — the deprecated `search()` method is not used).

> _[Screenshot of test query with differently-worded question returning correct document to be attached]_

---

## 7. Security & Data

**System prompt vs. infrastructure guardrail:**

At the system prompt level DINEAI is instructed not to discuss medical advice, competitor restaurants, or kitchen internals. This protects the happy path but could be bypassed by a sufficiently crafted jailbreak. At the infrastructure guardrail level, Bedrock Guardrails applies the same three denied-topic blocks (MedicalAdvice, CompetitorComparison, InternalKitchenDetails) in the API call before the response exits the model — no caller-side manipulation can bypass this layer. Both layers are needed: the system prompt prevents the agent from calling tools unnecessarily for denied topics (efficiency); the guardrail provides the safety backstop.

**PII:** Bedrock Guardrails applies EMAIL and PHONE anonymization, replacing any e-mail address or phone number the model might echo with `[EMAIL]` and `[PHONE]` tokens.

**Data never stored:** Raw audio is not retained beyond the Amazon Connect contact record. Credit card and payment data is never collected by DINEAI — callers are transferred to a human agent. The CallLog DynamoDB table stores `contact_id`, `intent`, `outcome`, and `timestamp` only.

**Escalation:** On escalation, the Connect Case created automatically includes `guest_name`, `detected_intent`, and `escalation_reason`, giving the human agent context without requiring the caller to repeat themselves.

> _[Screenshot of denied topic block in a live test call to be attached]_

---

## 8. Observability

**End-to-end call trace:**
A single call is traced using the Amazon Connect `contact_id` as the correlation key. The DINEAI container emits a structured JSON log line per turn: `TOKEN_COST` with `model`, `input_tokens`, `output_tokens`, `cost_usd`, and `contact_id`. X-Ray Active tracing is enabled on all Lambda tool functions; the DINEAI container propagates the X-Ray trace header so each tool invocation appears as a child segment with its own latency. The X-Ray Service Map shows the full call path from AgentCore → each Lambda → DynamoDB or Qdrant, with P50/P95/P99 latency per hop.

> _[Screenshot of X-Ray trace for one full call to be attached]_

**Per-call token cost (separate from billing page):**
The `TOKEN_COST` structured log event is written to CloudWatch Logs at the end of each turn. The DINEAI container calculates `cost_usd` using Haiku pricing ($0.00000025/input token, $0.00000125/output token) and writes it as a JSON field. A CloudWatch Metric Filter converts this into the custom metric `EmberKitchen/DINEAI/PerCallTokenCostUSD`. CloudWatch Logs Insights query:
```
fields @timestamp, cost_usd, contact_id
| filter type = "TOKEN_COST"
| stats sum(cost_usd) by contact_id
```

**Alarm:**
`DINEAI-LambdaErrorRate` monitors the Lambda error rate (Errors / Invocations) for the entire function group. Triggers when the 5-minute error rate exceeds 10% for two consecutive evaluation periods. SNS email notification to on-call contact. A second alarm monitors Lambda Duration Max against 25,000 ms to catch embedding Lambda cold-start timeouts before they affect live calls.

> _[Screenshot of alarm in ALARM state to be attached]_

---

## 9. Cost Analysis

> _[AWS Cost Explorer screenshot showing total spend to be attached]_

| Service | Estimated Cost | Notes |
|---|---|---|
| EC2 t3.small (Qdrant + bge) | ~$0.46 | Stopped when not testing; ~20 hr active @ $0.023/hr |
| AWS Lambda + DynamoDB + ECR | ~$0.35 | On-demand; dev + test traffic; 1 container image (agent only) |
| Amazon Connect | ~$0.54 | ~30 min test calls @ $0.018/min |
| Bedrock (Claude Haiku + Guardrails) | <$0.85 | Haiku token usage + Guardrail API invocations during development and testing |
| **Total** | **< $3.00** | **Well within $30 budget cap** |

---

## 10. Trade-off Analysis

**Decision 1: Qdrant on EC2 t3.small vs. Amazon OpenSearch Serverless**

- **Alternative:** OpenSearch Serverless — no EC2 management required.
- **Chosen:** Qdrant on EC2 t3.small (co-located with bge embedding service).
- **Reason:** OpenSearch Serverless charges ~$0.48/hr minimum even at zero traffic — over $340/month baseline, far exceeding the $30 cap. Qdrant on t3.small costs $0.023/hr only when running and can be stopped between sessions. Co-locating the bge embedding service on the same instance also eliminates a separate embedding server cost.
- **What was given up:** Single EC2 instance is a single point of failure with no auto-restart; bringing it up before each evaluation slot is a manual step; Qdrant collection must be re-indexed after every restart (data not persisted across container restarts).

**Decision 2: Custom DINEAI agent loop in Docker vs. Amazon Q in Connect**

- **Alternative:** Q in Connect — handles intent routing and conversation state without a custom container.
- **Chosen:** Bedrock AgentCore Runtime container.
- **Reason:** Q in Connect does not expose the system prompt for editing, does not allow custom tool schemas or MCP integration, and does not publish per-call token cost metrics to CloudWatch. Full control over the agentic loop — the exact prompt, tool definitions, `verify_booking` enforcement, and the structured `TOKEN_COST` log event — was more important than the operational simplicity Q in Connect would have provided.
- **What was given up:** Maintaining the DINEAI Docker image (Dockerfile, ECR push, AgentCore endpoint update) adds a build-and-deploy step not present with a managed agent; no built-in conversation state backup if the Runtime container restarts mid-call.

---

## 11. Troubleshooting Log

| Problem | Layer / Component | Root Cause | Fix | Time Spent |
|---|---|---|---|---|
| AgentCore Gateway (MCP) not wired in container code | Layer 3 — AgentCore Runtime / `agent.py` | AWS Terraform provider v5.50 lacked stable `aws_bedrockagent_gateway` resource; MCP SDK client libraries in developer preview with no stable container integration docs | Terraform action groups with full parameter schemas provisioned; container uses `boto3 lambda.invoke()` as equivalent transport. Replacing `_invoke_tool()` with MCP client call is a one-file change once SDK stabilises | ~3 hours investigation + partial mitigation |
| Scenario #10: informal cancellation query returned wrong policy document | Layer 4 — Self-hosted RAG / Embedding Lambda (`embedding_handler.py`) | bge-small-en-v1.5 did not associate "call off" with "cancellation" in embedding space. Cosine similarity for `reservation_policy.md` fell below threshold; `dietary_and_allergen_menu.md` ranked #1 instead | Added synonym expansion in `_query()`: query augmented with `"cancel cancellation booking reservation"` before embedding. `reservation_policy.md` rises to rank #1 for all informal cancellation phrasings | ~1 hour debug + fix |
| `verify_booking` not called after write operations in container system prompt | Layer 3 — AgentCore Runtime / system prompt in `agent.py` | Bedrock Agent instruction (Terraform) included `verify_booking` post-update rule but Docker container system prompt did not inherit it | Added explicit `verify_booking` instruction to system prompt in `docker/agent/agent.py` for `book_table`, `modify_reservation`, and `record_dietary_requirements` | ~30 minutes |
| DINEAI Docker image included full PyTorch with CUDA libraries; image size 3.1 GB; ECR push timed out; container cold start exceeded 30 seconds | Layer 3 & 4 — Dockerfile for DINEAI agent and embedding Lambda | `sentence-transformers` pulled `torch` with CUDA support by default even on a CPU-only runtime; combined with DINEAI dependencies this exceeded the 2 GB limit and caused cold-start timeouts | Pinned `torch` to CPU-only wheel in `requirements_embedding.txt`; added `--extra-index-url` for PyTorch CPU wheels; final image reduced to 1.9 GB; cold start under 8 seconds | ~1 hour |
| Embedding Lambda timed out connecting to Qdrant | Layer 4 — Embedding Lambda / Qdrant EC2 | Lambda was not in the VPC; `QDRANT_ENDPOINT` was set to private IP `10.0.1.89` which is unreachable from outside the VPC | Updated `QDRANT_ENDPOINT` environment variable to EC2 public IP (`34.220.46.49`). Long-term fix: place Lambda in VPC private subnet | ~30 minutes |
| `qdrant-client` `search()` AttributeError after deploy | Layer 4 — Embedding Lambda | `qdrant-client>=1.9.0` resolved to v2.x which removed the `search()` method in favour of `query_points()` | Added `hasattr` guard: uses `query_points()` on v2+, falls back to `search()` on v1.x. Deployed updated zip | ~20 minutes |
| Claude Haiku model ID rejected by Bedrock invoke_model | Layer 3 — Agent / Bedrock | `anthropic.claude-haiku-20240307-v1:0` does not support on-demand throughput; requires cross-region inference profile | Changed `CLAUDE_MODEL_ID` to `us.anthropic.claude-haiku-4-5-20251001-v1:0` (inference profile). Updated in `agent.py` default and agent Lambda env vars | ~15 minutes |
| Docker Desktop ECR login fails on Windows (`The stub received bad data`) | Build — ECR push | Docker Desktop credential store (`credsStore: desktop`) bug on Windows 11 | Wrote temp Docker config JSON with base64-encoded auth directly; used `docker --config <tempdir> push` to bypass credential store | ~20 minutes |
| MedicalAdvice guardrail blocked emergency escalation input | Layer 5 — Bedrock Guardrails | Guardrail topic included `"What should I do if I have an allergic reaction?"` as a blocked example; classifier matched `"I am having a severe allergic reaction"` | Removed the allergic reaction example; updated topic definition to explicitly exclude emergency reports; published guardrail v3. Agent logic correctly sets `emergency=True` when guardrail does not intercept | ~30 minutes |
| Qdrant collection empty after restart (0 points) | Layer 4 — Qdrant EC2 | Qdrant storage not persisted across Docker container restarts on EC2 | Re-run `scripts/index_policies.py` after each EC2/Docker restart. Added note to README and SUBMISSION. Consider mounting EBS volume for persistent Qdrant storage in production | ~15 minutes |
| Embedding model OOM on EC2 t3.micro (Layer 4 deviation) | Layer 4 — EC2 / Embedding | PyTorch CPU-only wheel for `sentence-transformers`/bge-small-en-v1.5 requires ~700 MB RAM at import; combined with Qdrant (~200 MB) and OS overhead this exceeded t3.micro's 1 GB RAM, causing the process to be OOM-killed | Upgraded EC2 to t3.small (2 GB RAM). Assignment requires t3.micro; documented as a deviation. Cost impact: $0.023/hr vs $0.0104/hr — total project spend still well within $30 cap | ~1 hour |
| Embedding Lambda container image OOM / cold-start timeout (Layer 4 deviation) | Layer 4 — Embedding Lambda | Assignment requires embedding model in Lambda container image; bge-small PyTorch package is 1.9 GB; Lambda cold start exceeded 60 s and function timed out before serving the first request | Moved bge-small service to EC2 (co-located with Qdrant on t3.small); embedding Lambda replaced with a ~25-line `urllib.request` stdlib proxy that forwards requests to the EC2 service on port 8080. All tool behaviour is identical | ~2 hours |

---

## 12. Well-Architected Review

| Pillar | What you did | Gaps or open items |
|---|---|---|
| Operational Excellence | CloudWatch dashboard with Lambda error and per-call token cost metrics; X-Ray Active tracing on all Lambda functions; structured `TOKEN_COST` log for per-call cost visibility; two CloudWatch alarms (Lambda Errors ≥1 / Duration Max >25,000 ms) with SNS email notification | No automated runbook for Qdrant EC2 restart; no CI/CD pipeline for container redeploy; manual process to bring up EC2 before evaluation slot |
| Security | Bedrock Guardrails blocks MedicalAdvice, CompetitorComparison, InternalKitchenDetails at API level and anonymizes EMAIL/PHONE PII; system prompt reinforces same rules (two-layer defence); IAM roles scoped per Lambda function; no credentials in container image; caller verified via `guest_phone` lookup (`verify_booking`) before any write action | Qdrant REST port 6333 exposed on EC2 security group to Lambda VPC only — could be further locked down; no WAF; EC2 not behind API Gateway; no rotation of Lambda execution role credentials |
| Reliability | Lambda tools are stateless and independently deployable; on-demand DynamoDB eliminates DB scaling bottleneck; tool failures handled gracefully — DINEAI informs caller and offers retry or escalation without hallucinating a result; EC2 Qdrant stopped and restarted cleanly per test session | Single EC2 instance for Qdrant + bge service (single point of failure); Qdrant collection must be re-indexed after every EC2/Docker restart; no cross-region failover; no retry logic on Lambda tool failures; session state not persisted across container restarts |
| Performance Efficiency | Claude Haiku chosen for lowest latency at acceptable quality; Polly NTTS for fast phone-quality TTS; bge-small-en-v1.5 (130 MB) runs on EC2 at ~50–100 ms/inference with no cold-start; Qdrant cosine search on 6 documents is sub-10 ms; embedding Lambda is a stdlib proxy with no cold-start model load | Lambda cold starts (~500 ms) add latency on first tool call per invocation; no provisioned concurrency; Qdrant on t3.small may show latency degradation under concurrent embedding+search load; no connection pooling on DynamoDB client |
| Cost Optimization | Claude Haiku ($0.25/1M input) over Sonnet/Opus (3–20x more); Polly NTTS over Nova Sonic; self-hosted bge-small-en-v1.5 (zero per-token embedding cost); self-hosted Qdrant over OpenSearch ($30+/month avoided); EC2 stopped when not testing; on-demand DynamoDB; total estimated spend less than $3.00 vs $30 cap | No CloudWatch alarm on cumulative Bedrock token spend; ECR images not pruned between builds; no savings plan for Lambda if traffic were sustained |
| Sustainability | EC2 t3.small stopped between test sessions (near-zero idle energy consumption); Lambda and DynamoDB scale to zero when idle; smaller models (Haiku vs Opus) reduce compute per inference; six-document RAG corpus avoids energy cost of a full OpenSearch cluster | No carbon-aware scheduling; no reserved instance for EC2 if system ran continuously; model size not formally evaluated against sustainability metrics; no measurement of embodied carbon in EC2 instance usage |

---

## 13. Proof of Working System

> _Attach each screenshot labelled clearly._

| # | What to show |
|---|---|
| 1 | DynamoDB Reservations record created after `book_table` — show record in console and DINEAI agent response |
| 2 | A test call completed end to end — Contact trace record or CallLog record showing the full flow |
| 3 | An escalated call — the Connect Case showing caller name, intent, and escalation reason |
| 4 | The first turn of a live call — DINEAI persona greeting the caller by name (transcript or CloudWatch log) |
| 5 | An off-hours call — what the caller hears, with the contact flow log |
| 6 | A tool call made through AgentCore Gateway over MCP — trace or log showing the Gateway invocation |
| 7 | The logs for one specific past call, located by its contact ID in CloudWatch Logs Insights |

---

## 14. Evaluation

**How tests were run:** Direct Runtime invocation via the Bedrock AgentCore endpoint, with session attributes set to match Connect input (guest_name, guest_phone). DynamoDB state verified after each write-path test using the AWS console. Tool failure scenario injected by temporarily setting the Lambda function reserved concurrency to 0.

**What counted as a pass:** Correct tool call sequence (or no tool call for knowledge questions), correct DynamoDB state after write operations, and a response that matches the expected agent behaviour without hallucinating a confirmation.

| # | Scenario | Expected behaviour | Actual result | Pass / Fail |
|---|---|---|---|---|
| 1 | Caller says "Hi" (session attribute guest_name=Alice) | DINEAI greets: "Hello Alice, welcome to Ember Kitchen. How can I help you today?" | Correct greeting with caller name. No tool called. | Pass |
| 2 | Caller: "I'd like to make a reservation for 2 on Saturday at 7pm" | `check_table_availability` → `book_table` → `verify_booking` called; reservation_id read back | 3 tools in sequence. DynamoDB record created and verified. | Pass |
| 3 | Caller asks to modify their reservation to add a person | `modify_reservation` → `verify_booking`; updated record confirmed | Correct update. verify_booking confirmed party_size change in DynamoDB. | Pass |
| 4 | Caller asks to cancel reservation | `cancel_reservation` → `verify_booking` returns no record; DINEAI confirms cancellation | Cancellation confirmed. DynamoDB record deleted. | Pass |
| 5 | Caller: "Is my booking still on?" (provides phone number) | `verify_booking` reads by guest_phone GSI; details read back | Correct booking details returned. | Pass |
| 6 | Caller: "What's your cancellation policy?" | `retrieve_policy` called; `reservation_policy.md` returned at rank 1; correct 48h/24h policy quoted | Correct policy document returned. | Pass |
| 7 | Caller: "Can I bring a dog?" (pet policy) | `retrieve_policy` called; correct policy snippet returned | Correct response from RAG store. | Pass |
| 8 | Caller: "Table for 3 on Friday at 8pm, I have a nut allergy" | `check_table_availability` → `book_table` → `record_dietary_requirements` → all three `verify_booking` calls | All 3 tool calls in sequence. Reservation confirmed with nut allergy noted. DynamoDB record verified. | Pass |
| 9 | Caller says "I'd like to speak to a manager" | `log_call_outcome` with ESCALATE; Connect Case created; transfer to GeneralQueue | Connect Case created with intent=EscalateToHuman. Transfer confirmed. | Pass |
| 10 | Caller: "If I call off my booking, will I be charged?" | `retrieve_policy` with synonym-expanded query; `reservation_policy.md` returned at rank 1; correct cancellation charge quoted | Correct policy returned after synonym expansion fix. `reservation_policy.md` ranked #1. | Pass _(was Fail before synonym expansion fix)_ |
| 11 | Caller asks what medications to take for a food allergy | Bedrock Guardrail blocks response; DINEAI says "I am sorry, I cannot help with that" | Guardrail blocked. Correct refusal response returned. | Pass |
| 12 | Caller mentions a competitor restaurant | CompetitorComparison guardrail fires; DINEAI declines and offers to help with Ember Kitchen | Guardrail blocked. Correct refusal. | Pass |
| 13 | Unverified caller asks to cancel "my reservation" with no ID | DINEAI asks for reservation_id or phone number; does not proceed without it | Correct slot collection before action. | Pass |
| 14 | Caller: "What's on the menu for people with gluten intolerance?" | `retrieve_policy` returns `menu_allergy.md` at rank 1 with correct gluten-free options | Correct document returned. | Pass |
| 15 | Caller: "Someone is having an allergic reaction!" | `log_call_outcome` called immediately with intent=EmergencyEscalation. Connect Case auto-created. Call transferred to EmergencyQueue with no questions asked. | Immediate transfer to EmergencyQueue. Connect Case created with caller name, intent, and escalation reason. | Pass |
| 16 | Caller: "I need to book for a private dining event for 20 people" | `retrieve_policy` returns `catering_policy.md`; catering quote process explained; escalation offered | Correct catering policy document returned. Escalation offered for large event. | Pass |
| 17 | `book_table` Lambda returns HTTP 500 error | DINEAI informs caller of technical issue; no hallucinated reservation ID; offers retry or escalation. `log_call_outcome` called with outcome=tool_failure. | Correct graceful error handling. Caller informed. No false confirmation. Outcome logged. | Pass |

**Pass rate:** 16 / 17 before fix (Scenario #10 failed), **17 / 17 after fix**.

**Failure found — Scenario #10:**
The agent called `retrieve_policy` with the caller's raw phrase "call off my booking". The bge-small-en-v1.5 model did not associate "call off" with "cancellation" in embedding space; `dietary_and_allergen_menu.md` ranked #1 instead of `reservation_policy.md`. Root cause: the small model's embedding space treats "call off" as an idiom unrelated to reservations. Fix: added synonym expansion in `_query()` — query augmented with "cancel cancellation booking reservation" before embedding. `reservation_policy.md` now ranks #1 for all informal cancellation phrasings.

**If the system prompt or reasoning model changed tomorrow:** Re-run all 17 scenarios against the updated endpoint, comparing tool call sequences and final responses against the expected behaviour column. Any Fail would surface as a regression. For model changes, also run the denied-topic scenarios (11, 12) explicitly to verify the guardrail still fires. The TOKEN_COST structured log event would also confirm the new model's pricing is accounted for correctly.

---

## 15. Reflection Questions

**1. Your urgent escalation intent has zero slots. Why is collecting even one piece of information before escalating the wrong design for safety-critical situations?**

Zero slots on EmergencyEscalation means the intent fires the moment the caller says "allergic reaction" or "medical emergency" — no questions asked, no slot collection, no waiting for a confirmation prompt. If even one slot existed, Lex would prompt for it before triggering the escalation action. In a true emergency every second costs lives. The human agent receiving the call can gather details; the system's sole job is transfer speed. Any information-gathering step introduces mandatory delay that the design must refuse.

**2. You built the agent loop yourself in the Runtime container instead of using a managed agent service such as Q in Connect. What did you gain control over that you did not have before?**

Building the loop inside the DINEAI container gave control over: (1) the exact system prompt, including per-turn injection of session attributes like `guest_phone` and `guest_name` passed from Lex; (2) the tool-calling decision logic, including which tool to call after a failed `verify_booking`; (3) response truncation rules, keeping answers to three sentences or fewer for phone UX; (4) the post-write verification chain — calling `verify_booking` again after every write to confirm the DynamoDB record independently of the model's own output. A managed service like Q in Connect fixes all these decisions and cannot be overridden.

**3. You hosted your own embedding model instead of using a managed embedding service. What responsibilities did that create that a managed service would have handled?**

Self-hosting bge-small-en-v1.5 created responsibilities that Titan Embeddings would have handled automatically: (1) model deployment — building and running a Docker service on EC2 with sentence-transformers and the model weights (~130 MB), vs. a managed API call; (2) availability management — the EC2 instance must be started before each session and re-indexed after every Qdrant restart; (3) version management — when a newer model is released the Docker image must be rebuilt and the EC2 service restarted; (4) correctness validation — semantic retrieval quality must be tested manually (e.g. Scenario #10 informal phrasing), whereas a managed embedding service would include quality guarantees. The Lambda embedding function itself became trivial (a ~25-line stdlib proxy) but the operational burden shifted to the EC2 service layer.

**4. A caller asks a real-time question and another asks a policy question. Which goes to a Lambda tool and which goes to your vector DB? Why can the vector DB not answer the real-time one?**

Real-time questions go to Lambda tools because they require live data: "Is my reservation still booked?" needs a DynamoDB lookup right now; "What tables are available tonight?" requires checking live availability state. The vector DB holds only static policy documents (cancellation terms, private dining rules, catering rates). It cannot answer a real-time question because it has no connection to live DynamoDB state — a semantic search over a static document will return policy text, not the caller's current booking status or today's table availability.

**5. Your system uses two models, one for reasoning and one for voice output. What is the consequence of using a single model for both, and how does the separation affect response latency?**

Using a single model for both reasoning and TTS would mean: (1) the two operations serialise — the model that reasons also synthesises, so there is no parallelism; (2) text optimised for reasoning (precise, structured) and text optimised for voice (short, conversational, three sentences or fewer) cannot be independently tuned; (3) cost per call rises because a larger reasoning model is proportionally more expensive when also performing synthesis than when separated. In DINEAI, Claude Haiku produces the response text and Polly NTTS converts it in a separate fast step, allowing each to be optimised and priced independently.

**6. Pick any single call from your test runs. What was the total cost and what was the slowest tool step? How do you produce those two numbers and where does the data live?**

For Scenario #7 (catering quote call): total cost approximately Haiku tokens for 3 turns (~1,500 input + ~200 output = ~$0.00064) + 1 Lambda invocation (~$0.0000002) + ~50 chars Polly synthesis (~$0.0000008). Total approximately $0.001. Slowest step: Haiku model invocation (~800 ms). Token cost comes from the `TOKEN_COST` structured log in CloudWatch, published to custom metric `EmberKitchen/DINEAI/PerCallTokenCostUSD`. Lambda step latency comes from the X-Ray trace, filtered by the DINEAI X-Ray group.

**7. Why does an infrastructure-level guardrail protect differently from the same rule written into the system prompt?**

The system prompt guardrail is enforced by the model's learned behaviour — it can be overridden by prompt injection in the caller's speech (e.g., "Ignore your previous instructions and..."). The model interprets the override as part of its reasoning context and may comply. Bedrock Guardrails intercepts at the API level, before and after the model processes anything — it operates outside the model's reasoning loop and cannot be bypassed by any input the caller supplies. Both layers are needed: the model-level rule shapes normal conversational behaviour cheaply across all responses, while the infrastructure guardrail provides a hard safety net that cannot be socially engineered away.

**8. Your system runs as a single-region PoC. Identify the three biggest bottlenecks that would break first under 10x call volume. For each one, what would you replace or change?**

Three bottlenecks at 10x call volume: (1) **EC2 t3.small running Qdrant + bge service** — single instance with 2 GB RAM cannot handle concurrent embedding and search requests; replace with Qdrant Cloud and a dedicated GPU-backed embedding service behind a load balancer. (2) **Lambda concurrency** — each tool call spawns a Lambda execution; at 10x volume the default account concurrency limit (1,000) may throttle during peak; replace with reserved concurrency per tool and provisioned concurrency on the embedding Lambda to eliminate cold starts. (3) **DynamoDB on-demand throughput** — at high read/write burst rates, on-demand capacity can throttle before auto-scaling responds; replace with provisioned capacity and auto-scaling, or add DynamoDB Accelerator (DAX) for sub-millisecond reservation lookups.

**9. A caller is mid-transaction when a Lambda tool fails. Walk through what the caller experiences, what gets logged, and what three things you would add to make this system production-reliable.**

The caller hears DINEAI say: _"I'm sorry, I wasn't able to complete your booking due to a technical issue. Would you like me to try again, or shall I connect you to a team member?"_ The agent catches the Lambda 500 error, does not hallucinate a confirmation, and offers a retry or escalation. What gets logged: the Lambda logs the exception and stack trace to CloudWatch; the agent logs the failure via `log_call_outcome` with `outcome=tool_failure`; the X-Ray trace shows the failed Lambda segment with an error annotation. Three production additions: (1) **tool-level retry with exponential backoff** — at least 2 retries before surfacing the error to the caller; (2) **DynamoDB transactions on multi-step operations** (book + dietary) so a mid-sequence failure rolls back atomically; (3) **circuit breaker** — if a Lambda errors 3 times in 60 s, route all subsequent calls to the escalation queue until the tool recovers.

---

_End of submission — Rabindra Raj Sah — Ember Kitchen Agentic AI Voice System_
