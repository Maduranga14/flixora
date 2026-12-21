import {
  type AdminContext,
  type AuditLogClient,
  buildCorsHeaders,
  isPrivateOrReservedIp,
  isValidProviderId,
  readJsonWithLimit,
  recordAdminAudit,
  safeFetchWithRedirectCheck,
  validateSafeHttpsUrlWithDns,
} from "./admin_guard.ts";
import { handleAdminProviderSecret } from "../admin-provider-secret/index.ts";
import { handleAdminTestProvider } from "../admin-test-provider/index.ts";

function assertEquals(actual: unknown, expected: unknown, msg?: string) {
  const a = JSON.stringify(actual);
  const e = JSON.stringify(expected);
  if (a !== e) {
    throw new Error(`${msg ?? "Assertion failed"}: expected ${e}, got ${a}`);
  }
}

Deno.test("isPrivateOrReservedIp blocks private IPv4, IPv6, bracketed, and mapped IPs", () => {
  // IPv4 blocked
  assertEquals(isPrivateOrReservedIp("127.0.0.1"), true);
  assertEquals(isPrivateOrReservedIp("10.0.0.1"), true);
  assertEquals(isPrivateOrReservedIp("172.16.0.1"), true);
  assertEquals(isPrivateOrReservedIp("192.168.1.1"), true);
  assertEquals(isPrivateOrReservedIp("169.254.169.254"), true);
  assertEquals(isPrivateOrReservedIp("100.64.0.1"), true);
  assertEquals(isPrivateOrReservedIp("0177.0.0.1"), true);

  // IPv6 blocked (including bracketed WHATWG URL hostnames)
  assertEquals(isPrivateOrReservedIp("::1"), true);
  assertEquals(isPrivateOrReservedIp("[::1]"), true);
  assertEquals(isPrivateOrReservedIp("0:0:0:0:0:0:0:1"), true);
  assertEquals(isPrivateOrReservedIp("[fe80::1]"), true);
  assertEquals(isPrivateOrReservedIp("[fc00::1]"), true);
  assertEquals(isPrivateOrReservedIp("[ff02::1]"), true);
  assertEquals(isPrivateOrReservedIp("[::ffff:127.0.0.1]"), true);
  assertEquals(isPrivateOrReservedIp("[2001:db8::1]"), true);

  // Public IPs allowed
  assertEquals(isPrivateOrReservedIp("8.8.8.8"), false);
  assertEquals(isPrivateOrReservedIp("93.184.216.34"), false);
  assertEquals(isPrivateOrReservedIp("2606:4700:4700::1111"), false);
});

Deno.test("validateSafeHttpsUrlWithDns enforces HTTPS, blocks IPv6 SSRF, and checks DNS IPs", async () => {
  const publicDns = async () => ["93.184.216.34"];
  const privateDns = async () => ["10.0.0.5"];
  const emptyDns = async () => [] as string[];

  assertEquals((await validateSafeHttpsUrlWithDns("http://example.com", publicDns)).ok, false);
  assertEquals((await validateSafeHttpsUrlWithDns("https://user:pass@example.com", publicDns)).ok, false);
  assertEquals((await validateSafeHttpsUrlWithDns("https://[::1]/", publicDns)).ok, false);
  assertEquals((await validateSafeHttpsUrlWithDns("https://[fe80::1]/", publicDns)).ok, false);
  assertEquals((await validateSafeHttpsUrlWithDns("https://[::ffff:127.0.0.1]/", publicDns)).ok, false);
  assertEquals((await validateSafeHttpsUrlWithDns("https://example.com./", publicDns)).ok, false);
  assertEquals((await validateSafeHttpsUrlWithDns("https://localhost/", publicDns)).ok, false);
  assertEquals((await validateSafeHttpsUrlWithDns("https://api.internal/", publicDns)).ok, false);
  assertEquals((await validateSafeHttpsUrlWithDns("https://example.com", privateDns)).ok, false);
  assertEquals((await validateSafeHttpsUrlWithDns("https://example.com", emptyDns)).ok, false);

  const okRes = await validateSafeHttpsUrlWithDns("https://example.com/embed/movie/550", publicDns);
  assertEquals(okRes.ok, true);
  if (okRes.ok) {
    assertEquals(okRes.pinnedIp, "93.184.216.34");
    assertEquals(okRes.family, 4);
  }

  // Mixed public + private DNS answer must be rejected.
  const mixedDns = async () => ["93.184.216.34", "127.0.0.1"];
  assertEquals((await validateSafeHttpsUrlWithDns("https://example.com", mixedDns)).ok, false);
});

