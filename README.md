# InfraAssist

**AI-Powered Assistant for On-Premises and Cloud Infrastructure Setup and Troubleshooting Using Retrieval-Augmented Generation**

> **Academic Context:** M.Tech. (Artificial Intelligence and Data Science) Thesis Project, IIT Patna  
> **Candidate:** Upkar Chaudhary (`PA2503MTH416`) | **Supervisor:** Prashant Singh (Senior Solution Architect, HCL Technologies)

---

## Overview

InfraAssist answers plain-language on-premises and cloud infrastructure setup and troubleshooting questions (Windows Server, Azure, Citrix, networking, and virtualization) by retrieving passages from curated official documentation and streaming cited, step-by-step guidance. It is strictly an advisory system—it never alters infrastructure or executes remediation commands.

## Repository Structure

```text
/app                Flutter client (Web & Android): lib/core, lib/features/*
/server             Node.js 22+ / Express 5 / TypeScript strict API & RAG backend
/supabase           SQL migrations, RLS policies, hybrid search & seed.sql
/eval               Evaluation questions, reproducible runs & exported CSVs
/docs               Architecture, API reference, setup, decisions, references & thesis notes
/.github/workflows  GitHub Actions CI & secret scanning
```

## Current Status

- **Phase 0 (Plan):** Approved
- **Phase 1 (Foundation):** Monorepo layout, environment examples, strict linting/formatting, skeleton tests, CI workflows, and secret scanning.

See [docs/PROGRESS.md](docs/PROGRESS.md) for phase tracking and [docs/setup.md](docs/setup.md) for local verification commands.
