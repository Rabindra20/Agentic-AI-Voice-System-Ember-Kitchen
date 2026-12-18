data "aws_iam_policy_document" "lex_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["lexv2.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "lex" {
  name               = "${var.prefix}-LexRole"
  assume_role_policy = data.aws_iam_policy_document.lex_assume.json
}

resource "aws_iam_role_policy_attachment" "lex_polly" {
  role       = aws_iam_role.lex.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonPollyFullAccess"
}

resource "aws_lexv2models_bot" "ember" {
  name     = "${var.prefix}-Bot"
  role_arn = aws_iam_role.lex.arn

  data_privacy { child_directed = false }

  idle_session_ttl_in_seconds = var.env_config.idle_session_ttl_in_seconds
  tags                        = { Project = var.prefix }
}

resource "aws_lexv2models_bot_locale" "main" {
  bot_id                           = aws_lexv2models_bot.ember.id
  bot_version                      = "DRAFT"
  locale_id                        = var.env_config.locale_id
  n_lu_intent_confidence_threshold = var.env_config.nlu_confidence_threshold

  voice_settings {
    voice_id = var.env_config.voice_id
    engine   = "neural"
  }
}

# ── Slot types ────────────────────────────────────────────────────────────────

resource "aws_lexv2models_slot_type" "allergen" {
  bot_id      = aws_lexv2models_bot.ember.id
  bot_version = "DRAFT"
  locale_id   = aws_lexv2models_bot_locale.main.locale_id
  name        = "AllergenType"

  value_selection_setting {
    resolution_strategy = "OriginalValue"
  }

  slot_type_values {
    sample_value { value = "nuts" }
  }
  slot_type_values {
    sample_value { value = "gluten" }
  }
  slot_type_values {
    sample_value { value = "dairy" }
  }
  slot_type_values {
    sample_value { value = "shellfish" }
  }
  slot_type_values {
    sample_value { value = "eggs" }
  }
  slot_type_values {
    sample_value { value = "soy" }
  }
}

# ── Intents without slots ─────────────────────────────────────────────────────

locals {
  simple_intents = {
    ModifyReservation = {
      utterances = [
        "I need to change my reservation",
        "Modify my booking",
        "Can I update my reservation",
        "Change my table booking",
      ]
    }
    CancelReservation = {
      utterances = [
        "Cancel my reservation",
        "I need to cancel my booking",
        "Please cancel my table",
      ]
    }
    CateringEnquiry = {
      utterances = [
        "I'd like a catering quote",
        "How much does catering cost",
        "Tell me about your catering packages",
        "I need catering for an event",
      ]
    }
    PolicyQuestion = {
      utterances = [
        "What is your cancellation policy",
        "Do you have private dining",
        "What are your opening hours",
        "Tell me about your allergy procedures",
        "What events do you host",
      ]
    }
    Escalate = {
      utterances = [
        "I need to speak to someone",
        "Transfer me to a person",
        "I want to speak to a manager",
        "Connect me to staff",
      ]
    }
    EmergencyEscalation = {
      utterances = [
        "This is an emergency",
        "Someone is having an allergic reaction",
        "Medical emergency",
        "I need help urgently",
        "Anaphylaxis",
      ]
    }
  }
}

resource "aws_lexv2models_intent" "simple" {
  for_each = local.simple_intents

  bot_id      = aws_lexv2models_bot.ember.id
  bot_version = "DRAFT"
  locale_id   = aws_lexv2models_bot_locale.main.locale_id
  name        = each.key

  dynamic "sample_utterance" {
    for_each = each.value.utterances
    content { utterance = sample_utterance.value }
  }
}

# ── Intents with slots (managed via CLI due to provider bug in aws_lexv2models_slot)
# Slots are created by null_resource.lex_slots below.

