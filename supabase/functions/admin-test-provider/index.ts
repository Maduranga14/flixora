import {
  type AdminContext,
  isValidProviderId,
  jsonResponse,
  type PinnedProbeRequest,
  type PinnedProbeResponse,
  readJsonWithLimit,
  requireAdmin,
  safeFetchWithRedirectCheck,
} from "../_shared/admin_guard.ts";

const MAX_TEST_BODY_BYTES = 4 * 1024;

export async function handleAdminTestProvider(
  req: Request,
  deps: {
    requireAdminFn?: (req: Request) => Promise<AdminContext | Response>;
    resolveDns?: (host: string, recordType: "A" | "AAAA") => Promise<string[]>;
    probeFn?: (req: PinnedProbeRequest) => Promise<PinnedProbeResponse>;
  } = {},
): Promise<Response> {
  const ctx = await (deps.requireAdminFn ?? requireAdmin)(req);
  if (ctx instanceof Response) return ctx;
  if (req.method !== "POST") {
    return jsonResponse(req, 405, { error: "Method not allowed." });
  }

  const parsed = await readJsonWithLimit(req, MAX_TEST_BODY_BYTES);
  if (!parsed.ok) return parsed.response;

  const providerId =
    typeof parsed.data.provider_id === "string"
      ? parsed.data.provider_id.trim()
      : "";
  const testUrl =
    typeof parsed.data.test_url === "string" ? parsed.data.test_url.trim() : "";

  if (!isValidProviderId(providerId) || !testUrl) {
    return jsonResponse(req, 400, {
      error: "Valid provider_id and test_url are required.",
    });
  }

  // Verify provider_id exists in provider_configs before running network probe.
  const lookupClient = ctx.userClient ?? ctx.serviceClient;
  const { data: providerRow, error: providerErr } = await lookupClient
    .from("provider_configs")
    .select("id")
    .eq("id", providerId)
    .maybeSingle();

  if (providerErr) {
    console.error("provider_configs lookup failed");
    return jsonResponse(req, 500, {
      error: "Failed to verify provider configuration.",
    });
  }
  if (!providerRow) {
    return jsonResponse(req, 404, { error: "Provider configuration not found." });
  }

  // Keep network probing outside the database transaction.
  const probe = await safeFetchWithRedirectCheck(testUrl, {
    resolveDns: deps.resolveDns,
    probeFn: deps.probeFn,
  });
  const nowIso = new Date().toISOString();

  let healthStatus: "healthy" | "degraded" | "unavailable";
  let lastError: string | null = null;
  if (!probe.ok) {
    healthStatus = "unavailable";
    lastError = probe.reason;
  } else if (probe.status >= 200 && probe.status < 400) {
    healthStatus = "healthy";
  } else if (probe.status === 405 || probe.status === 429) {
    healthStatus = "degraded";
    lastError = `HTTP ${probe.status}`;
  } else {
    healthStatus = "unavailable";
    lastError = `HTTP ${probe.status}`;
  }

  const httpStatus = probe.ok ? probe.status : (probe.status ?? null);

  const { error: rpcErr } = await ctx.serviceClient.rpc(
    "admin_record_provider_health",
    {
      p_actor_id: ctx.adminId,
      p_provider_id: providerId,
      p_health_status: healthStatus,
      p_http_status: httpStatus,
      p_error: lastError,
      p_checked_at: nowIso,
    },
  );
  if (rpcErr) {
    const code = (rpcErr as { code?: string }).code ?? "unknown";
    console.error(`admin_record_provider_health failed (code=${code})`);
    if (code === "P0002") {
      return jsonResponse(req, 404, { error: "Provider configuration not found." });
    }
    if (code === "42501") {
      return jsonResponse(req, 403, { error: "Administrator privileges required." });
    }
    return jsonResponse(req, 500, {
      error: "Failed to persist provider health check.",
    });
  }

  return jsonResponse(req, 200, {
    provider_id: providerId,
    health_status: healthStatus,
    http_status: httpStatus,
    error: lastError,
    checked_at: nowIso,
  });
}

if (import.meta.main) {
  Deno.serve((req: Request) => handleAdminTestProvider(req));
}
