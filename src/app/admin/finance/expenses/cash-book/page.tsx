import Link from "next/link";
import { BookOpen } from "lucide-react";
import { getSupabaseServerClient } from "@/lib/supabase/server";
import UrlToast from "@/components/url-toast";
import PrintButton from "@/components/print-button";
import SubmitButton from "@/components/submit-button";
import { PageHeader } from "@/components/ui/page-header";
import { Card, CardBody, CardHeader } from "@/components/ui/card";
import { Alert } from "@/components/ui/alert";
import { EmptyState } from "@/components/ui/empty-state";
import { LEARN } from "@/lib/learn-guides";
import { fetchAllRows } from "@/lib/fetch-all";
import { formatLagosDate } from "@/lib/lagos-dates";
import { CASH_ENTRY_KINDS, CASH_ENTRY_LABEL, lagosDateOf, runCashBook, type CashLine } from "@/lib/expenses";
import { fmtMoney } from "../../_components/finance-ui";
import { ExpenseTabs } from "../tabs";
import { saveCashEntryAction, voidCashEntryAction } from "../actions";

type Entry = { id: string; entry_date: string; kind: string; amount: number; note: string | null; created_by_name: string | null; created_at: string };
type Pay = { id: string; direction: string; amount: number; currency: string; reference: string | null; paid_at: string };
type Exp = { id: string; amount: number; currency: string; description: string | null; spent_at: string };
type Req = { id: string; request_no: string; kind: string; amount: number; purpose: string; paid_at: string | null; status: string; change_returned: number | null; closed_at: string | null };

const SHOW = 200;

