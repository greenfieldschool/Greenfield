import { NextResponse } from "next/server";
import { getSupabaseServerClient } from "@/lib/supabase/server";
import { fetchAllRows } from "@/lib/fetch-all";
import { GATE_LOG_COLUMNS, gateCsv, type GateLogRow } from "@/lib/learner-gate";

// Download of the learner gate register for a date range (CSV that opens in Excel). Admins only: the route checks,
// and RLS on learner_gate_log returns nothing to anyone else.

export async function GET(request: Request) {
  const supabase = getSupabaseServerClient();
  if (!supabase) return new NextResponse("Not available", { status: 503 });
  const {
    data: { user }
  } = await supabase.auth.getUser();
  if (!user) return new NextResponse("Please sign in", { status: 401 });
  const { data: isAdmin } = await supabase.rpc("is_admin");
  if (isAdmin !== true) return new NextResponse("Only admins can download the gate register", { status: 403 });

  const url = new URL(request.url);
  const ok = (v: string | null) => (v && /^\d{4}-\d{2}-\d{2}$/.test(v) ? v : null);
  const from = ok(url.searchParams.get("from"));
  const to = ok(url.searchParams.get("to"));
  if (!from || !to || to < from) return new NextResponse("Choose a date range", { status: 400 });

  const rows = await fetchAllRows<GateLogRow>(() =>
    supabase.from("learner_gate_log").select(GATE_LOG_COLUMNS).gte("gate_date", from).lte("gate_date", to).order("gate_date").order("class_name").order("student_name")
  );
  const name = from === to ? `greenfield-gate-register-${from}.csv` : `greenfield-gate-register-${from}-to-${to}.csv`;
  return new NextResponse(gateCsv(rows), {
    headers: {
      "Content-Type": "text/csv; charset=utf-8",
      "Content-Disposition": `attachment; filename="${name}"`,
      "Cache-Control": "no-store"
    }
  });
}