Deno.test("safeFetchWithRedirectCheck pins resolved IP, blocks SSRF redirects, and maps limits", async () => {
  const publicDns = async () => ["93.184.216.34"];

  // Redirect to cloud metadata IP must be blocked before probing target.
  let probedUrls: string[] = [];
  const ssrfRedirectRes = await safeFetchWithRedirectCheck("https://example.com/start", {
    resolveDns: publicDns,
    probeFn: async (req) => {
      probedUrls.push(`${req.url.toString()}@${req.pinnedIp}`);
      return { status: 302, location: "https://169.254.169.254/latest/meta-data/" };
    },
  });
  assertEquals(ssrfRedirectRes.ok, false);
  assertEquals(probedUrls, ["https://example.com/start@93.184.216.34"]);

  // Redirect loop (> 3 hops) must stop safely.
  const loopRes = await safeFetchWithRedirectCheck("https://example.com/loop", {
    resolveDns: publicDns,
    probeFn: async () => ({ status: 302, location: "https://example.com/loop" }),
  });
  assertEquals(loopRes.ok, false);

  // Timeout & response size limits map safely without leaking internals.
  const timeoutRes = await safeFetchWithRedirectCheck("https://example.com/slow", {
    resolveDns: publicDns,
    probeFn: async () => {
      throw new Error("TIMEOUT");
    },
  });
  assertEquals(timeoutRes, { ok: false, reason: "Request timed out." });

  const tooBigRes = await safeFetchWithRedirectCheck("https://example.com/big", {
    resolveDns: publicDns,
    probeFn: async () => {
      throw new Error("RESPONSE_TOO_LARGE");
    },
  });
  assertEquals(tooBigRes, { ok: false, reason: "Response body exceeded size limit." });
});

Deno.test("readJsonWithLimit enforces byte size limit and JSON object validation", async () => {
  const smallReq = new Request("https://fn.local", {
    method: "POST",
    body: JSON.stringify({ provider_id: "demo" }),
  });
  const ok = await readJsonWithLimit(smallReq, 1024);
  assertEquals(ok.ok, true);

  const bigReq = new Request("https://fn.local", {
    method: "POST",
    body: JSON.stringify({ data: "x".repeat(200) }),
  });
  const tooBig = await readJsonWithLimit(bigReq, 50);
  assertEquals(tooBig.ok, false);
  if (!tooBig.ok) {
    assertEquals(tooBig.response.status, 413);
  }

  const arrayReq = new Request("https://fn.local", {
    method: "POST",
    body: "[1,2,3]",
  });
  const badShape = await readJsonWithLimit(arrayReq, 1024);
  assertEquals(badShape.ok, false);
  if (!badShape.ok) {
    assertEquals(badShape.response.status, 400);
  }
});

Deno.test("buildCorsHeaders reflects only allowlisted origins and never emits wildcard", () => {
  Deno.env.set("ALLOWED_ADMIN_ORIGINS", "https://admin.flixora.app");
  try {
    const allowedReq = new Request("https://fn.local", {
      headers: { Origin: "https://admin.flixora.app" },
    });
    assertEquals(
      buildCorsHeaders(allowedReq)["Access-Control-Allow-Origin"],
      "https://admin.flixora.app",
    );

    const evilReq = new Request("https://fn.local", {
      headers: { Origin: "https://evil.example" },
    });
    assertEquals(
      buildCorsHeaders(evilReq)["Access-Control-Allow-Origin"],
      undefined,
    );
  } finally {
    Deno.env.delete("ALLOWED_ADMIN_ORIGINS");
  }
});

