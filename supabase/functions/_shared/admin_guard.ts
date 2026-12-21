import https from "node:https";
import { createClient, type SupabaseClient } from "https://esm.sh/@supabase/supabase-js@2";

export function buildCorsHeaders(req: Request): Record<string, string> {
  const allowedRaw = Deno.env.get("ALLOWED_ADMIN_ORIGINS") ?? "";
  const allowedOrigins = allowedRaw
    .split(",")
    .map((s) => s.trim())
    .filter((s) => s.length > 0);
  const requestOrigin = req.headers.get("Origin")?.trim() ?? "";

  const headers: Record<string, string> = {
    "Access-Control-Allow-Headers":
      "authorization, x-client-info, apikey, content-type",
    "Access-Control-Allow-Methods": "POST, OPTIONS",
    "Vary": "Origin",
  };

  if (requestOrigin && allowedOrigins.includes(requestOrigin)) {
    headers["Access-Control-Allow-Origin"] = requestOrigin;
  }

  return headers;
}

export function jsonResponse(
  req: Request,
  status: number,
  body: Record<string, unknown>,
): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      ...buildCorsHeaders(req),
      "Content-Type": "application/json",
    },
  });
}

export interface AdminContext {
  adminId: string;
  userClient?: SupabaseClient;
  serviceClient: SupabaseClient;
}

export async function requireAdmin(req: Request): Promise<AdminContext | Response> {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: buildCorsHeaders(req) });
  }

  const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY") ?? "";
  const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
  if (!supabaseUrl || !anonKey || !serviceRoleKey) {
    return jsonResponse(req, 500, {
      error: "Server environment is not configured.",
    });
  }

  const authHeader = req.headers.get("Authorization") ?? "";
  if (!authHeader.startsWith("Bearer ")) {
    return jsonResponse(req, 401, { error: "Missing bearer token." });
  }

  const userClient = createClient(supabaseUrl, anonKey, {
    global: { headers: { Authorization: authHeader } },
  });

  const { data: userData, error: userError } = await userClient.auth.getUser();
  if (userError || !userData?.user) {
    return jsonResponse(req, 401, { error: "Invalid or expired session." });
  }

  const { data: roleData, error: roleError } = await userClient.rpc("get_my_role");
  if (roleError || roleData !== "admin") {
    return jsonResponse(req, 403, { error: "Administrator privileges required." });
  }

  const serviceClient = createClient(supabaseUrl, serviceRoleKey);
  return { adminId: userData.user.id, userClient, serviceClient };
}

export async function readJsonWithLimit(
  req: Request,
  maxBytes: number,
): Promise<{ ok: true; data: Record<string, unknown> } | { ok: false; response: Response }> {
  const contentLengthHeader = req.headers.get("Content-Length");
  if (contentLengthHeader) {
    const declared = Number.parseInt(contentLengthHeader, 10);
    if (!Number.isNaN(declared) && declared > maxBytes) {
      return {
        ok: false,
        response: jsonResponse(req, 413, {
          error: `Request body exceeds ${maxBytes} bytes limit.`,
        }),
      };
    }
  }

  let rawText: string;
  try {
    rawText = await req.text();
  } catch {
    return {
      ok: false,
      response: jsonResponse(req, 400, { error: "Unable to read request body." }),
    };
  }

  const byteLength = new TextEncoder().encode(rawText).byteLength;
  if (byteLength > maxBytes) {
    return {
      ok: false,
      response: jsonResponse(req, 413, {
        error: `Request body exceeds ${maxBytes} bytes limit.`,
      }),
    };
  }

  try {
    const parsed = JSON.parse(rawText);
    if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
      return {
        ok: false,
        response: jsonResponse(req, 400, { error: "JSON object body required." }),
      };
    }
    return { ok: true, data: parsed as Record<string, unknown> };
  } catch {
    return {
      ok: false,
      response: jsonResponse(req, 400, { error: "Invalid JSON body." }),
    };
  }
}

export function isValidProviderId(id: string): boolean {
  return /^[a-z0-9][a-z0-9_-]{0,63}$/.test(id);
}

