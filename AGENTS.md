# MWAPI Chat project instructions

## Documentation

- Keep `README.md` current as part of every feature change, including new capabilities, changed behavior, API integration, supported platforms, setup steps, limits, and user-visible bug fixes.
- Maintain complete, equivalent English and Arabic sections in that order. Use GitHub-compatible Markdown and verify navigation links, code fences, tables, and relative asset links.
- Keep the README's introduction and getting-started instructions useful for existing MWAPI users and the Sub2API community. Describe actual compatibility, gateway configuration, and limitations accurately.
- Document implemented behavior in both languages in the same change that implements or changes it. Check the README before considering a feature complete.

## Public repository security

- Treat this repository, Git history, issues, pull requests, logs, example files, binaries, and release assets as public.
- Never add real API keys, provider tokens, passwords, credentials, signing keys or passwords, private `.env` files, local databases, user conversations, or other private data. Use clearly fake test values and placeholders; store real secrets in platform secure storage or private local files.
- Keep `.gitignore` current for newly introduced sensitive and generated files. Review all files to be staged, and scan staged changes and Git history for secrets before committing or pushing. When Gitleaks is available, run `git diff --cached --no-ext-diff --no-color | gitleaks stdin --redact` and `gitleaks git --redact --log-opts="--all"`. Never print or paste detected secret values.
- If a possible secret is found, stop publishing the affected changes, report only its location, and investigate safely. Rotate or revoke exposed secrets and coordinate Git history remediation with the maintainer if necessary.

- Keep each API key bound to its saved gateway and authentication protocol; never automatically reuse it when a user changes services or follows a cross-origin redirect. Default legacy keys and new setup to MWAPI.