Deno.test("isValidProviderId validates safe provider identifiers", () => {
  assertEquals(isValidProviderId("vidsrc_mov"), true);
  assertEquals(isValidProviderId("demo-1"), true);
  assertEquals(isValidProviderId("../bad"), false);
  assertEquals(isValidProviderId(""), false);
  assertEquals(isValidProviderId("has space"), false);
});

function createFakeServiceClient(options: {
  rpcError?: { code?: string; message?: string };
  auditError?: unknown;
  throwOnAudit?: boolean;
  providerMissing?: boolean;
  providerQueryError?: { message?: string };
}) {
  const insertedAudits: Record<string, unknown>[] = [];
  const rpcCalls: { fn: string; args: Record<string, unknown> }[] = [];
  const client = {
    from(table: string) {
      if (table === "provider_configs") {
        return {
          select() {
            return {
              eq() {
                return {
                  async maybeSingle() {
                    if (options.providerQueryError) {
                      return { data: null, error: options.providerQueryError };
                    }
                    if (options.providerMissing) {
                      return { data: null, error: null };
                    }
                    return { data: { id: "demo_provider" }, error: null };
                  },
                };
              },
            };
          },
        };
      }
      if (table === "audit_logs") {
        return {
          async insert(row: Record<string, unknown>) {
            if (options.throwOnAudit) {
              throw new Error("internal postgres connection detail");
            }
            if (options.auditError) {
              return { error: options.auditError };
            }
            insertedAudits.push(row);
            return { error: null };
          },
        };
      }
      throw new Error(`Unexpected table: ${table}`);
    },
    async rpc(fn: string, args: Record<string, unknown>) {
      rpcCalls.push({ fn, args });
      if (options.rpcError) {
        return { data: null, error: options.rpcError };
      }
      if (fn === "admin_manage_provider_secret") {
        return {
          data: {
            ok: true,
            provider_id: args.p_provider_id,
            action: args.p_action,
          },
          error: null,
        };
      }
      if (fn === "admin_record_provider_health") {
        return {
          data: {
            provider_id: args.p_provider_id,
            health_status: args.p_health_status,
            http_status: args.p_http_status,
            error: args.p_error,
            checked_at: args.p_checked_at,
          },
          error: null,
        };
      }
      return { data: null, error: { message: `Unexpected rpc: ${fn}` } };
    },
  };
  return { client, insertedAudits, rpcCalls };
}

Deno.test("recordAdminAudit returns ok=true on success and ok=false on error or throw", async () => {
  const okFake = createFakeServiceClient({});
  const okRes = await recordAdminAudit(okFake.client as unknown as AuditLogClient, {
    actorId: "admin-1",
    action: "TEST_ACTION",
    targetTable: "provider_configs",
    targetId: "demo_provider",
  });
  assertEquals(okRes, { ok: true });
  assertEquals(okFake.insertedAudits.length, 1);

  const errFake = createFakeServiceClient({
    auditError: { message: "rls violation details" },
  });
  const errRes = await recordAdminAudit(errFake.client as unknown as AuditLogClient, {
    actorId: "admin-1",
    action: "TEST_ACTION",
    targetTable: "provider_configs",
    targetId: "demo_provider",
  });
  assertEquals(errRes, { ok: false });

  const throwFake = createFakeServiceClient({ throwOnAudit: true });
  const throwRes = await recordAdminAudit(throwFake.client as unknown as AuditLogClient, {
    actorId: "admin-1",
    action: "TEST_ACTION",
    targetTable: "provider_configs",
    targetId: "demo_provider",
  });
  assertEquals(throwRes, { ok: false });
});

