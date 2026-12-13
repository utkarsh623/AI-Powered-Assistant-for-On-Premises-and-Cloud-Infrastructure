# InfraAssist API Reference

Base prefix: `/api/v1`

## Phase 1 Endpoints

### `GET /api/v1/health`
- **Auth:** Public (liveness check)
- **Response (`200 OK`):**
  ```json
  {
    "status": "ok",
    "service": "infraassist-api",
    "timestamp": "2026-12-13T14:30:00.000Z"
  }
  ```

*(Authentication, chat streaming, conversation management, citation lookup, admin document ingestion, and evaluation endpoints will be documented in Phase 3 alongside the OpenAPI specification.)*
