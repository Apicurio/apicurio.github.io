---
layout: post
title: "Agent sprawl is the new microservice sprawl: where the Apicurio agent registry stands"
date: 2026-12-11 12:00:00
author: carlesarnal
categories: apicurio registry ai agents mcp a2a
---

Ten years ago, teams split their systems into microservices and soon had a new problem: hundreds of services, each with its own API, copied between repositories and changed without warning. Schema registries became part of the answer. They gave every contract a version, a compatibility check and one place to find it.

AI agents are going the same way. Teams now produce agents, MCP servers, skills and prompts at the rate they once produced microservices. The same questions come back: which agents exist? Which version of this MCP server is safe to use? Did the last change break the agents that call it? Who approved a skill that can now run new tools?

In [February]({% post_url 2026-02-05-apicurio-registry-ai-natural-evolution %}) we introduced Agent Cards, prompt templates and model schemas as artifact types in Apicurio Registry. This post is the story since then: what Apicurio Registry does for agents today, what's coming, and the principles behind it.

---

# What the registry is, and what it isn't

Apicurio Registry stores **versioned, governed contracts** for agents and the tools they use, and makes them **discoverable through open standards**.

It does **not** run agents, route their traffic or host their models. Agent frameworks, gateways and coding assistants do that. They read from the registry, the same way a Kafka client reads a schema before it serializes a record.

That split keeps the registry doing what it already does well: versioning, compatibility rules, access control and storage on PostgreSQL, MySQL, SQL Server, Kafka, Git or Kubernetes.

It also means agents don't get a registry of their own. Apicurio Registry already holds OpenAPI and AsyncAPI documents, Avro, Protobuf and JSON schemas, data contracts and your own custom types. Agent artifacts are the newest types in the same registry, under the same rules and the same access control. That matters because they don't live alone: an MCP tool usually wraps an API that is already in your registry, and that API emits events whose schemas are there too.

# Contracts: agents, tools, prompts

Each of these is an artifact type, with validation and compatibility rules:

