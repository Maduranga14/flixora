import {
  type AdminContext,
  isValidProviderId,
  jsonResponse,
  readJsonWithLimit,
  requireAdmin,
} from "../_shared/admin_guard.ts";

const MAX_SECRET_BODY_BYTES = 16 * 1024;

export async function handleAdminProviderSecret(
  req: Request,
  deps: {
    requireAdminFn?: (req: Request) => Promise<AdminContext | Response>;
  } = {},
): Promise<Response> {
  const ctx = await (deps.requireAdminFn ?? requireAdmin)(req);
  if (ctx instanceof Response) return ctx;
  if (req.method !== "POST") {
    return jsonResponse(req, 405, { error: "Method not allowed." });
  }

  const parsed = await readJsonWithLimit(req, MAX_SECRET_BODY_BYTES);
  if (!parsed.ok) return parsed.response;

  const providerId =
    typeof parsed.data.provider_id === "string"
      ? parsed.data.provider_id.trim()
      : "";
  const action = parsed.data.action;

  if (!isValidProviderId(providerId)) {
    return jsonResponse(req, 400, {
      error: "Invalid provider_id format.",
    });
  }
  if (action !== "upsert" && action !== "delete") {
    return jsonResponse(req, 400, {
      error: "action must be 'upsert' or 'delete'.",
    });
  }

  const credentials = parsed.data.credentials;
  if (action === "upsert") {
    if (
      !credentials ||
      typeof credentials !== "object" ||
      Array.isArray(credentials) ||
      Object.keys(credentials as Record<string, unknown>).length === 0
    ) {
      return jsonResponse(req, 400, {
        error: "Non-empty credentials object is required.",
      });
    }
  }

  const { data, error } = await ctx.serviceClient.rpc(
    "admin_manage_provider_secret",
    {
      p_actor_id: ctx.adminId,
      p_provider_id: providerId,
      p_action: action,
      p_credentials: action === "upsert" ? credentials : null,
    },
  );

  if (error) {
    const code = (error as { code?: string }).code ?? "unknown";
    console.error(`admin_manage_provider_secret failed (code=${code})`);
    if (code === "P0002") {
      return jsonResponse(req, 404, { error: "Provider configuration not found." });
    }
    if (code === "42501") {
      return jsonResponse(req, 403, { error: "Administrator privileges required." });
    }
    if (code === "22023") {
      return jsonResponse(req, 400, { error: "Invalid secret management request." });
    }
    return jsonResponse(req, 500, {
      error: "Failed to persist provider secret operation.",
    });
  }

  const result = (data && typeof data === "object" ? data : {}) as Record<
    string,
    unknown
  >;
  return jsonResponse(req, 200, {
    ok: result.ok ?? true,
    provider_id: result.provider_id ?? providerId,
    action: result.action ?? action,
  });
}

if (import.meta.main) {
  Deno.serve((req: Request) => handleAdminProviderSecret(req));
}
