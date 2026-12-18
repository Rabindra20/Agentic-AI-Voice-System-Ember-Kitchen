---
name: ember-kitchen
description: >
  Project skill for the Ember Kitchen Agentic AI Voice System (DINEAI). Use this skill
  whenever the user asks to deploy, build, push, test, check status, plan, apply, invoke,
  or run anything related to the Ember Kitchen project. Covers: ECR image builds, Terraform
  plan/apply, Lambda invocations, Qdrant health checks, Connect verification, and common
  day-to-day ops. Trigger on: "deploy", "push image", "build agent", "terraform", "plan",
  "apply", "test lambda", "check qdrant", "check connect", "check status", "run tests",
  "index policies", "invoke", or any mention of ember kitchen infrastructure.
---

# Ember Kitchen — DINEAI Project Skill

## Project Constants

```
AWS_PROFILE : 834283091954_PowerUsers_IAM
AWS_ACCOUNT  : 834283091954
REGION       : us-west-2
PREFIX       : rabindra-EmberKitchen-demo
TF_BIN       : D:\Downloads\terraform_1.14.2_windows_386\terraform.exe
TF_DIR       : D:\git\Agentic-AI-Voice-System-Ember-Kitchen\terraform
PROJECT_ROOT : D:\git\Agentic-AI-Voice-System-Ember-Kitchen
PYTHON       : C:\Users\rabindra\.pyenv\pyenv-win\versions\3.12.10\python.exe
ECR_AGENT    : 834283091954.dkr.ecr.us-west-2.amazonaws.com/rabindra-emberkitchen-demo-agent
```

## 1. Deploy — Build & Push Agent Docker Image to ECR

ECR login workaround (Docker Desktop credential store bug on Windows):

```powershell
$PROFILE = "834283091954_PowerUsers_IAM"
$REGION  = "us-west-2"
$ECR     = "834283091954.dkr.ecr.$REGION.amazonaws.com"

$pass = aws ecr get-login-password --region $REGION --profile $PROFILE
$bytes = [System.Text.Encoding]::UTF8.GetBytes("AWS:$pass")
$b64   = [Convert]::ToBase64String($bytes)
$cfg   = @{ auths = @{ $ECR = @{ auth = $b64 } } } | ConvertTo-Json -Depth 5
$tmp   = "$env:TEMP\docker_cfg_ecr"
New-Item -ItemType Directory -Force $tmp | Out-Null
$cfg | Set-Content "$tmp\config.json"

docker --config $tmp build -t ember-agent:latest docker/agent/
docker --config $tmp tag ember-agent:latest "${ECR}/rabindra-emberkitchen-demo-agent:latest"
docker --config $tmp push "${ECR}/rabindra-emberkitchen-demo-agent:latest"
```

Verify push:
```powershell
aws ecr list-images --profile $PROFILE --region $REGION `
  --repository-name rabindra-emberkitchen-demo-agent `
  --query "imageIds[*].imageTag" --output table
```

## 2. Deploy — Terraform Plan & Apply

Always set `AWS_PROFILE` before running Terraform.

```powershell
$env:AWS_PROFILE = "834283091954_PowerUsers_IAM"
$TF = "D:\Downloads\terraform_1.14.2_windows_386\terraform.exe"

# Plan
& $TF -chdir="D:\git\Agentic-AI-Voice-System-Ember-Kitchen\terraform" plan

# Apply (confirm when prompted)
& $TF -chdir="D:\git\Agentic-AI-Voice-System-Ember-Kitchen\terraform" apply

# Targeted apply (single resource)
& $TF -chdir="D:\git\Agentic-AI-Voice-System-Ember-Kitchen\terraform" apply -target=module.lambda
```

After apply, get outputs:
```powershell
& $TF -chdir="D:\git\Agentic-AI-Voice-System-Ember-Kitchen\terraform" output -json
```

## 3. Check Status — All Components

### EC2 Qdrant Instance
```powershell
$PROFILE = "834283091954_PowerUsers_IAM"
$REGION  = "us-west-2"
$INSTANCE_ID = "i-0809d03041ab31e56"

# State + public IP
aws ec2 describe-instances --profile $PROFILE --region $REGION `
  --instance-ids $INSTANCE_ID `
  --query "Reservations[0].Instances[0].{State:State.Name,PublicIP:PublicIpAddress,PrivateIP:PrivateIpAddress}" `
  --output table

# Get current public IP (changes on restart)
$IP = aws ec2 describe-instances --profile $PROFILE --region $REGION `
  --instance-ids $INSTANCE_ID `
  --query "Reservations[0].Instances[0].PublicIpAddress" --output text
```

### Qdrant & bge Service Health
```powershell
# Qdrant REST health (port 6333)
Invoke-RestMethod "http://${IP}:6333/healthz"

# bge embedding service (port 8080)
Invoke-RestMethod -Method POST "http://${IP}:8080" `
  -ContentType "application/json" `
  -Body '{"action":"query","query":"test","top_k":1}'

# Policy docs indexed (must be 6)
(Invoke-RestMethod "http://${IP}:6333/collections/ember_kitchen_policies").result.points_count
```

### Lambda Functions
```powershell
aws lambda list-functions --profile $PROFILE --region $REGION `
  --query "Functions[?contains(FunctionName,'EmberKitchen')].{Name:FunctionName,State:State}" `
  --output table
