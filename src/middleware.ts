import { createServerClient } from "@supabase/ssr";
import { NextResponse, type NextRequest } from "next/server";
import { areaOf, decideAccess } from "@/lib/route-access";

// First gate for /admin, /portal and /conductor (rules in src/lib/route-access.ts). It also refreshes the
// Supabase session cookie. Pages and RLS still check access themselves.
// Must live in src/ because the app uses a src directory (a root-level middleware.ts is ignored).
//
// Keep this cheap: it runs before every staff and portal request. On 30 Nov 2026 a busy database made the sign-in
// check below take 10-30 seconds and Vercel cut it off (504 MIDDLEWARE_INVOCATION_TIMEOUT), so:
// - the exam page's background calls (saving answers, check-ins, hand-in) skip it: each one already checks the
//   learner in the database, and the route handlers refresh the session cookie themselves;
// - the check gives up after CHECK_LIMIT_MS and shows a plain "busy" page instead of Vercel's error.

const EXAM_BACKGROUND_CALLS = /^\/portal\/exams\/(answer|checkin|submit|lock)\/?$/;
const CHECK_LIMIT_MS = 10000;

function busyPage(request: NextRequest) {
  const again = `${request.nextUrl.pathname}${request.nextUrl.search}`.replace(/"/g, "%22");
  const html = `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>Greenfield School: very busy</title></head>
<body style="font-family:system-ui,sans-serif;margin:0;display:grid;place-items:center;min-height:100vh;background:#f8fafc;color:#0f172a">
<main style="max-width:28rem;padding:2rem;text-align:center">
<h1 style="font-size:1.4rem;margin:0 0 .75rem">The school system is very busy</h1>
<p style="color:#475569;line-height:1.5;margin:0 0 1.5rem">It is taking longer than usual to check your sign-in. Please wait a minute, then try again. Nothing you saved is lost.</p>
<a href="${again}" style="display:inline-block;background:#166534;color:#fff;padding:.7rem 1.4rem;border-radius:.75rem;text-decoration:none;font-weight:600">Try again</a>
</main></body></html>`;
  return new NextResponse(html, {
    status: 503,
    headers: { "content-type": "text/html; charset=utf-8", "retry-after": "60", "cache-control": "no-store" }
  });
}

export async function middleware(request: NextRequest) {
  const pathname = request.nextUrl.pathname;
  if (request.method === "POST" && EXAM_BACKGROUND_CALLS.test(pathname)) return NextResponse.next();
  const area = areaOf(pathname);

  const requestHeaders = new Headers(request.headers);
  requestHeaders.set("x-pathname", pathname);
  const response = NextResponse.next({ request: { headers: requestHeaders } });

  const url = process.env.NEXT_PUBLIC_SUPABASE_URL;
  const anonKey = process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY;
  if (!area || !url || !anonKey) return response;

  const supabase = createServerClient(url, anonKey, {
    cookies: {
      getAll() {
        return request.cookies.getAll();
      },
      setAll(cookiesToSet) {
        cookiesToSet.forEach(({ name, value, options }) => {
          request.cookies.set(name, value);
          response.cookies.set(name, value, options);
        });
      }
    }
  });

  const lookup = async () => {
    const {
      data: { user }
    } = await supabase.auth.getUser();
    let role: string | null = null;
    let isConductorUser = false;
    if (user) {
      const [{ data: profile }, conductor] = await Promise.all([
        supabase.from("profiles").select("role").eq("id", user.id).maybeSingle(),
        area === "conductor"
          ? supabase.from("exam_conductor_user_links").select("user_id").eq("user_id", user.id).maybeSingle()
          : Promise.resolve({ data: null })
      ]);
      role = ((profile as { role?: string } | null)?.role as string | undefined) ?? null;
      isConductorUser = Boolean(conductor.data);
    }
    return { user, role, isConductorUser };
  };

  let timer: ReturnType<typeof setTimeout> | undefined;
  const found = await Promise.race([
    lookup(),
    new Promise<null>((resolve) => {
      timer = setTimeout(() => resolve(null), CHECK_LIMIT_MS);
    })
  ]);
  clearTimeout(timer);
  // Too slow: say so plainly rather than guess who this is (access is never granted without the check).
  if (!found) return busyPage(request);
  const { user, role, isConductorUser } = found;

  const decision = decideAccess(pathname, Boolean(user), role, isConductorUser);

  // A temporary password from the school lasts until the end of term (20261119c). After that, a parent or pupil still
  // using it must choose their own before going anywhere else in the portal.
  if (decision.action === "allow" && area === "portal" && user && (role === "parent" || role === "student")) {
    const meta = (user.user_metadata ?? {}) as { must_change_password?: boolean; temp_password_expires_at?: string | null };
    const expires = meta.temp_password_expires_at ? Date.parse(meta.temp_password_expires_at) : NaN;
    if (meta.must_change_password && Number.isFinite(expires) && expires <= Date.now() && !pathname.startsWith("/portal/change-password") && !pathname.startsWith("/portal/logout")) {
      const to = NextResponse.redirect(new URL("/portal/change-password?expired=1", request.url));
      response.cookies.getAll().forEach((cookie) => to.cookies.set(cookie));
      return to;
    }
  }
  if (decision.action === "allow") return response;

  // Keep any refreshed session cookies on the redirect.
  const redirect = NextResponse.redirect(new URL(decision.to, request.url));
  response.cookies.getAll().forEach((cookie) => redirect.cookies.set(cookie));
  return redirect;
}

export const config = {
  matcher: ["/admin", "/admin/:path*", "/portal", "/portal/:path*", "/conductor", "/conductor/:path*"]
};
