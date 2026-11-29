# Journey session diagnostics

Request telemetry uses resolved route categories, HTTP method, status, latency and a server-generated request ID. The same request ID joins error classifications to the request log. Journey events use a short one-way session reference and push token fingerprints. Request URLs, session query values, body content and exception details are excluded from these events.

Treat session credentials and Live Activity tokens as secrets. Before deploying this change, review who can read runtime logs and drains and document their retention. Vercel's [Runtime Logs](https://vercel.com/docs/logs/runtime) can include the URL path independently of the TAPSO logger. The current routing contract still carries the session credential in the URL. Existing records and platform-level collection require a separate owner review. Do that review using restricted access and report counts and time ranges rather than raw identifiers.

Plan a versioned client/server migration to stable endpoint paths and a credential carried in an authorization header. Add the header-based contract to the server first, verify that infrastructure diagnostics omit the credential, then migrate the native client. Retire the URL contract after supported client adoption is verified. Session credential rotation or bulk invalidation is a separate operational decision because it interrupts active rides.