Deno.test("handleAdminProviderSecret uses atomic RPC, never returns secrets, and maps errors safely", async () => {
  const okFake = createFakeServiceClient({});
  const okCtx = async (): Promise<AdminContext> => ({
    adminId: "admin-1",
    serviceClient: okFake.client as unknown as AdminContext["serviceClient"],
  });

  const upsertOk = await handleAdminProviderSecret(
    new Request("https://fn.local", {
      method: "POST",
      body: JSON.stringify({
        provider_id: "demo_provider",
        action: "upsert",
        credentials: { api_key: "super-secret-value" },
      }),
    }),
    { requireAdminFn: okCtx },
  );
  assertEquals(upsertOk.status, 200);
  const upsertBody = await upsertOk.json();
  assertEquals(upsertBody, { ok: true, provider_id: "demo_provider", action: "upsert" });
  assertEquals(JSON.stringify(upsertBody).includes("super-secret-value"), false);
  assertEquals(okFake.rpcCalls[0].fn, "admin_manage_provider_secret");

  const deleteOk = await handleAdminProviderSecret(
    new Request("https://fn.local", {
      method: "POST",
      body: JSON.stringify({
        provider_id: "demo_provider",
        action: "delete",
      }),
    }),
    { requireAdminFn: okCtx },
  );
  assertEquals(deleteOk.status, 200);
  assertEquals(okFake.rpcCalls[1].fn, "admin_manage_provider_secret");

  // RPC failure (e.g. audit rollback) must return sanitized 500 without leaking DB details.
  const failFake = createFakeServiceClient({
    rpcError: { code: "XX000", message: "secret DB internals" },
  });
  const failCtx = async (): Promise<AdminContext> => ({
    adminId: "admin-1",
    serviceClient: failFake.client as unknown as AdminContext["serviceClient"],
  });

  const upsertFail = await handleAdminProviderSecret(
    new Request("https://fn.local", {
      method: "POST",
      body: JSON.stringify({
        provider_id: "demo_provider",
        action: "upsert",
        credentials: { api_key: "super-secret-value" },
      }),
    }),
    { requireAdminFn: failCtx },
  );
  assertEquals(upsertFail.status, 500);
  const upsertFailBody = await upsertFail.json();
  assertEquals(upsertFailBody.error, "Failed to persist provider secret operation.");
  assertEquals(JSON.stringify(upsertFailBody).includes("secret DB internals"), false);
});

Deno.test("handleAdminTestProvider probes outside DB transaction, calls atomic RPC, and maps errors safely", async () => {
  const publicDns = async () => ["93.184.216.34"];
  const okFake = createFakeServiceClient({});
  const okCtx = async (): Promise<AdminContext> => ({
    adminId: "admin-1",
    serviceClient: okFake.client as unknown as AdminContext["serviceClient"],
  });

  const healthyRes = await handleAdminTestProvider(
    new Request("https://fn.local", {
      method: "POST",
      body: JSON.stringify({
        provider_id: "demo_provider",
        test_url: "https://example.com/health",
      }),
    }),
    {
      requireAdminFn: okCtx,
      resolveDns: publicDns,
      probeFn: async () => ({ status: 200 }),
    },
  );
  assertEquals(healthyRes.status, 200);
  assertEquals(okFake.rpcCalls[0].fn, "admin_record_provider_health");
  assertEquals(okFake.rpcCalls[0].args.p_health_status, "healthy");

  const failedProbeRes = await handleAdminTestProvider(
    new Request("https://fn.local", {
      method: "POST",
      body: JSON.stringify({
        provider_id: "demo_provider",
        test_url: "https://example.com/slow",
      }),
    }),
    {
      requireAdminFn: okCtx,
      resolveDns: publicDns,
      probeFn: async () => {
        throw new Error("TIMEOUT");
      },
    },
  );
  assertEquals(failedProbeRes.status, 200);
  assertEquals(okFake.rpcCalls[1].fn, "admin_record_provider_health");
  assertEquals(okFake.rpcCalls[1].args.p_health_status, "unavailable");
  assertEquals(okFake.rpcCalls[1].args.p_error, "Request timed out.");

  // RPC failure (e.g. audit rollback) must return sanitized 500 instead of 200.
  const failFake = createFakeServiceClient({
    rpcError: { code: "XX000", message: "secret DB internals" },
  });
  const failCtx = async (): Promise<AdminContext> => ({
    adminId: "admin-1",
    serviceClient: failFake.client as unknown as AdminContext["serviceClient"],
  });
  const auditFailRes = await handleAdminTestProvider(
    new Request("https://fn.local", {
      method: "POST",
      body: JSON.stringify({
        provider_id: "demo_provider",
        test_url: "https://example.com/health",
      }),
    }),
    {
      requireAdminFn: failCtx,
      resolveDns: publicDns,
      probeFn: async () => ({ status: 200 }),
    },
  );
  assertEquals(auditFailRes.status, 500);
  const auditFailBody = await auditFailRes.json();
  assertEquals(auditFailBody.error, "Failed to persist provider health check.");
  assertEquals(JSON.stringify(auditFailBody).includes("secret DB internals"), false);
});