```

### Amazon Connect
```powershell
aws connect list-instances --profile $PROFILE --region $REGION `
  --query "InstanceSummaryList[?contains(InstanceAlias,'EmberKitchen')].[InstanceAlias,InstanceStatus]" `
  --output table
```

## 4. Test — Invoke Lambda Functions Directly

### verify_booking
```powershell
$payload = '{"tool_name":"verify_booking","parameters":{"guest_phone":"+441234567890"}}' 
aws lambda invoke --profile $PROFILE --region $REGION `
  --function-name rabindra-EmberKitchen-demo-tools `
  --payload $payload --cli-binary-format raw-in-base64-out `
  response.json && Get-Content response.json | ConvertFrom-Json | ConvertTo-Json -Depth 5
```

### book_table
```powershell
$payload = '{"tool_name":"book_table","parameters":{"guest_name":"Test User","guest_phone":"+449999999999","date":"2026-12-20","time":"19:00","party_size":2}}'
aws lambda invoke --profile $PROFILE --region $REGION `
  --function-name rabindra-EmberKitchen-demo-tools `
  --payload $payload --cli-binary-format raw-in-base64-out `
  response.json && Get-Content response.json
```

### Full agent turn
```powershell
$payload = @{
  sessionAttributes    = @{ guest_name = "Alice"; guest_phone = "+441234567890" }
  conversationHistory  = @()
  inputText            = "I'd like to book a table for 2 on Saturday at 7pm"
} | ConvertTo-Json

aws lambda invoke --profile $PROFILE --region $REGION `
  --function-name rabindra-EmberKitchen-demo-agent `
  --payload $payload --cli-binary-format raw-in-base64-out `
  response.json && Get-Content response.json | ConvertFrom-Json | ConvertTo-Json -Depth 5
```

## 5. Index Policies (run after EC2/Qdrant restart)

Qdrant loses data on Docker restart. Re-index whenever EC2 restarts:

```powershell
$PYTHON = "C:\Users\rabindra\.pyenv\pyenv-win\versions\3.12.10\python.exe"
$env:AWS_PROFILE = "834283091954_PowerUsers_IAM"
$env:AWS_DEFAULT_REGION = "us-west-2"

cd D:\git\Agentic-AI-Voice-System-Ember-Kitchen
& $PYTHON scripts/index_policies.py

# Verify 6 docs indexed
$IP = aws ec2 describe-instances --profile $env:AWS_PROFILE --region $env:AWS_DEFAULT_REGION `
  --instance-ids i-0809d03041ab31e56 `
  --query "Reservations[0].Instances[0].PublicIpAddress" --output text
(Invoke-RestMethod "http://${IP}:6333/collections/ember_kitchen_policies").result.points_count
```

## 6. EC2 Cost Control — Start / Stop Qdrant EC2

```powershell
$PROFILE     = "834283091954_PowerUsers_IAM"
$REGION      = "us-west-2"
$INSTANCE_ID = "i-0809d03041ab31e56"

# Stop (saves ~$0.023/hr)
aws ec2 stop-instances --profile $PROFILE --region $REGION --instance-ids $INSTANCE_ID

# Start
aws ec2 start-instances --profile $PROFILE --region $REGION --instance-ids $INSTANCE_ID

# Wait for running
aws ec2 wait instance-running --profile $PROFILE --region $REGION --instance-ids $INSTANCE_ID
Write-Host "EC2 running. Get new public IP before testing."
```

**After EC2 start:** public IP changes — always fetch it fresh. Re-index policies if Qdrant collection is empty.

## 7. Watch Live Logs (CloudWatch)

```powershell
# DINEAI agent logs
aws logs tail "/ember-kitchen/rabindra-EmberKitchen-demo/dineai" `
  --profile $PROFILE --region $REGION --follow

# Tool Lambda logs (replace <tool> with function suffix)
aws logs tail "/aws/lambda/rabindra-EmberKitchen-demo-tools" `
  --profile $PROFILE --region $REGION --follow
```

## 8. Build Lambda Layer (if packages added to lambda/layer/requirements.txt)

```bash
bash scripts/build_lambda_layer.sh
# Then terraform apply to upload new layer
```

## 9. Key File Locations

| What | Path |
|------|------|
| Agent logic | `docker/agent/agent.py` |
| Tool Lambdas | `lambda/tools.py` |
| Embedding proxy | `lambda/embedding_handler.py` |
| Policy docs | `docs/policies/*.md` |
| Index script | `scripts/index_policies.py` |
| Terraform root | `terraform/` |
| Toggle features | `terraform/toggles.locals.tf` |
| Lex intents | `terraform/lex.locals.tf` |
| Connect config | `terraform/connect.locals.tf` |

## 10. Common Troubleshooting

| Symptom | Fix |
|---------|-----|
| Embedding returns 0 results | EC2 restarted — re-index policies (`scripts/index_policies.py`) |
| Lambda `EMBED_SERVICE_URL` wrong IP | EC2 public IP changed — `terraform apply` to update env var |
| ECR push fails (credential store) | Use `--config $tmp` workaround from Section 1 |
| Terraform plan DNS error | Transient network issue — retry |
| Guardrail blocks emergency test | MedicalAdvice topic intercepts — test without guardrail or via direct Lambda invoke |
| `connect_cases_domain_id` missing | Set in `terraform/connect.locals.tf` after Connect Cases domain is created |
