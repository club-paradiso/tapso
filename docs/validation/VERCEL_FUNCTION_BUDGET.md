# Vercel API function budget

Vercel Preview rejected TAPSO's 22 API entry points with `exceeded_serverless_functions_per_deployment` for the Hobby plan. The production deployment was still serving during the investigation.

The `services/api/api/v1/[publicRoute].ts` function hosts the public endpoints listed in its allowlist. Its route-specific runtime keeps the existing request, cache and rate-limit policy per endpoint. Health, places, session mutations and operator functions retain their dedicated adapters. Static rewrites continue to target the same paths, and the shared router supplies JSON response semantics. An API test enforces the 12-function budget.

Before production integration, confirm the API Preview is READY, then check catalog, timetable, health, an unknown route and a safe POST validation edge. Where Preview credentials exist, verify the session policy and operator auth with the established smoke protocol. If a production deployment regresses, restore the prior ready deployment using the deployment rollback procedure. Keep the prior ready deployment available since a Git revert can reintroduce the function-count failure.