| Artifact type | What it describes |
|---|---|
| `AGENT_CARD` | An [A2A](https://a2a-protocol.org/) agent: its skills, endpoints and capabilities |
| `MCP_TOOL` | A single [MCP](https://modelcontextprotocol.io/) tool definition |
| `MCP_SERVER` | An MCP server and the tools it exposes |
| `PROMPT_TEMPLATE` | A prompt with typed variables, which the registry can render |
| `MODEL_SCHEMA` | The input and output schema of a model |

**Compatibility rules are where the registry earns its place.** If a new version of an Agent Card removes a skill that other agents call, the registry rejects it, with a message that names the skill. If an MCP tool's input schema changes incompatibly, the registry reports which field broke. A broken contract is caught at publish time, not at three in the morning in production.

The registry can also **generate Agent Cards from OpenAPI documents**, so the APIs you already register become discoverable as agents.

# Discovery through open standards

Agents and tools find what's in the registry through standard endpoints rather than an Apicurio-specific API:

- **A2A discovery** under `/.well-known/`, for agents that look up other agents.
- **The official MCP Registry API** at `/apis/mcp-registry/v0.1/servers`, so MCP clients that already speak that API can use Apicurio Registry as their registry.
- **[Agent Resource Discovery (ARD)](https://agenticresourcediscovery.org/)** at `/.well-known/ard.json`, with search across agents and tools. Our CI runs the official ARD conformance tool on every pull request and every night.
- **The AI Catalog** at `/.well-known/ai-catalog.json`.

Discovery honors the same access rules as the rest of the registry, so a caller only sees the agents and tools it's allowed to see.

# Getting content in

Few teams start from an empty registry. Two features fill it from what already exists:

- **MCP import** reads the tools of a running MCP server and stores them as versioned `MCP_TOOL` and `MCP_SERVER` artifacts. Large imports run in the background.
- **Inventory sync** pulls Agent Cards and MCP servers from external sources such as Kubernetes and Google's agent registry, and keeps them up to date.

# Using it from code and from your editor

**From application code.** [Quarkus LangChain4j](https://github.com/quarkiverse/quarkus-langchain4j) has an Apicurio Registry extension for A2A: an application can find the agents it calls through the registry, and publish its own Agent Card to it. Its sample, `samples/agent-registry-workflow`, shows the whole loop. An orchestrator finds an MCP weather server and two A2A agents through the registry, calls the MCP tool, and passes the result through a summarizing agent and then a translating agent. When someone publishes an incompatible change to the translator's Agent Card, the registry rejects it, and the running workflow keeps going on the version it already uses.

**From your coding assistant.** Apicurio Registry has its [own MCP server]({% post_url 2025-07-08-introducing-mcp-server-for-apicurio-registry-3 %}). Claude Code, OpenCode, Cursor or any MCP client can search agents and tools, run ARD searches and check a schema against its rules before you commit.

# Try it in one command

The quick start starts the registry with the agent features on, the web console and a small demo catalog: an MCP server and its tool, two agents and a prompt template.

```bash
git clone https://github.com/Apicurio/apicurio-registry.git
cd apicurio-registry
docker compose -f distro/docker-compose/ai-agent-registry/docker-compose.yml up -d
```

Then open the web console at `http://localhost:8888` and go to the *Agents* tab, or ask for the ARD catalog:

```bash
curl http://localhost:8080/.well-known/ard.json
```

The quick start is for local evaluation only: nothing is authenticated. Our CI runs its steps whenever a change could affect it.

# What's in which release

The agent features are **experimental** and **off by default**. Turn them on with `apicurio.agents.enabled=true`; each feature can also be switched on or off on its own.

- **Apicurio Registry 3.3** has Agent Cards with A2A discovery, prompt templates, model schemas, MCP tool definitions, the AI Catalog and ARD.
- **Apicurio Registry 3.4** adds the MCP Registry API with the `MCP_SERVER` type, MCP import, inventory sync, Agent Cards generated from OpenAPI, and prompt rendering.

# What's next

The next release, 3.5, is about trust and about developers' own machines:

- **Signed Agent Cards.** The registry verifies an Agent Card's signature when it's published and when it's read, and you can ask for the agents signed by a given key. Discovery tells you an agent exists; a signature tells you who vouches for it.
- **Agent Skills.** A `SKILL` artifact type that follows the [Agent Skills specification](https://agentskills.io/specification). Its compatibility rules treat a version that adds tools to `allowed-tools` as a **permission expansion**, which can be held for review before anyone's agents pick it up.
- **Coding assistants as consumers.** A team publishes a skill or an MCP server once, and each developer's assistant installs the approved version from the registry. We're evaluating [Agent Plugins](https://agent-plugins.org/) as the packaging format for this.
- **Skill discovery** through ARD, the AI Catalog and the registry's MCP tools.

Several of these are being built by contributors from the community.

# Following the standards, not picking winners

Agent infrastructure is young, and new specifications appear every month. Our rule is simple: Apicurio Registry implements the specifications that the [Agentic AI Foundation (AAIF)](https://aaif.io/) accepts. MCP and A2A are AAIF projects, Agent Skills has been accepted, and Agent Plugins has been approved by the AAIF's Technical Committee. Several registry and interchange formats have been proposed to the AAIF and none has been accepted yet; when one is, we'll implement it. Until then, we contribute to the discussion, for example on how to define a breaking change to a skill, in a way that's useful whichever proposal goes ahead.

The same reasoning applies to the registry itself: as a [CNCF project]({% post_url 2026-06-18-apicurio-registry-joins-cncf %}), it's built in the open and governed by its community, not a single vendor.

# Get involved

- Try the quick start and tell us what's missing.
- Follow the work in the [AI agent registry epic](https://github.com/Apicurio/apicurio-registry/issues/6991).
- Pick up an issue labelled `area/AI`, or join the [discussion on how far the registry should go into agent runtime identity](https://github.com/Apicurio/apicurio-registry/discussions/11416).

Agent sprawl is coming either way. Versioned contracts, compatibility checks and standard discovery are how we kept microservices manageable, and they'll do the same for agents.

The bigger picture is one registry for every kind of contract: APIs, events, data and AI, with the same versioning, rules and access control for all of them. Agents are the newest arrivals. You can follow that direction in the [general-purpose contract registry epic](https://github.com/Apicurio/apicurio-registry/issues/11710).
