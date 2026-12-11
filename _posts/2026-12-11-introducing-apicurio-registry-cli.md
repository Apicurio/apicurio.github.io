---
layout: post
title: "Introducing the Apicurio Registry CLI"
date: 2026-12-11 12:00:00
author: vandanayadav
categories: registry cli authentication
---

Managing schemas and APIs from a web UI works great for browsing and one-off edits, but when you need to automate workflows, integrate with CI/CD pipelines, or just move fast from the terminal, you need a command-line tool. **Apicurio Registry CLI** (`acr`) brings the full power of Apicurio Registry to your terminal — artifact management, version control, content validation rules, search, authentication, and GitOps management, all from a single native binary.

The CLI is in **dev-preview** — fully functional, but its interface may change as we stabilize it. Everything shown in this post ships in **3.4.0**. Download it from [GitHub Releases](https://github.com/Apicurio/apicurio-registry/releases/tag/3.4.0) and check out the [CLI README](https://github.com/Apicurio/apicurio-registry/blob/main/cli/README.md) for the full command reference.

---

# Getting Started

The CLI ships as a **GraalVM native executable** — no JVM required. Download the ZIP for your platform from [GitHub Releases](https://github.com/Apicurio/apicurio-registry/releases/tag/3.4.0), extract it, and run the installer:

| Platform | Architecture | ZIP Classifier |
|----------|-------------|----------------|
| Linux | x86_64 | `linux-x86_64` |
| macOS | aarch64 (Apple Silicon) | `osx-aarch_64` |
| Windows | x86_64 | `windows-x86_64` |
{: .table}

```bash
unzip apicurio-registry-cli-*.zip
cd apicurio-registry-cli-*
./acr install
```

The installer adds the binary to your `PATH` and sets up **shell completions** for bash (Linux) and zsh (macOS). On Windows, run `.\acr.cmd install` from PowerShell (or `acr.cmd install` from cmd). After installing, open a new terminal and `acr` works as it does on other platforms — Windows finds `acr.cmd` through `PATHEXT`. For **system-wide installation**, `sudo ./acr install --global` installs to `/usr/local` so all users share one binary.

The CLI **checks for new versions** once a day and tells you when one is available. Install it with `acr update`, or postpone with `acr update --postpone`.

# Walkthrough: From Zero to a Governed Schema

Here's what a typical workflow looks like — start a registry, register a schema, add a compatibility rule, evolve the schema, and search for it. This touches groups, artifacts, versions, rules, and search in one flow.

**Start a registry and connect:**

```bash
docker run -d -p 8080:8080 quay.io/apicurio/apicurio-registry:3.4.0

acr context create local http://localhost:8080
acr config set context.auto-update=true
```

Contexts store the registry URL, authentication settings, and optional default group and artifact IDs. You can manage multiple contexts (dev, staging, production) and switch with `acr context use <name>`. With auto-context enabled, the CLI saves the group and artifact IDs from each command, so subsequent commands can omit them.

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

acr artifact create order-schema -f order.avsc --label env=prod
```

The CLI auto-detects the content type from the file extension, and you can pipe from stdin with `-f -`. Labels (`--label env=prod`) and descriptions work on create; use `--set-label` on update commands.

**Lock it down with a compatibility rule, then evolve the schema:**

```bash
acr artifact rule create COMPATIBILITY -c BACKWARD
```

With auto-context, the group (`payments`) and artifact (`order-schema`) are already saved — no `-g` or `-a` needed.

Now create an evolved version. Under `BACKWARD` compatibility, a new schema must be able to read data written with the previous one. Renaming a field or adding one without a default is rejected; removing a field is allowed.

```bash
cat > order-v2.avsc << 'EOF'
{
  "type": "record",
  "name": "Order",
  "namespace": "com.example",
  "fields": [
    {"name": "orderId", "type": "string"},
    {"name": "customerId", "type": "string"},
    {"name": "amount", "type": "double"},
    {"name": "status", "type": {"type": "enum", "name": "Status",
      "symbols": ["PENDING", "CONFIRMED", "SHIPPED"]}},
    {"name": "shippingAddress", "type": ["null", "string"], "default": null}
  ]
}
EOF

acr artifact version create -f order-v2.avsc \
  --name "v2" --description "Added shipping address"
```

The new `shippingAddress` field has a default (`null`), so the registry accepts it. If it had no default, or if a field were renamed, the registry would reject the version.

Rules can be set at three levels — global, group, or artifact — and the most specific one wins. The CLI manages all three: `acr rule` (global), `acr group rule` (group), and `acr artifact rule` (artifact).

**Add a version comment:**

```bash
acr artifact version comment create -v 2 -m "Added optional shippingAddress field for the fulfillment team"
```

# Search and Interactive Mode

**Find what you need:**

```bash
acr search artifact --label env=prod -o json | jq '.artifacts[].artifactId'
acr search version --state DEPRECATED
acr search content -f order.avsc --type AVRO
```

Search supports filtering by name, type, label, state, and content. Commands that produce tabular output support `-o json` for scripting, and many support `--columns` to pick which columns to display.

**Interactive mode:** add `--interactive` to artifact listings or search results and the CLI opens a navigable terminal table instead of static output:

```bash
acr search artifact --label env=prod --interactive
```

Arrow keys move the selection, `Enter` prints the artifact's metadata, `d` deletes with confirmation, `/` filters client-side, and `PgUp`/`PgDn` switch pages. Server-side search filters apply before the table loads, so you can combine both:

```
> order-schema  AVRO  2026-12-11T10:30:15
  payment-event  AVRO  2026-12-11T10:28:42
  invoice-schema  JSON  2026-12-10T14:22:03

[Enter: view, d: delete, /: filter loaded rows, q/Esc: exit]  [PgUp/PgDn: page 1]
```

Interactive mode is experimental. The `d` key requires `apicurio.rest.deletion.artifact.enabled=true` on the registry, which is `false` by default.

# Authentication

Production registries require authentication. The CLI supports **Basic Auth** and **OAuth2 Client Credentials**, with credentials stored in your **OS keychain** (macOS Keychain, Linux Secret Service, or Windows Credential Manager). Where no keychain is available, the `--allow-unsafe-credential-storage` flag stores credentials in an encrypted file in the CLI's home directory — the encryption key sits in `credentials.key` in the same directory, so this protects against leaking that one file, not the directory. Authentication is per-context, so each registry connection can use different credentials.

To follow the commands below with a running setup, see the [authentication example](https://github.com/Apicurio/apicurio-registry/tree/main/examples/authentication) in the registry repository — it starts Keycloak (port 8080) and registries configured for each mechanism (ports 8081 and 8082), with a step-by-step guide that uses the CLI. The commands below use its values.

## Basic Auth

Username and password are sent with **every request** as a Base64-encoded `Authorization` header. The registry validates the credentials either against an OIDC provider like [Keycloak](https://www.keycloak.org/) (via the client credentials exchange, `apicurio.authn.basic-client-credentials.enabled`) or against users configured in the registry itself.

```bash
acr context create basic http://localhost:8082
acr login --username developer
```

```
Logged in to context 'basic' as 'developer'.
```

The CLI prompts for the password interactively, or accepts `--password` for non-interactive use. Simple to set up, ideal for **development and testing**.

## OAuth2 Client Credentials

The CLI sends your client credentials to the identity provider's token endpoint to obtain a short-lived access token. Only the token is sent to the registry, never the credentials. The client credentials grant has no refresh token — the CLI requests a new token on each command invocation, so the client secret goes to the token endpoint on every call, but never to the registry itself. This is the key difference from Basic Auth, where the credentials are sent to the registry on every request.

```bash
acr context create oidc http://localhost:8081

# OIDC discovery (recommended) — discovers the token endpoint automatically
acr login --client-id developer-client --auth-server-url http://localhost:8080/realms/registry

# Or with an explicit token endpoint
acr login --client-id developer-client \
  --token-endpoint http://localhost:8080/realms/registry/protocol/openid-connect/token
```

```
Logged in to context 'oidc' via OAuth2.
```

Recommended for **production and CI/CD** — credentials are never sent to the registry.

## Choosing Between Them

|                      | Basic Auth                               | OAuth2 Client Credentials                  |
|----------------------|------------------------------------------|--------------------------------------------|
| What's sent          | Username + password on every request     | Token (credentials go to IdP, not registry)|
| Credential exposure  | Every request to the registry            | Every command to the token endpoint only   |
| Token lifetime       | N/A — password is long-lived             | Determined by IdP (Keycloak default: 5 min)|
| Best for             | Development, testing                     | Production, CI/CD                          |
{: .table}

## Headless Environments

CI/CD pipelines and containers don't have a keychain. Use the `--allow-unsafe-credential-storage` flag to fall back to encrypted file-based storage:

```bash
acr login --username developer --password developer --allow-unsafe-credential-storage
```

```
Warning: Credentials stored in a file. This is not recommended for production use.
Logged in to context 'basic' as 'developer'.
```

The flag is saved in config — subsequent commands don't need it again. `acr logout` clears the current context's credentials.

## Role-Based Access Control (RBAC)

The CLI can manage role mappings directly when RBAC is enabled on the registry (requires `apicurio.auth.role-source=application`):

```bash
acr role create alice DEVELOPER --name "Alice Smith"
acr role update alice --role ADMIN
acr role delete alice
```

Roles are `ADMIN` (full access), `DEVELOPER` (create and modify), and `READ_ONLY` (view only).

# GitOps Management

If your registry runs with [GitOps storage]({% post_url 2026-06-19-registry-gitops %}), the CLI provides commands to manage the synchronization lifecycle — useful in CI pipelines and operations:

```bash
acr gitops status                                       # sync state, timestamps, errors
acr gitops sync --wait --timeout 300                    # trigger sync and wait for completion
acr gitops validate --repo primary --ref refs/heads/proposed-schemas  # dry-run validation
```

The `validate` command is what powers **PR validation** — a CI check can validate a pull request's schemas against the registry's rules without touching live data. If validation fails, the PR is blocked. See the [apicurio-registry-gitops-example](https://github.com/Apicurio/apicurio-registry-gitops-example) repository for a working setup. The registry must be in GitOps mode with `apicurio.gitops.validate.enabled=true` (the default), and the caller needs admin access. All three commands support `-o json`.

# Troubleshooting

**Verbose mode** shows raw HTTP requests and responses with credentials automatically redacted — useful for debugging auth or unexpected errors:

```bash
acr --verbose artifact get order-schema -g payments
```

**Exit codes** are designed for scripting:

| Code | Meaning |
|------|---------|
| `0` | Success |
| `1` | Application error |
| `2` | Input validation error |
| `3` | Registry server error |
{: .table}

**Configuration:** `acr config` lists all settings, `acr config get <key>` reads one, `acr config set key=value` changes one. Settings are per-context unless they are global (like `context.auto-update`).

**File locations:**

| Location | Contents |
|----------|----------|
| `~/bin/acr` | The CLI binary (user install) |
| `/usr/local/lib/apicurio-registry-cli/` | The CLI binary (global install) |
| `~/.apicurio/apicurio-registry-cli/` | CLI home: `config.json`, and when using file-based storage, `credentials.json` + `credentials.key` |
| `~/.bashrc` or `~/.zshrc` | The `source .../acr_env` line the installer adds (adjustable if you use a different shell config) |
{: .table}

# Tips

**Export and import** for backup or migration:

```bash
acr admin export -f registry-backup.zip
acr admin import -f registry-backup.zip
```

**MCP import** (experimental) imports tools from an MCP server as registry artifacts. Requires `apicurio.mcp-import.enabled=true` on the registry, and the MCP server's host must be allowed:

```bash
acr mcp import my-mcp-server --url https://mcp.example.com/mcp
```

# What's Next

We're actively developing features as part of the [CLI epic](https://github.com/Apicurio/apicurio-registry/issues/7162). If you run into issues or have feature requests, open an issue on [GitHub](https://github.com/Apicurio/apicurio-registry/issues).
