#!/usr/bin/env bash

# === CONFIG ===
AWS_PROFILE=<PROFILE>
QUEUE_URL="https://sqs.<REGION>.amazonaws.com/<ACCOUNT_ID>/<QUEUE_NAME>"
TOPIC_ARN="arn:aws:sns:<REGION>:<ACCOUNT_ID>:<TOPIC"
MAX_MESSAGES=10       # SQS max per receive-message
WAIT_TIME=2           # seconds
VISIBILITY_TIMEOUT=30 # seconds
ONE_BATCH_ONLY=true   # set to false to drain entire DLQ

export AWS_PROFILE=$AWS_PROFILE

while true; do
  # Receive up to MAX_MESSAGES messages
  messages_json=$(aws sqs receive-message \
    --queue-url "$QUEUE_URL" \
    --max-number-of-messages $MAX_MESSAGES \
    --wait-time-seconds $WAIT_TIME \
    --visibility-timeout $VISIBILITY_TIMEOUT \
    --output json)

    # Exit if no messages received
    msg_count=$(echo "$messages_json" | grep -o '"MessageId"' | wc -l)
    if [ "$msg_count" -eq 0 ]; then
        echo "No more messages found. Exiting."
        break
    fi

    # Sanitize Body, filter by TopicArn
    entries=$(echo "$messages_json" | jq -c --arg TOPIC_ARN "$TOPIC_ARN" '
        .Messages[]? 
        | select(.Body | contains($TOPIC_ARN))
        | {Id: .MessageId, ReceiptHandle: .ReceiptHandle}
    ')

    # Log SQS and SNS message IDs separately
    echo "$messages_json" | jq -r --arg TOPIC_ARN "$TOPIC_ARN" '
        .Messages[]? 
        | select(.Body | contains($TOPIC_ARN))
        | "Deleting SQS: \(.MessageId) SNS: \(.Body)"
    '

  # Skip if no matching messages
  if [ -z "$entries" ]; then
    echo "No matching messages in this batch. Continuing..."
    [ "$ONE_BATCH_ONLY" = true ] && break
    continue
  fi

  # Prepare entries array for delete-message-batch
  entries_array=$(echo "$entries" | jq -s '.')

  # Delete batch
  aws sqs delete-message-batch \
    --queue-url "$QUEUE_URL" \
    --entries "$entries_array"

  # Stop if we only want one batch
  [ "$ONE_BATCH_ONLY" = true ] && break

done