export function isPrivateOrReservedIp(rawIp: string): boolean {
  let lower = rawIp.toLowerCase().trim();
  if (lower.startsWith("[") && lower.endsWith("]")) {
    lower = lower.slice(1, -1);
  }

  if (lower.includes(":")) {
    // Unspecified / loopback (short or expanded)
    if (
      lower === "::" ||
      lower === "::1" ||
      /^0{1,4}(:0{1,4}){7}$/.test(lower) ||
      /^0{1,4}(:0{1,4}){6}:0{0,3}1$/.test(lower)
    ) {
      return true;
    }

    // Link-local (fe80::/10), unique-local (fc00::/7), multicast (ff00::/8),
    // deprecated site-local (fec0::/10), discard (100::/64), docs (2001:db8::/32),
    // IPv4-mapped (::ffff:...) and IPv4-compatible (::a.b.c.d)
    if (
      /^fe[89ab][0-9a-f]:/.test(lower) ||
      /^f[cd][0-9a-f]{2}:/.test(lower) ||
      /^ff[0-9a-f]{2}:/.test(lower) ||
      /^fe[cdef][0-9a-f]:/.test(lower) ||
      /^100::/.test(lower) ||
      /^2001:0?db8:/.test(lower) ||
      lower.startsWith("::ffff:") ||
      /^::\d{1,3}(\.\d{1,3}){3}$/.test(lower)
    ) {
      return true;
    }
    return false;
  }

  const parts = lower.split(".").map((n) => Number.parseInt(n, 10));
  if (
    parts.length !== 4 ||
    !/^\d{1,3}(\.\d{1,3}){3}$/.test(lower) ||
    /(^|\.)0\d+/.test(lower) ||
    parts.some((n) => Number.isNaN(n) || n < 0 || n > 255)
  ) {
    return true;
  }
  const [o1, o2, o3] = parts;
  if (
    o1 === 0 ||
    o1 === 10 ||
    o1 === 127 ||
    (o1 === 100 && o2 >= 64 && o2 <= 127) ||
    (o1 === 169 && o2 === 254) ||
    (o1 === 172 && o2 >= 16 && o2 <= 31) ||
    (o1 === 192 && o2 === 0 && o3 === 0) ||
    (o1 === 192 && o2 === 0 && o3 === 2) ||
    (o1 === 192 && o2 === 168) ||
    (o1 === 198 && (o2 === 18 || o2 === 19)) ||
    (o1 === 198 && o2 === 51 && o3 === 100) ||
    (o1 === 203 && o2 === 0 && o3 === 113) ||
    o1 >= 224
  ) {
    return true;
  }
  return false;
}

export interface AuditLogClient {
  from: (table: string) => {
    insert: (
      row: Record<string, unknown>,
    ) => PromiseLike<{ error: unknown }>;
  };
}

export async function recordAdminAudit(
  serviceClient: AuditLogClient,
  entry: {
    actorId: string;
    action: string;
    targetTable: string;
    targetId: string;
    metadata?: Record<string, unknown>;
  },
): Promise<{ ok: true } | { ok: false }> {
  try {
    const { error } = await serviceClient.from("audit_logs").insert({
      actor_id: entry.actorId,
      action: entry.action,
      target_table: entry.targetTable,
      target_id: entry.targetId,
      metadata: entry.metadata ?? {},
    });
    if (error) {
      console.error(
        `Audit log insert failed (action=${entry.action}, table=${entry.targetTable})`,
      );
      return { ok: false };
    }
    return { ok: true };
  } catch {
    console.error(
      `Audit log insert threw (action=${entry.action}, table=${entry.targetTable})`,
    );
    return { ok: false };
  }
}

export interface PinnedProbeRequest {
  url: URL;
  pinnedIp: string;
  family: 4 | 6;
  timeoutMs: number;
  maxResponseBytes: number;
}

export interface PinnedProbeResponse {
  status: number;
  location?: string;
}

export async function validateSafeHttpsUrlWithDns(
  rawUrl: string,
  resolveDns: (
    host: string,
    recordType: "A" | "AAAA",
  ) => Promise<string[]> = (h, t) => Deno.resolveDns(h, t),
): Promise<
  | { ok: true; url: URL; pinnedIp: string; family: 4 | 6 }
  | { ok: false; reason: string }
> {
  const trimmed = rawUrl.trim();
  if (
    !trimmed ||
    /[\s\x00-\x1F\x7F]/.test(trimmed) ||
    trimmed.includes("\\")
  ) {
    return { ok: false, reason: "Malformed or unsafe URL characters." };
  }

  let parsed: URL;
  try {
    parsed = new URL(trimmed);
  } catch {
    return { ok: false, reason: "Invalid URL syntax." };
  }

  if (parsed.protocol !== "https:") {
    return { ok: false, reason: "Only HTTPS URLs are permitted." };
  }
  if (parsed.username || parsed.password) {
    return { ok: false, reason: "Embedded URL credentials are not permitted." };
  }

  const rawHostname = parsed.hostname.toLowerCase();
  const bareHost =
    rawHostname.startsWith("[") && rawHostname.endsWith("]")
      ? rawHostname.slice(1, -1)
      : rawHostname;

  if (
    !bareHost ||
    bareHost.endsWith(".") ||
    bareHost.includes("..") ||
    bareHost === "localhost" ||
    /\.(localhost|local|internal|arpa|home|lan|corp)$/.test(bareHost)
  ) {
    return { ok: false, reason: "Blocked internal or non-public hostname." };
  }

  // Literal IPv4 / IPv6 check (brackets stripped for IPv6!)
  if (/^\d+(\.\d+)*$/.test(bareHost) || bareHost.includes(":")) {
    if (isPrivateOrReservedIp(bareHost)) {
      return { ok: false, reason: "Blocked private or reserved IP address." };
    }
    return {
      ok: true,
      url: parsed,
      pinnedIp: bareHost,
      family: bareHost.includes(":") ? 6 : 4,
    };
  }

  if (
    bareHost.length > 253 ||
    !bareHost.includes(".") ||
    /(^|\.)0x[0-9a-f]+/i.test(bareHost)
  ) {
    return { ok: false, reason: "Invalid or non-public hostname." };
  }

  // Resolve A and AAAA records and block if ANY resolved IP is private/reserved.
  const ipv4s: string[] = [];
  const ipv6s: string[] = [];
  try {
    ipv4s.push(...(await resolveDns(bareHost, "A")));
  } catch {
    // Ignore missing A records if AAAA exists.
  }
  try {
    ipv6s.push(...(await resolveDns(bareHost, "AAAA")));
  } catch {
    // Ignore missing AAAA records if A exists.
  }

  const resolvedIps = [...ipv4s, ...ipv6s];
  if (resolvedIps.length === 0) {
    return { ok: false, reason: "Hostname failed DNS resolution." };
  }
  if (resolvedIps.some((ip) => isPrivateOrReservedIp(ip))) {
    return {
      ok: false,
      reason: "DNS resolved to a private, loopback, or reserved IP.",
    };
  }

  if (ipv4s.length > 0) {
    return { ok: true, url: parsed, pinnedIp: ipv4s[0], family: 4 };
  }
  return { ok: true, url: parsed, pinnedIp: ipv6s[0], family: 6 };
}