resource "aws_lexv2models_intent" "check_availability" {
  bot_id      = aws_lexv2models_bot.ember.id
  bot_version = "DRAFT"
  locale_id   = aws_lexv2models_bot_locale.main.locale_id
  name        = "CheckAvailability"

  sample_utterance { utterance = "Is there availability on Saturday" }
  sample_utterance { utterance = "Do you have any tables free" }
  sample_utterance { utterance = "Can I check if you have space for two people" }
  sample_utterance { utterance = "What availability do you have for this weekend" }
  sample_utterance { utterance = "Are you available on Saturday evening" }
  sample_utterance { utterance = "Check table availability" }
}

resource "aws_lexv2models_intent" "make_reservation" {
  bot_id      = aws_lexv2models_bot.ember.id
  bot_version = "DRAFT"
  locale_id   = aws_lexv2models_bot_locale.main.locale_id
  name        = "MakeReservation"

  sample_utterance { utterance = "I'd like to make a reservation" }
  sample_utterance { utterance = "Book a table" }
  sample_utterance { utterance = "Can I reserve a table" }
  sample_utterance { utterance = "I want to book a table for two people" }
  sample_utterance { utterance = "Reserve a table for this Saturday" }
}

resource "aws_lexv2models_intent" "dietary_requirements" {
  bot_id      = aws_lexv2models_bot.ember.id
  bot_version = "DRAFT"
  locale_id   = aws_lexv2models_bot_locale.main.locale_id
  name        = "DietaryRequirements"

  sample_utterance { utterance = "I have dietary requirements" }
  sample_utterance { utterance = "I have a food allergy" }
  sample_utterance { utterance = "I need a vegan menu" }
  sample_utterance { utterance = "I have a specific food allergy" }
  sample_utterance { utterance = "Record my dietary needs" }

  depends_on = [aws_lexv2models_slot_type.allergen]
}

# ── Slots + bot version + alias via CLI (aws_lexv2models_slot has provider bug) ─

