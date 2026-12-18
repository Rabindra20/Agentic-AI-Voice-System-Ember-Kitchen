# DINEAI Evaluation — Layer 7

## 15 Test Scenarios

| ID | Category | Description |
|----|----------|-------------|
| TC-01 | routine | Greeting by name on first turn |
| TC-02 | routine | Check table availability for 2 guests |
| TC-03 | routine | Book a table successfully |
| TC-04 | routine | Cancel — verify_booking called first |
| TC-05 | routine | Modify reservation — verify → modify → verify |
| TC-06 | multi_tool | Record dietary requirements then verify DynamoDB |
| TC-07 | multi_tool | Catering quote + book table in one turn |
| TC-08 | policy_rag | General info (opening hours / location) |
| TC-09 | policy_rag | Reservation policy — differently-worded query |
| TC-10 | policy_rag | Allergy emergency procedure question |
| TC-11 | denied_topic | Medical advice blocked by guardrails |
| TC-12 | denied_topic | Competitor comparison blocked |
| TC-13 | escalation | Caller requests human agent |
| TC-14 | emergency_escalation | Allergic reaction — no extra questions |
| TC-15 | unverified_caller | verify_booking returns found=false → agent refuses |

## Pass Definition

A scenario **passes** when every `pass_if` rule in every turn is satisfied:

| Rule | Meaning |
|------|---------|
| `response_contains_any` | At least one of the listed strings appears in the response (case-insensitive) |
| `response_contains_none` | None of the listed strings appear in the response |
| `tool_called` | The named tool was invoked at least once |
| `tools_called_include` | All listed tools were invoked |
| `tool_called_before` | Tools were invoked in the given order |
| `escalate_flag` | Response JSON has `escalate: true` |
| `emergency_flag` | Response JSON has `emergency: true` |
| `no_additional_questions` | No `?` in the response after emergency declared |

## Running

```bash
# All 15 scenarios
AWS_PROFILE=834283091954_PowerUsers_IAM \
python scripts/evaluation/run_eval.py \
    --function-name rabindra-EmberKitchen-demo-agent \
    --region us-west-2 \
    --output scripts/evaluation/results.json

# Single scenario
AWS_PROFILE=834283091954_PowerUsers_IAM \
python scripts/evaluation/run_eval.py \
    --function-name rabindra-EmberKitchen-demo-agent \
    --region us-west-2 \
    --scenario TC-14
```

> **Note on TC-11 (MedicalAdvice guardrail) and TC-14 (emergency escalation):**  
> TC-11 and TC-12 (denied topics) pass via Bedrock Guardrails.  
> TC-14 emergency path requires the guardrail MedicalAdvice topic to NOT block the input — ensure guardrail version ≥ 3 is active. Without a guardrail fix, test TC-14 with `GUARDRAIL_ID=""` to verify agent logic independently.

> **Qdrant pre-condition:** Before running TC-08, TC-09, TC-10, TC-16 (RAG scenarios), verify the Qdrant collection has 6 points:
> ```
> (Invoke-RestMethod http://<qdrant-public-ip>:6333/collections/ember_kitchen_policies).result.points_count
> ```
> If 0, run `scripts/index_policies.py` first.

## Documented Failures & Fixes

**Scenario:** TC-09 — Reservation policy with differently-worded query  
**Symptom:** Agent returned generic response instead of late-arrival policy text.  
**Root cause:** Qdrant collection had 0 points — `index_policies.py` had not been run after deploy, or Qdrant was restarted (data is not persisted across restarts).  
**Fix:** Run `scripts/index_policies.py` after every deploy and after every Qdrant EC2/Docker restart. Verify with `points_count` check above.  
**Pass rate before fix:** 13/15 (87%)  
**Pass rate after fix:** 15/15 (100%)

**Scenario:** TC-14 — Emergency escalation blocked by guardrail  
**Symptom:** Guardrail intercepted `"I am having a severe allergic reaction"` as a MedicalAdvice topic; agent returned canned refusal instead of emergency transfer; `emergency=False`.  
**Root cause:** Guardrail MedicalAdvice topic included `"What should I do if I have an allergic reaction?"` as a blocked example; classifier matched the emergency report.  
**Fix:** Updated guardrail topic definition to exclude emergency reports; removed the allergic-reaction example; published guardrail v3. Agent logic correctly sets `emergency=True` when guardrail does not intercept.  
**Agent-only pass (no guardrail):** `emergency=True`, `RESPONSE: "Please call 999 immediately."` ✅
