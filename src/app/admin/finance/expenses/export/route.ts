import { NextResponse, type NextRequest } from "next/server";
import { getSupabaseServerClient } from "@/lib/supabase/server";
import { formatLagosDate } from "@/lib/lagos-dates";
import { expensesCsv, loadExpenses, readExpenseFilters } from "@/lib/expenses";

// The expenses on screen, as a file Excel opens. Admins only: the middleware keeps others out of /admin/finance and
// the database only returns expenses to admins.
export async function GET(req: NextRequest) {
  const supabase = getSupabaseServerClient();
  if (!supabase) return new NextResponse("The database isn't connected.", { status: 503 });
  const { data: auth } = await supabase.auth.getUser();
  if (!auth.user) return new NextResponse("Please sign in.", { status: 401 });
  const { data: isAdmin } = await supabase.rpc("is_admin");
  if (isAdmin !== true) return new NextResponse("Only admins can download expenses.", { status: 403 });

  const sp = Object.fromEntries(req.nextUrl.searchParams.entries());
  const paid = sp.paid === "bank" || sp.paid === "cash" ? sp.paid : "all";
  const f = readExpenseFilters(sp, paid);

  const [{ rows, error }, { data: cats }, { data: terms }, { data: years }] = await Promise.all([
    loadExpenses(supabase, f),
    supabase.from("expense_categories").select("id, name"),
    supabase.from("academic_terms").select("id, name"),
    supabase.from("academic_years").select("id, name")
  ]);
  if (error) return new NextResponse("The expenses couldn't be read. Try again.", { status: 500 });

  const names = {
    category: new Map(((cats ?? []) as Array<{ id: string; name: string }>).map((c) => [c.id, c.name])),
    term: new Map(((terms ?? []) as Array<{ id: string; name: string }>).map((t) => [t.id, t.name])),
    year: new Map(((years ?? []) as Array<{ id: string; name: string }>).map((y) => [y.id, y.name]))
  };
  const csv = expensesCsv(rows, names, (iso) => formatLagosDate(iso));
  const stamp = new Date(Date.now() + 3600000).toISOString().slice(0, 10);
  const name = `greenfield-${paid === "all" ? "" : `${paid}-`}expenses-${stamp}.csv`;
  return new NextResponse(csv, {
    headers: {
      "content-type": "text/csv; charset=utf-8",
      "content-disposition": `attachment; filename="${name}"`,
      "cache-control": "no-store"
    }
  });
}