export default async function CashBookPage() {
  const supabase = getSupabaseServerClient();
  if (!supabase) return null;

  let missing = false;
  const read = async <T,>(build: () => { range: (a: number, b: number) => PromiseLike<{ data: T[] | null; error: { message: string } | null }> }) =>
    fetchAllRows<T>(() => ({
      range: async (a: number, b: number) => {
        const res = await build().range(a, b);
        if (res.error) missing = missing || /does not exist|schema cache|finance_cash_entries/i.test(res.error.message);
        return res;
      }
    }));

  const [entries, pays, exps, reqs] = await Promise.all([
    read<Entry>(() =>
      supabase.from("finance_cash_entries").select("id, entry_date, kind, amount, note, created_by_name, created_at").is("voided_at", null).order("entry_date").order("id")
    ),
    read<Pay>(() =>
      supabase.from("finance_payment_transactions").select("id, direction, amount, currency, reference, paid_at").ilike("method", "cash").eq("status", "posted").order("paid_at").order("id")
    ),
    read<Exp>(() =>
      supabase
        .from("finance_expenses")
        .select("id, amount, currency, description, spent_at")
        .eq("paid_from", "cash")
        .is("spending_request_id", null)
        .is("voided_at", null)
        .order("spent_at")
        .order("id")
    ),
    read<Req>(() =>
      supabase
        .from("spending_requests")
        .select("id, request_no, kind, amount, purpose, paid_at, status, change_returned, closed_at")
        .eq("pay_method", "cash")
        .not("paid_at", "is", null)
        .order("paid_at")
        .order("id")
    )
  ]);

  const lines: CashLine[] = [];
  for (const e of entries) {
    const kind = e.kind as CashLine["kind"];
    const sign = CASH_ENTRY_KINDS.find((k) => k.value === e.kind)?.sign ?? 0;
    lines.push({
      date: e.entry_date,
      at: kind === "opening" ? "" : kind === "count" ? "~" : e.created_at,
      kind,
      label: CASH_ENTRY_LABEL[e.kind] ?? e.kind,
      detail: [e.note, e.created_by_name ? `by ${e.created_by_name}` : null].filter(Boolean).join(" · "),
      amount: sign * Number(e.amount),
      stated: kind === "opening" || kind === "count" ? Number(e.amount) : undefined,
      entryId: e.id
    });
  }
  const foreign = { pays: 0, exps: 0 };
  for (const p of pays) {
    if ((p.currency || "NGN").toUpperCase() !== "NGN") {
      foreign.pays++;
      continue;
    }
    const inflow = p.direction !== "outflow";
    lines.push({
      date: lagosDateOf(p.paid_at),
      at: p.paid_at,
      kind: inflow ? "fee" : "refund",
      label: inflow ? "Cash fee payment" : "Cash refund",
      detail: p.reference ?? "",
      amount: (inflow ? 1 : -1) * Number(p.amount),
      href: `/admin/finance/payments/${p.id}`
    });
  }
  for (const x of exps) {
    if ((x.currency || "NGN").toUpperCase() !== "NGN") {
      foreign.exps++;
      continue;
    }
    lines.push({
      date: lagosDateOf(x.spent_at),
      at: x.spent_at,
      kind: "expense",
      label: "Cash expense",
      detail: x.description ?? "",
      amount: -Number(x.amount),
      href: `/admin/finance/expenses/${x.id}`
    });
  }
  for (const r of reqs) {
    if (!r.paid_at) continue;
    lines.push({
      date: lagosDateOf(r.paid_at),
      at: r.paid_at,
      kind: "payout",
      label: r.kind === "advance" ? "Cash advance paid out" : "Spending request paid in cash",
      detail: `${r.request_no} · ${r.purpose}`,
      amount: -Number(r.amount),
      href: `/admin/spending/${r.id}`
    });
    if (r.status === "closed" && r.closed_at && Number(r.change_returned ?? 0) > 0) {
      lines.push({
        date: lagosDateOf(r.closed_at),
        at: r.closed_at,
        kind: "change",
        label: "Change returned",
        detail: r.request_no,
        amount: Number(r.change_returned),
        href: `/admin/spending/${r.id}`
      });
    }
  }

  const book = runCashBook(lines);
  const shown = [...book.rows].reverse();
  const lastCount = [...book.rows].reverse().find((r) => r.kind === "count");
  const today = lagosDateOf(new Date().toISOString());

  return (
    <div className="space-y-6">
      <UrlToast />
      <PageHeader
        learn={LEARN.expenses}
        back={{ href: "/admin/finance", label: "Back to finance" }}
        eyebrow="Finance"
        title="Cash book"
        description="The school's cash box: what came in, what went out and what should be there now. Cash fee payments, cash expenses and spending requests paid in cash are added by themselves; write in only what the other records can't know."
        actions={<PrintButton label="Print" variant="secondary" />}
      />
      <div className="print:hidden">
        <ExpenseTabs active="cash-book" />
      </div>

      {missing ? (
        <Alert tone="warning" title="A database update is needed">
          The cash book needs the update &quot;20261218c_expenses_bank_cash.sql&quot;. Ask the person who looks after the website to run it.
        </Alert>
      ) : null}

      <div className="grid gap-4 sm:grid-cols-3">
        <div className="rounded-2xl border border-slate-200 bg-white p-4 shadow-card">
          <div className="text-sm font-medium text-slate-500">Cash that should be in the box</div>
          <div className="mt-1 text-2xl font-bold tabular-nums text-slate-900">{fmtMoney(book.balance, "NGN")}</div>
          <div className="mt-1 text-xs text-slate-500">{book.opened ? `Counted from the opening balance on ${formatLagosDate(book.opened)}.` : "No opening balance yet: the book starts at zero."}</div>
        </div>
        <div className="rounded-2xl border border-slate-200 bg-white p-4 shadow-card">
          <div className="text-sm font-medium text-slate-500">Last cash count</div>
          {lastCount ? (
            <>
              <div className="mt-1 text-2xl font-bold tabular-nums text-slate-900">{fmtMoney(lastCount.stated ?? 0, "NGN")}</div>
              <div className={`mt-1 text-xs font-semibold ${lastCount.difference ? (lastCount.difference < 0 ? "text-rose-700" : "text-amber-700") : "text-emerald-700"}`}>
                {formatLagosDate(lastCount.date)} ·{" "}
                {lastCount.difference
                  ? lastCount.difference < 0
                    ? `${fmtMoney(-lastCount.difference, "NGN")} short`
                    : `${fmtMoney(lastCount.difference, "NGN")} more than the book`
                  : "matched the book"}
              </div>
            </>
          ) : (
            <div className="mt-1 text-sm text-slate-600">No count yet. Count the box at least once a week and write it in below.</div>
          )}
        </div>
        <div className="rounded-2xl border border-slate-200 bg-white p-4 shadow-card">
          <div className="text-sm font-medium text-slate-500">Lines in the book</div>
          <div className="mt-1 text-2xl font-bold tabular-nums text-slate-900">{book.rows.length}</div>
          <div className="mt-1 text-xs text-slate-500">Naira only.{foreign.pays + foreign.exps ? ` ${foreign.pays + foreign.exps} in other currencies left out.` : ""}</div>
        </div>
      </div>

      {!book.opened ? (
        <Alert tone="info" title="Start the book with an opening balance">
          Count the cash in the box, then add it below as &quot;Opening balance&quot; with today&apos;s date. Everything before that day is already in
          the count, so the book only adds what happens after it.
        </Alert>
      ) : null}

      <Card className="print:hidden">
        <CardHeader title="Write in the cash book" description="For cash the other records can't know about. Each line is kept with your name." />
        <CardBody>
          <form action={saveCashEntryAction} className="grid gap-3 sm:grid-cols-2 lg:grid-cols-[1.4fr_1fr_1fr_2fr_auto] lg:items-end">
            <div>
              <label htmlFor="cb-kind" className="gf-label">
                What happened
              </label>
              <select id="cb-kind" name="kind" required className="gf-select" defaultValue={book.opened ? "withdrawal" : "opening"}>
                {CASH_ENTRY_KINDS.map((k) => (
                  <option key={k.value} value={k.value}>
                    {k.label}
                  </option>
                ))}
              </select>
            </div>
            <div>
              <label htmlFor="cb-date" className="gf-label">
                Date
              </label>
              <input id="cb-date" name="entry_date" type="date" required max={today} defaultValue={today} className="gf-input" />
            </div>
            <div>
              <label htmlFor="cb-amount" className="gf-label">
                Amount (₦)
              </label>
              <input id="cb-amount" name="amount" required inputMode="decimal" pattern="[0-9,]+(\.[0-9]{1,2})?" className="gf-input tabular-nums" />
            </div>
            <div>
              <label htmlFor="cb-note" className="gf-label">
                Note
              </label>
              <input id="cb-note" name="note" maxLength={500} placeholder="For example: cheque 004512 cashed at the bank" className="gf-input" />
            </div>
            <SubmitButton pendingText="Adding…">Add</SubmitButton>
          </form>
          <ul className="mt-3 grid gap-1 text-xs text-slate-500 sm:grid-cols-2">
            {CASH_ENTRY_KINDS.map((k) => (
              <li key={k.value}>
                <span className="font-semibold text-slate-700">{k.label}:</span> {k.hint}
              </li>
            ))}
          </ul>
        </CardBody>
      </Card>

      <Card>
        <CardHeader
          title="The book"
          description={shown.length > SHOW ? `Latest ${SHOW} lines, newest first. Print shows them all.` : "Newest first."}
          action={
            <Link href="/admin/finance/expenses?paid=cash" className="gf-link text-sm print:hidden">
              Cash expenses
            </Link>
          }
        />
        {shown.length ? (
          <div className="gf-table-wrap">
            <table className="gf-table min-w-[760px]">
              <thead>
                <tr>
                  <th>Date</th>
                  <th>What</th>
                  <th>Details</th>
                  <th className="text-right">In</th>
                  <th className="text-right">Out</th>
                  <th className="text-right">Balance</th>
                  <th className="print:hidden" />
                </tr>
              </thead>
              <tbody>
                {shown.map((r, i) => (
                  <tr key={`${r.kind}-${r.entryId ?? r.href ?? ""}-${r.at}-${i}`} className={i >= SHOW ? "hidden print:table-row" : r.kind === "opening" || r.kind === "count" ? "bg-slate-50" : undefined}>
                    <td className="whitespace-nowrap">{formatLagosDate(r.date)}</td>
                    <td className="whitespace-nowrap font-medium text-slate-900">
                      {r.href ? (
                        <Link href={r.href} className="gf-link">
                          {r.label}
                        </Link>
                      ) : (
                        r.label
                      )}
                    </td>
                    <td className="max-w-[300px]">
                      <span className="line-clamp-2 text-slate-600">{r.detail || "—"}</span>
                      {r.kind === "count" && r.difference !== undefined ? (
                        <span className={`text-xs font-semibold ${r.difference ? (r.difference < 0 ? "text-rose-700" : "text-amber-700") : "text-emerald-700"}`}>
                          Counted {fmtMoney(r.stated ?? 0, "NGN")}:{" "}
                          {r.difference ? (r.difference < 0 ? `${fmtMoney(-r.difference, "NGN")} short` : `${fmtMoney(r.difference, "NGN")} over`) : "matches"}
                        </span>
                      ) : null}
                    </td>
                    <td className="whitespace-nowrap text-right tabular-nums text-emerald-700">{r.amount > 0 ? fmtMoney(r.amount, "NGN") : ""}</td>
                    <td className="whitespace-nowrap text-right tabular-nums text-rose-700">{r.amount < 0 ? fmtMoney(-r.amount, "NGN") : ""}</td>
                    <td className="whitespace-nowrap text-right font-semibold tabular-nums text-slate-900">{fmtMoney(r.balance, "NGN")}</td>
                    <td className="whitespace-nowrap text-right print:hidden">
                      {r.entryId ? (
                        <details className="text-left">
                          <summary className="cursor-pointer text-xs text-slate-600">Remove</summary>
                          <form action={voidCashEntryAction} className="mt-2 flex gap-2">
                            <input type="hidden" name="id" value={r.entryId} />
                            <label className="sr-only" htmlFor={`cb-why-${r.entryId}`}>
                              Why is this line wrong?
                            </label>
                            <input id={`cb-why-${r.entryId}`} name="reason" required minLength={3} maxLength={300} placeholder="Why is it wrong?" className="gf-input" />
                            <SubmitButton variant="ghost" size="sm" pendingText="…">
                              Remove
                            </SubmitButton>
                          </form>
                        </details>
                      ) : null}
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        ) : (
          <EmptyState icon={BookOpen} title="Nothing in the book yet" description="Start with an opening balance: count the cash in the box and add it above." />
        )}
      </Card>
    </div>
  );
}
