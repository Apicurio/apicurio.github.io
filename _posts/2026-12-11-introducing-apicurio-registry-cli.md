---
layout: post
title: "Introducing the Apicurio Registry CLI"
date: 2026-12-11 12:00:00
author: vandanayadav
categories: registry cli authentication
---

Managing schemas and APIs from a web UI works great for browsing and one-off edits, but when you need to automate workflows, integrate with CI/CD pipelines, or just move fast from the terminal, you need a command-line tool. **Apicurio Registry CLI** (`acr`) brings the full power of Apicurio Registry to your terminal — artifact management, version control, content validation rules, search, authentication, and GitOps management, all from a single native binary.

---

# Getting Started

The CLI ships as a **GraalVM native executable** — no JVM required. Download the ZIP for your platform from [GitHub Releases](https://github.com/Apicurio/apicurio-registry/releases), extract it, and run the installer:

| Platform | Architecture | ZIP Classifier |
|----------|-------------|----------------|
| Linux | x86_64 | `linux-x86_64` |
| macOS | aarch64 (Apple Silicon) | `osx-aarch64` |
| Windows | x86_64 | `windows-x86_64` |

```bash
unzip apicurio-registry-cli-*.zip
cd apicurio-registry-cli-*
./acr install
```

The installer adds the binary to your `PATH` and sets up **shell completions** for bash (Linux) and zsh (macOS). On Windows, run `acr.cmd install` instead. For **system-wide installation**, `sudo ./acr install --global` installs to `/usr/local` so all users share one binary.

The CLI also **auto-updates** — it checks for new versions once a day. Update manually with `acr update`, or postpone with `acr update --postpone`.

# Walkthrough: From Zero to a Governed Schema

Here's what a typical workflow looks like — start a registry, register a schema, add a compatibility rule, evolve the schema, and search for it. This touches groups, artifacts, versions, rules, and search in one flow.

**Start a registry and connect:**

```bash
docker run -d -p 8080:8080 quay.io/apicurio/apicurio-registry:latest

acr context create local http://localhost:8080
```

Contexts store the registry URL, authentication settings, and optional default group and artifact IDs. You can manage multiple contexts (dev, staging, production) and switch with `acr context use <name>`.

**Create a group and register an Avro schema:**

```bash
acr group create payments --description "Payment service schemas"

cat > order.avsc << 'EOF'
{
  "type": "record",
  "name": "Order",
  "namespace": "com.example",
  "fields": [
    {"name": "orderId", "type": "string"},
    {"name": "customerId", "type": "string"},
    {"name": "amount", "type": "double"},
    {"name": "status", "type": {"type": "enum", "name": "Status",
      "symbols": ["PENDING", "CONFIRMED", "SHIPPED"]}}
  ]
}
EOF

acr artifact create order-schema -g payments -f order.avsc
```

The CLI auto-detects the content type from the file extension, and you can pipe from stdin with `-f -`. Labels (`--set-label env=prod`) and descriptions work on groups, artifacts, and versions.

**Lock it down with a compatibility rule, then evolve the schema:**

```bash
acr artifact rule create COMPATIBILITY -c BACKWARD -g payments -a order-schema

acr artifact version create -a order-schema -g payments -f order-v2.avsc \
  --name "v2" --description "Added shipping address"
```

If `order-v2.avsc` removes or renames a field, the registry rejects it. Rules can be set at three levels — global, group, or artifact — and the most specific one wins. The CLI manages all three: `acr rule` (global), `acr group rule` (group), and `acr artifact rule` (artifact).

**Find what you need:**

```bash
acr search artifact --label env=prod -o json | jq '.[].artifactId'
acr search version --state DEPRECATED -a order-schema -g payments
acr search content -f order.avsc --type AVRO
```

Search supports filtering by name, type, label, state, and content. Every command supports `-o json` for scripting and `--columns` to pick specific table columns.

**Skip the `-g` and `-a` flags:**

Enable auto-context and the CLI remembers your current group and artifact:

```bash
acr config set context.auto-update=true
acr group create payments           # saves "payments" to context
acr artifact create order-schema -f order.avsc  # saves "order-schema"
acr artifact get                     # uses payments/order-schema automatically
```

# Interactive Mode

Add `--interactive` to artifact listings and the CLI opens a navigable terminal table instead of static output:

```bash
acr artifact -g payments --interactive
```

Arrow keys move the selection, `Enter` prints the artifact's metadata, `d` deletes with confirmation, `/` filters client-side, and `PgUp`/`PgDn` switch pages. Server-side search filters apply before the table loads, so you can combine both.

# Authentication

Production registries require authentication. The CLI supports **Basic Auth** and **OAuth2 Client Credentials**, with credentials stored in your **OS Keychain** (macOS Keychain, Linux Secret Service, or Windows Credential Manager) — never in plain text config files. Authentication is per-context, so each registry connection can use different credentials.

## Basic Auth

Username and password are sent with **every request** as a Base64-encoded `Authorization` header. The registry delegates validation to [Keycloak](https://www.keycloak.org/) (an OIDC identity provider).

```bash
acr login --username admin
```

The CLI prompts for the password interactively, or accepts `--password` for non-interactive use. Simple to set up, ideal for **development and testing**.

## OAuth2 Client Credentials

Your credentials go to Keycloak **once** to obtain a short-lived access token (5 minutes by default). Every request after that carries just the token, and the SDK refreshes it automatically when it expires.

```bash
# OIDC discovery (recommended) — discovers the token endpoint automatically
acr login --client-id registry-api --auth-server-url http://localhost:8180/realms/registry

# Or with an explicit token endpoint
acr login --client-id registry-api \
  --token-endpoint http://localhost:8180/realms/registry/protocol/openid-connect/token
```

Recommended for **production and CI/CD** — credentials are exposed only on the initial token request, not on every API call.

## Choosing Between Them

|                      | Basic Auth                           | OAuth2 Client Credentials         |
|----------------------|--------------------------------------|-----------------------------------|
| What's sent          | Username + password on every request | Token (obtained once)             |
| Credential exposure  | Every request                        | Only the first request            |
| Token expiry         | N/A — password is long-lived         | 5 min default, auto-refreshed    |
| Best for             | Development, testing                 | Production, CI/CD                 |

## Headless Environments

CI/CD pipelines and containers don't have a keychain. The `--allow-unsafe-credential-storage` flag falls back to **file-based storage** with `0600` permissions:

```bash
acr login --username admin --password secret --allow-unsafe-credential-storage
```

The flag is saved in config — subsequent commands don't need it again. `acr logout` clears all stored credentials.

## Role-Based Access Control (RBAC)

The CLI can manage role mappings directly when RBAC is enabled on the registry:

```bash
acr role create alice DEVELOPER --name "Alice Smith"
acr role update alice --role ADMIN
acr role delete alice
```

Roles are `ADMIN` (full access), `DEVELOPER` (create and modify), and `READ_ONLY` (view only).

# GitOps Management

If your registry runs with [GitOps storage](https://www.apicur.io/blog/2026/06/19/registry-gitops), the CLI provides commands to manage the synchronization lifecycle — useful in CI pipelines and operations:

```bash
acr gitops status                                       # sync state, timestamps, errors
acr gitops sync --wait --timeout 300                    # trigger sync and wait for completion
acr gitops validate --repo primary --ref refs/heads/proposed-schemas  # dry-run validation
```

The `validate` command is what powers **PR validation** — a CI check can validate a pull request's schemas against the registry's rules without touching live data. If validation fails, the PR is blocked. All three commands support `--output-type json`.

# Tips

**Verbose mode** shows raw HTTP requests and responses with credentials automatically redacted — useful for debugging auth or unexpected errors:

```bash
acr --verbose artifact get order-schema -g payments
```

**Export and import** for backup or migration:

```bash
acr admin export -f registry-backup.zip
acr admin import -f registry-backup.zip
```

**MCP import** (experimental) imports tools from an MCP server as registry artifacts:

```bash
acr mcp import my-mcp-server --url https://mcp.example.com/mcp
```

**Exit codes** are designed for scripting: `0` success, `1` application error, `2` input validation error, `3` registry server error.

# What's Next

The CLI is in **dev-preview** — fully functional, but its interface may change as we stabilize it. We're actively developing features as part of the [CLI epic](https://github.com/Apicurio/apicurio-registry/issues/7162).

If you run into issues or have feature requests, open an issue on [GitHub](https://github.com/Apicurio/apicurio-registry/issues).

# Try It Out

```bash
docker run -d -p 8080:8080 quay.io/apicurio/apicurio-registry:latest
```

Download the CLI from [GitHub Releases](https://github.com/Apicurio/apicurio-registry/releases) and check out the [CLI README](https://github.com/Apicurio/apicurio-registry/blob/main/cli/README.md) for the full command reference.