function defaultPinnedHttpsProbe(
  req: PinnedProbeRequest,
): Promise<PinnedProbeResponse> {
  return new Promise((resolve, reject) => {
    const port = req.url.port ? Number.parseInt(req.url.port, 10) : 443;
    let settled = false;
    const finishOk = (res: PinnedProbeResponse) => {
      if (settled) return;
      settled = true;
      resolve(res);
    };
    const finishErr = (err: Error) => {
      if (settled) return;
      settled = true;
      reject(err);
    };

    const clientReq = https.request(
      {
        hostname: req.url.hostname,
        port,
        path: `${req.url.pathname}${req.url.search}`,
        method: "HEAD",
        rejectUnauthorized: true,
        timeout: req.timeoutMs,
        lookup: (_host, opts, cb) => {
          if (opts && typeof opts === "object" && "all" in opts && opts.all) {
            cb(null, [{ address: req.pinnedIp, family: req.family }]);
          } else {
            cb(null, req.pinnedIp, req.family);
          }
        },
      },
      (res) => {
        let receivedBytes = 0;
        res.on("data", (chunk: Uint8Array) => {
          receivedBytes += chunk.byteLength;
          if (receivedBytes > req.maxResponseBytes) {
            res.destroy();
            finishErr(new Error("RESPONSE_TOO_LARGE"));
          }
        });
        res.on("end", () => {
          const locHeader = res.headers.location;
          const location = Array.isArray(locHeader) ? locHeader[0] : locHeader;
          finishOk({
            status: res.statusCode ?? 500,
            location,
          });
        });
        res.on("error", (err) => finishErr(err));
      },
    );

    clientReq.on("timeout", () => {
      clientReq.destroy(new Error("TIMEOUT"));
    });
    clientReq.on("error", (err) => finishErr(err));
    clientReq.end();
  });
}

export async function safeFetchWithRedirectCheck(
  initialUrl: string,
  options: {
    timeoutMs?: number;
    maxResponseBytes?: number;
    resolveDns?: (host: string, recordType: "A" | "AAAA") => Promise<string[]>;
    probeFn?: (req: PinnedProbeRequest) => Promise<PinnedProbeResponse>;
  } = {},
): Promise<
  { ok: true; status: number } | { ok: false; reason: string; status?: number }
> {
  const timeoutMs = options.timeoutMs ?? 8000;
  const maxResponseBytes = options.maxResponseBytes ?? 64 * 1024;
  const probeFn = options.probeFn ?? defaultPinnedHttpsProbe;
  let currentUrl = initialUrl;
  const maxRedirects = 3;

  for (let hop = 0; hop <= maxRedirects; hop++) {
    const validated = await validateSafeHttpsUrlWithDns(
      currentUrl,
      options.resolveDns,
    );
    if (!validated.ok) {
      return { ok: false, reason: validated.reason };
    }

    try {
      const res = await probeFn({
        url: validated.url,
        pinnedIp: validated.pinnedIp,
        family: validated.family,
        timeoutMs,
        maxResponseBytes,
      });

      if (res.status >= 300 && res.status < 400) {
        if (!res.location) {
          return {
            ok: false,
            reason: `Redirect (${res.status}) missing Location header.`,
            status: res.status,
          };
        }
        currentUrl = new URL(res.location, validated.url).toString();
        continue;
      }

      return { ok: true, status: res.status };
    } catch (err) {
      const msg = err instanceof Error ? err.message : "";
      if (msg === "TIMEOUT") {
        return { ok: false, reason: "Request timed out." };
      }
      if (msg === "RESPONSE_TOO_LARGE") {
        return { ok: false, reason: "Response body exceeded size limit." };
      }
      return { ok: false, reason: "Network connection failed." };
    }
  }

  return { ok: false, reason: "Exceeded maximum redirect limit." };
}
