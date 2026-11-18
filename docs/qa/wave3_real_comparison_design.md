# Comparison design frozen before its requests

Optional component comparison, not an A/B evaluation of complete agent journeys.
Run direct first, delegated second, exactly one request each, common campaign
ledger and the same local llama3.2:latest digest. Both receive the same revision2
source bytes, user prompt and child system prompt, no tools, temperature0,
num_ctx8192, maxTokens768, maxSteps1 and maxima1inference/1POST. Source selection
uses the same contextRequest(query,4096,768). The two outputs are judged by the
already frozen B criteria: actual current limit, source citation and revision.

The harness compares the raw upstream JSON messages/tools/options/model after
both requests. Different payloads invalidate a controlled comparison and are
reported as such. No retry, model change or prompt adjustment is allowed. One
observation per arm supports neither a general quality claim nor a monetary gain.
Direct/delegated IDs and exact inputs/outputs stay in the durable campaign wire.