Deno.test("handleAdminTestProvider distinguishes provider found (via userClient), missing (404), and query error (500)", async () => {
  const publicDns = async () => ["93.184.216.34"];

  // Provider found via userClient while serviceClient would fail lookup
  const userLookupFake = createFakeServiceClient({});
  const serviceRpcOnlyFake = createFakeServiceClient({
    providerQueryError: { message: "permission denied for table provider_configs" },
  });
  const foundRes = await handleAdminTestProvider(
    new Request("https://fn.local", {
      method: "POST",
      body: JSON.stringify({
        provider_id: "demo_provider",
        test_url: "https://example.com/health",
      }),
    }),
    {
      requireAdminFn: async (): Promise<AdminContext> => ({
        adminId: "admin-1",
        userClient: userLookupFake.client as unknown as AdminContext["userClient"],
        serviceClient: serviceRpcOnlyFake.client as unknown as AdminContext["serviceClient"],
      }),
      resolveDns: publicDns,
      probeFn: async () => ({ status: 200 }),
    },
  );
  assertEquals(foundRes.status, 200);
  assertEquals(serviceRpcOnlyFake.rpcCalls.length, 1);

  // Provider genuinely missing -> 404
  const missingFake = createFakeServiceClient({ providerMissing: true });
  const missingRes = await handleAdminTestProvider(
    new Request("https://fn.local", {
      method: "POST",
      body: JSON.stringify({
        provider_id: "missing_provider",
        test_url: "https://example.com/health",
      }),
    }),
    {
      requireAdminFn: async (): Promise<AdminContext> => ({
        adminId: "admin-1",
        userClient: missingFake.client as unknown as AdminContext["userClient"],
        serviceClient: missingFake.client as unknown as AdminContext["serviceClient"],
      }),
      resolveDns: publicDns,
      probeFn: async () => ({ status: 200 }),
    },
  );
  assertEquals(missingRes.status, 404);
  const missingBody = await missingRes.json();
  assertEquals(missingBody.error, "Provider configuration not found.");

  // Provider query error -> sanitized 500 without leaking DB details
  const queryErrFake = createFakeServiceClient({
    providerQueryError: { message: "internal relation error details" },
  });
  const queryErrRes = await handleAdminTestProvider(
    new Request("https://fn.local", {
      method: "POST",
      body: JSON.stringify({
        provider_id: "demo_provider",
        test_url: "https://example.com/health",
      }),
    }),
    {
      requireAdminFn: async (): Promise<AdminContext> => ({
        adminId: "admin-1",
        userClient: queryErrFake.client as unknown as AdminContext["userClient"],
        serviceClient: queryErrFake.client as unknown as AdminContext["serviceClient"],
      }),
      resolveDns: publicDns,
      probeFn: async () => ({ status: 200 }),
    },
  );
  assertEquals(queryErrRes.status, 500);
  const queryErrBody = await queryErrRes.json();
  assertEquals(queryErrBody.error, "Failed to verify provider configuration.");
  assertEquals(
    JSON.stringify(queryErrBody).includes("internal relation error details"),
    false,
  );
});
