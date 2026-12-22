import { createClient } from "npm:@supabase/supabase-js@2";

const allowedOrigins = new Set([
  "https://thebee1.github.io",
  "http://localhost:3000",
  "http://127.0.0.1:3000",
]);

function jsonResponse(body: Record<string, unknown>, status: number, origin: string) {
  const headers: Record<string, string> = {
    "Content-Type": "application/json",
    "Vary": "Origin",
  };
  if (allowedOrigins.has(origin)) {
    headers["Access-Control-Allow-Origin"] = origin;
    headers["Access-Control-Allow-Headers"] = "authorization, x-client-info, apikey, content-type";
    headers["Access-Control-Allow-Methods"] = "POST, OPTIONS";
  }
  return new Response(JSON.stringify(body), { status, headers });
}

function createTemporaryPassword() {
  const bytes = crypto.getRandomValues(new Uint8Array(20));
  return Array.from(bytes, (byte) => byte.toString(16).padStart(2, "0")).join("") + "Aa1!";
}

Deno.serve(async (request) => {
  const origin = request.headers.get("origin") ?? "";
  if (!allowedOrigins.has(origin)) {
    return jsonResponse({ error: "Origin not allowed." }, 403, origin);
  }
  if (request.method === "OPTIONS") {
    return new Response("ok", { headers: {
      "Access-Control-Allow-Origin": origin,
      "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
      "Access-Control-Allow-Methods": "POST, OPTIONS",
      "Vary": "Origin",
    } });
  }
  if (request.method !== "POST") {
    return jsonResponse({ error: "Method not allowed." }, 405, origin);
  }

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  let secretKeys: Record<string, string> = {};
  try {
    secretKeys = JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS") ?? "{}");
  } catch (error) {
    console.error("Unable to parse injected Supabase secret keys:", error);
    return jsonResponse({ error: "Server key configuration is invalid." }, 500, origin);
  }
  const serviceRoleKey = secretKeys.default ?? Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!supabaseUrl || !serviceRoleKey) {
    console.error("Required Supabase Edge Function environment variables are missing.");
    return jsonResponse({ error: "Server configuration is incomplete." }, 500, origin);
  }

  const authorization = request.headers.get("authorization") ?? "";
  const tokenMatch = authorization.match(/^Bearer\s+(.+)$/i);
  if (!tokenMatch) {
    return jsonResponse({ error: "Sign in is required." }, 401, origin);
  }

  const adminClient = createClient(supabaseUrl, serviceRoleKey, {
    auth: { autoRefreshToken: false, persistSession: false },
  });
  const { data: userData, error: userError } = await adminClient.auth.getUser(tokenMatch[1]);
  if (userError || !userData.user) {
    return jsonResponse({ error: "The login session is invalid or expired." }, 401, origin);
  }

  let body: Record<string, unknown>;
  try {
    const parsed: unknown = await request.json();
    if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
      return jsonResponse({ error: "Invalid request body." }, 400, origin);
    }
    body = parsed as Record<string, unknown>;
  } catch {
    return jsonResponse({ error: "Invalid JSON request body." }, 400, origin);
  }

  if (body.action === "setup-status") {
    const initialAdminEmail = Deno.env.get("ERP_INITIAL_ADMIN_EMAIL")?.trim().toLowerCase();
    const setupCode = Deno.env.get("ERP_INITIAL_ADMIN_SETUP_CODE");
    if (!initialAdminEmail || !setupCode || setupCode.length < 32) {
      console.error("Initial admin setup secrets are missing or incomplete.");
      return jsonResponse({ error: "Initial admin setup is not configured securely on the server." }, 500, origin);
    }
    const { count, error } = await adminClient
      .from("erp_workspaces")
      .select("id", { count: "exact", head: true });
    if (error) {
      console.error("Unable to check initial company setup:", error.message);
      return jsonResponse({ error: "Could not check the company setup status." }, 500, origin);
    }
    return jsonResponse({
      canCreateCompany: count === 0 && userData.user.email?.toLowerCase() === initialAdminEmail,
    }, 200, origin);
  }

  if (body.action === "create-company") {
    const initialAdminEmail = Deno.env.get("ERP_INITIAL_ADMIN_EMAIL")?.trim().toLowerCase();
    const setupCode = Deno.env.get("ERP_INITIAL_ADMIN_SETUP_CODE");
    if (!initialAdminEmail) {
      console.error("ERP_INITIAL_ADMIN_EMAIL is not configured.");
      return jsonResponse({ error: "The initial admin email is not configured on the server." }, 500, origin);
    }
    if (!setupCode || setupCode.length < 32) {
      console.error("ERP_INITIAL_ADMIN_SETUP_CODE is missing or shorter than 32 characters.");
      return jsonResponse({ error: "The initial admin setup code is not configured securely on the server." }, 500, origin);
    }
    if (userData.user.email?.toLowerCase() !== initialAdminEmail) {
      return jsonResponse({ error: "This account is not authorized to initialize the company." }, 403, origin);
    }
    if (typeof body.setupCode !== "string" || body.setupCode !== setupCode) {
      return jsonResponse({ error: "The initial setup code is incorrect." }, 403, origin);
    }
    const name = typeof body.name === "string" ? body.name.trim() : "";
    const companyEmail = typeof body.companyEmail === "string" ? body.companyEmail.trim().toLowerCase() : "";
    if (name.length < 1 || name.length > 120 || companyEmail.length > 320 || !/^[^\s@]+@[^\s@]+$/.test(companyEmail)) {
      return jsonResponse({ error: "Company name or contact email is invalid." }, 400, origin);
    }

    const { data: existingMembership, error: existingMembershipError } = await adminClient
      .from("erp_memberships")
      .select("user_id")
      .eq("user_id", userData.user.id)
      .maybeSingle();
    if (existingMembershipError) {
      console.error("Unable to check initial admin membership:", existingMembershipError.message);
      return jsonResponse({ error: "Could not check the initial admin account." }, 500, origin);
    }
    if (existingMembership) {
      return jsonResponse({ error: "This account already belongs to a company." }, 409, origin);
    }

    const { count, error: workspaceCheckError } = await adminClient
      .from("erp_workspaces")
      .select("id", { count: "exact", head: true });
    if (workspaceCheckError) {
      console.error("Unable to check existing company:", workspaceCheckError.message);
      return jsonResponse({ error: "Could not check whether the company already exists." }, 500, origin);
    }
    if (count !== 0) {
      return jsonResponse({ error: "The company is already configured." }, 409, origin);
    }

    const { data: workspace, error: workspaceError } = await adminClient
      .from("erp_workspaces")
      .insert({ name, company_email: companyEmail, created_by: userData.user.id })
      .select("id")
      .single();
    if (workspaceError || !workspace) {
      console.error("Unable to create initial company:", workspaceError?.message ?? "No workspace returned.");
      return jsonResponse({
        error: workspaceError?.code === "23505"
          ? "The company is already configured."
          : workspaceError?.message ?? "The company was not created.",
      }, workspaceError?.code === "23505" ? 409 : 500, origin);
    }

    const { error: membershipInsertError } = await adminClient.from("erp_memberships").insert({
      user_id: userData.user.id,
      workspace_id: workspace.id,
      email: initialAdminEmail,
      role: "admin",
    });
    if (membershipInsertError) {
      const { error: rollbackError } = await adminClient.from("erp_workspaces").delete().eq("id", workspace.id);
      console.error("Unable to create initial admin membership:", membershipInsertError.message);
      if (rollbackError) console.error("Unable to roll back initial company:", rollbackError.message);
      return jsonResponse({
        error: rollbackError
          ? "The company was created but the admin account could not be assigned or rolled back. Contact the Supabase administrator."
          : "The admin account could not be assigned; the incomplete company was removed.",
      }, 500, origin);
    }
    return jsonResponse({ workspaceId: workspace.id }, 201, origin);
  }

  const { data: adminMembership, error: membershipError } = await adminClient
    .from("erp_memberships")
    .select("workspace_id, role")
    .eq("user_id", userData.user.id)
    .maybeSingle();
  if (membershipError) {
    console.error("Unable to verify member-management permissions:", membershipError.message);
    return jsonResponse({ error: "Could not verify company permissions." }, 500, origin);
  }
  if (!adminMembership || adminMembership.role !== "admin") {
    return jsonResponse({ error: "Only the company admin can manage accounts." }, 403, origin);
  }

  if (body.action === "create") {
    const email = typeof body.email === "string" ? body.email.trim().toLowerCase() : "";
    if (email.length > 320 || !/^[^\s@]+@[^\s@]+$/.test(email)) {
      return jsonResponse({ error: "Enter a valid member email." }, 400, origin);
    }

    const { data: existingMembership, error: existingError } = await adminClient
      .from("erp_memberships")
      .select("user_id")
      .eq("email", email)
      .maybeSingle();
    if (existingError) {
      console.error("Unable to check existing member account:", existingError.message);
      return jsonResponse({ error: "Could not check whether this email is already assigned." }, 500, origin);
    }
    if (existingMembership) {
      return jsonResponse({ error: "This email already belongs to a company member." }, 409, origin);
    }

    const temporaryPassword = createTemporaryPassword();
    const { data: createdUser, error: createError } = await adminClient.auth.admin.createUser({
      email,
      password: temporaryPassword,
      email_confirm: true,
    });
    if (createError || !createdUser.user) {
      console.error("Unable to create member Auth account:", createError?.message ?? "No user returned.");
      return jsonResponse({
        error: createError?.message ?? "Supabase did not return the created account.",
      }, 409, origin);
    }

    const { error: insertError } = await adminClient.from("erp_memberships").insert({
      user_id: createdUser.user.id,
      workspace_id: adminMembership.workspace_id,
      email,
      role: "member",
    });
    if (insertError) {
      const { error: rollbackError } = await adminClient.auth.admin.deleteUser(createdUser.user.id);
      console.error("Unable to assign member to company:", insertError.message);
      if (rollbackError) console.error("Unable to roll back created Auth user:", rollbackError.message);
      return jsonResponse({
        error: rollbackError
          ? "The account was created but could not be assigned or rolled back. Contact the Supabase administrator."
          : "The account could not be assigned to the company; its temporary Auth account was removed.",
      }, 500, origin);
    }

    return jsonResponse({ email, temporaryPassword }, 201, origin);
  }

  if (body.action === "remove") {
    const memberId = typeof body.memberId === "string" ? body.memberId : "";
    if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(memberId)) {
      return jsonResponse({ error: "Member account ID is invalid." }, 400, origin);
    }

    const { data: member, error: memberError } = await adminClient
      .from("erp_memberships")
      .select("user_id, role")
      .eq("user_id", memberId)
      .eq("workspace_id", adminMembership.workspace_id)
      .maybeSingle();
    if (memberError) {
      console.error("Unable to verify member removal target:", memberError.message);
      return jsonResponse({ error: "Could not verify the selected member." }, 500, origin);
    }
    if (!member || member.role !== "member") {
      return jsonResponse({ error: "The selected member does not belong to this company." }, 404, origin);
    }

    const { error: deleteError } = await adminClient.auth.admin.deleteUser(member.user_id);
    if (deleteError) {
      console.error("Unable to remove member Auth account:", deleteError.message);
      return jsonResponse({ error: "Could not remove the member account." }, 500, origin);
    }
    return jsonResponse({ removed: true }, 200, origin);
  }

  return jsonResponse({ error: "Unknown member-management action." }, 400, origin);
});