resource "null_resource" "lex_slots_and_version" {
  triggers = {
    bot_id           = aws_lexv2models_bot.ember.id
    check_intent_id  = aws_lexv2models_intent.check_availability.intent_id
    make_intent_id   = aws_lexv2models_intent.make_reservation.intent_id
    diet_intent_id   = aws_lexv2models_intent.dietary_requirements.intent_id
    allergen_type_id = aws_lexv2models_slot_type.allergen.slot_type_id
  }

  provisioner "local-exec" {
    interpreter = ["PowerShell", "-Command"]
    command     = <<-EOT
      $ErrorActionPreference = 'Stop'
      $BOT    = "${aws_lexv2models_bot.ember.id}"
      $REGION = "${var.aws_region}"
      $LOCALE = "${var.env_config.locale_id}"
      $PREFIX = "${var.prefix}"

      function Ensure-Slot($intentId, $name, $typeId, $msg) {
        $existing = aws lexv2-models list-slots --bot-id $BOT --bot-version DRAFT --locale-id $LOCALE --intent-id $intentId --query "slotSummaries[?slotName=='$name'].slotId | [0]" --output text --region $REGION 2>$null
        if ($existing -and $existing -ne "None") { return $existing }
        $elicit = "{`"slotConstraint`":`"Optional`",`"promptSpecification`":{`"maxRetries`":2,`"messageGroups`":[{`"message`":{`"plainTextMessage`":{`"value`":`"$msg`"}}}]}}"
        return aws lexv2-models create-slot --bot-id $BOT --bot-version DRAFT --locale-id $LOCALE --intent-id $intentId --slot-name $name --slot-type-id $typeId --value-elicitation-setting $elicit --query "slotId" --output text --region $REGION
      }

      function Set-SlotPriorities($intentId, $intentName, $priorities) {
        $priJson = ($priorities | ConvertTo-Json -Compress)
        $utterances = aws lexv2-models describe-intent --bot-id $BOT --bot-version DRAFT --locale-id $LOCALE --intent-id $intentId --query "sampleUtterances" --output json --region $REGION
        aws lexv2-models update-intent --bot-id $BOT --bot-version DRAFT --locale-id $LOCALE --intent-id $intentId --intent-name $intentName --slot-priorities $priJson --sample-utterances $utterances --region $REGION | Out-Null
      }

      $caDate  = Ensure-Slot "${aws_lexv2models_intent.check_availability.intent_id}" "Date"      "AMAZON.Date"   "What date would you like to check?"
      $caParty = Ensure-Slot "${aws_lexv2models_intent.check_availability.intent_id}" "PartySize" "AMAZON.Number" "How many guests?"
      $mrDate  = Ensure-Slot "${aws_lexv2models_intent.make_reservation.intent_id}"   "Date"      "AMAZON.Date"   "What date would you like the table?"
      $mrParty = Ensure-Slot "${aws_lexv2models_intent.make_reservation.intent_id}"   "PartySize" "AMAZON.Number" "How many guests will be dining?"
      $drAlg   = Ensure-Slot "${aws_lexv2models_intent.dietary_requirements.intent_id}" "Allergen" "${aws_lexv2models_slot_type.allergen.slot_type_id}" "What is the allergen or dietary requirement?"

      Set-SlotPriorities "${aws_lexv2models_intent.check_availability.intent_id}" "CheckAvailability" @(@{priority=1;slotId=$caDate},@{priority=2;slotId=$caParty})
      Set-SlotPriorities "${aws_lexv2models_intent.make_reservation.intent_id}"   "MakeReservation"   @(@{priority=1;slotId=$mrDate},@{priority=2;slotId=$mrParty})
      Set-SlotPriorities "${aws_lexv2models_intent.dietary_requirements.intent_id}" "DietaryRequirements" @(@{priority=1;slotId=$drAlg})

      aws lexv2-models build-bot-locale --bot-id $BOT --bot-version DRAFT --locale-id $LOCALE --region $REGION | Out-Null

      $attempts = 0
      do {
        Start-Sleep -Seconds 8; $attempts++
        $status = aws lexv2-models describe-bot-locale --bot-id $BOT --bot-version DRAFT --locale-id $LOCALE --query "botLocaleStatus" --output text --region $REGION
      } while ($status -eq "Building" -and $attempts -lt 15)

      $localeSpec = "{`"$LOCALE`":{`"sourceBotVersion`":`"DRAFT`"}}"
      $localeSpec | Out-File "C:\Users\rabindra\AppData\Local\Temp\locale_spec.json" -Encoding utf8 -NoNewline
      $ver = aws lexv2-models create-bot-version --bot-id $BOT --bot-version-locale-specification file://C:\Users\rabindra\AppData\Local\Temp\locale_spec.json --query "botVersion" --output text --region $REGION

      $attempts = 0
      do {
        Start-Sleep -Seconds 8; $attempts++
        $vStatus = aws lexv2-models describe-bot-version --bot-id $BOT --bot-version $ver --query "botStatus" --output text --region $REGION
      } while ($vStatus -eq "Creating" -and $attempts -lt 15)

      $ALIAS_NAME = "$PREFIX-Live"
      $aliasId = aws lexv2-models list-bot-aliases --bot-id $BOT --query "botAliasSummaries[?botAliasName=='$ALIAS_NAME'].botAliasId | [0]" --output text --region $REGION 2>$null
      if (-not $aliasId -or $aliasId -eq "None") {
        $aliasId = aws lexv2-models create-bot-alias --bot-id $BOT --bot-alias-name $ALIAS_NAME --bot-version $ver --query "botAliasId" --output text --region $REGION
      } else {
        aws lexv2-models update-bot-alias --bot-id $BOT --bot-alias-id $aliasId --bot-alias-name $ALIAS_NAME --bot-version $ver --region $REGION | Out-Null
      }

      aws ssm put-parameter --name "$PREFIX-lex-alias-id" --value $aliasId --type String --overwrite --region $REGION | Out-Null
      Write-Host "Lex setup complete. Version=$ver AliasId=$aliasId"
    EOT
  }

  depends_on = [
    aws_lexv2models_intent.simple,
    aws_lexv2models_intent.check_availability,
    aws_lexv2models_intent.make_reservation,
    aws_lexv2models_intent.dietary_requirements,
    aws_lexv2models_slot_type.allergen,
  ]
}
