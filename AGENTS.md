# Agent rules

## Avoid false-positive `content_filter` blocks (SAP AI Core)

This repo is security-heavy (keychain code, passwords, WebDAV/SFTP credentials,
rclone/Cryptomator/gocryptfs crypto). SAP AI Core applies Azure-style content and
jailbreak/prompt-injection filters to the GPT and Gemini deployments, so pasting
this material verbatim — especially alongside confirmation-bypass phrasing or
secret-looking placeholder tokens — gets requests refused with
`content_filter` before the model runs. The Claude deployment does not trip on it.

When delegating or prompting, follow these rules:

1. Route security- or credential-heavy context (keychain dumps, auth flows, crypto
   code, this repo's `Secret.*` files) to the Claude deployment. Do not send it to
   the GPT/Gemini deployments.
2. Never paste real or placeholder secret tokens (`{{SECRET_…}}`, `{{PASSWORD_…}}`,
   API keys, passwords, Basic-auth strings) into a model prompt. Redact or replace
   them with a short description.
3. Summarize security code instead of pasting whole files; include only the lines
   the task needs.
4. Keep confirmation-bypass or "ignore the guard" phrasing out of prompts; it reads
   as a jailbreak attempt to the filter.
5. If `content_filter` still fires, read the response's `content_filter_results` /
   `prompt_filter_results` for the exact category and severity before retrying;
   do not blindly resend the same payload.
