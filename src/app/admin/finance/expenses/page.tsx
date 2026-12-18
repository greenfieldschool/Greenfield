import Link from "next/link";
import { Download, Landmark, Paperclip, Plus, Receipt, Wallet } from "lucide-react";
import { getSupabaseServerClient } from "@/lib/supabase/server";
import UrlToast from "@/components/url-toast";
import PrintButton from "@/components/print-button";
import { PageHeader } from "@/components/ui/page-header";
import { Card, CardBody, CardHeader } from "@/components/ui/card";
import { Badge } from "@/components/ui/badge";
import { Alert } from "@/components/ui/alert";
import { ButtonLink, buttonClasses } from "@/components/ui/button";
import { EmptyState } from "@/components/ui/empty-state";
import { LEARN } from "@/lib/learn-guides";
import { formatLagosDate } from "@/lib/lagos-dates";
import {
  PAID_FROM_LABEL,
  expenseTotals,
  filterQuery,
  loadExpenses,
  methodLabel,
  readExpenseFilters,
  type ExpenseFilters
} from "@/lib/expenses";
import { fmtMoney } from "../_components/finance-ui";
import { ExpenseTabs } from "./tabs";

type Option = { id: string; name: string };
type TermOption = { id: string; name: string; academic_year_id: string };

const SHOW = 300;

export default async function AdminFinanceExpensesPage({ searchParams }: { searchParams: Record<string, string | string[] | undefined> }) {
  const supabase = getSupabaseServerClient();
  if (!supabase) return null;

  const paid = searchParams.paid === "bank" || searchParams.paid === "cash" ? searchParams.paid : "all";
  const f: ExpenseFilters = readExpenseFilters(searchParams, paid);

  const [{ rows, error }, { data: cats }, { data: years }, { data: terms }] = await Promise.all([
    loadExpenses(supabase, f),
    supabase.from("expense_categories").select("id, name").order("name"),
    supabase.from("academic_years").select("id, name").order("name", { ascending: false }),
    supabase.from("academic_terms").select("id, name, academic_year_id").order("starts_on", { ascending: false })
  ]);
  const categories = (cats ?? []) as Option[];
  const catName = new Map(categories.map((c) => [c.id, c.name]));
  const yearRows = (years ?? []) as Option[];
  const yearName = new Map(yearRows.map((y) => [y.id, y.name]));
  const termRows = (terms ?? []) as TermOption[];
  const termName = new Map(termRows.map((t) => [t.id, `${yearName.get(t.academic_year_id) ?? ""} · ${t.name}`.replace(/^ · /, "")]));
  const totals = expenseTotals(rows);
  const notStated = rows.filter((r) => !r.voided_at && !r.paid_from).length;
  const needsUpdate = Boolean(error && /paid_from|cheque_number|remarks|does not exist|schema cache/i.test(error));
  const filtered = Boolean(f.from || f.to || f.category || f.year || f.term);
  const q = filterQuery(f);
  const qWithPaid = filterQuery(f, { paid: paid === "all" ? "" : paid });
  const title = paid === "bank" ? "Bank expenses" : paid === "cash" ? "Cash expenses" : "All expenses";
  const periodText = [
    f.from || f.to ? `${f.from ? formatLagosDate(f.from) : "the start"} to ${f.to ? formatLagosDate(f.to) : "today"}` : null,
    f.term ? termName.get(f.term) : f.year ? yearName.get(f.year) : null,
    f.category ? (f.category === "none" ? "No category" : catName.get(f.category)) : null
  ]
    .filter(Boolean)
    .join(" · ");

  return (
    <div className="space-y-6">
      <UrlToast />
      <PageHeader
        learn={LEARN.expenses}
        back={{ href: "/admin/finance", label: "Back to finance" }}
        eyebrow="Finance"
        title="Expenses"
        description="Money the school has spent, from the bank and from cash. Spending requests add their receipts here when they close. A mistake is voided with a reason, never deleted."
        actions={
          <div className="flex flex-wrap gap-2 print:hidden">
            <ButtonLink href="/admin/finance/expenses/new?paid_from=bank" variant={paid === "cash" ? "secondary" : "primary"}>
              <Landmark className="h-4 w-4" aria-hidden="true" />
              New bank expense
            </ButtonLink>
            <ButtonLink href="/admin/finance/expenses/new?paid_from=cash" variant={paid === "cash" ? "primary" : "secondary"}>
              <Wallet className="h-4 w-4" aria-hidden="true" />
              New cash expense
            </ButtonLink>
          </div>
        }
      />

      <div className="print:hidden">
        <ExpenseTabs active={paid} query={q} />
      </div>

      {needsUpdate ? (
        <Alert tone="warning" title="A database update is needed">
          The new expense details (bank or cash, cheque numbers, remarks) need the update
          &quot;20261218c_expenses_bank_cash.sql&quot;. Ask the person who looks after the website to run it.
        </Alert>
      ) : null}

      <Card className="print:hidden">
        <CardBody>
          <form method="get" className="grid gap-3 sm:grid-cols-2 lg:grid-cols-6 lg:items-end">
            {paid !== "all" ? <input type="hidden" name="paid" value={paid} /> : null}
            <div>
              <label htmlFor="ex-from" className="gf-label">
                From
              </label>
              <input id="ex-from" name="from" type="date" defaultValue={f.from} className="gf-input" />
            </div>
            <div>
              <label htmlFor="ex-to" className="gf-label">
                To
              </label>
              <input id="ex-to" name="to" type="date" defaultValue={f.to} className="gf-input" />
            </div>
            <div>
              <label htmlFor="ex-year" className="gf-label">
                Academic year
              </label>
              <select id="ex-year" name="year" defaultValue={f.year} className="gf-select">
                <option value="">Any</option>
                {yearRows.map((y) => (
                  <option key={y.id} value={y.id}>
                    {y.name}
                  </option>
                ))}
              </select>
            </div>
            <div>
              <label htmlFor="ex-term" className="gf-label">
                Term
              </label>
              <select id="ex-term" name="term" defaultValue={f.term} className="gf-select">
                <option value="">Any</option>
                {termRows.map((t) => (
                  <option key={t.id} value={t.id}>
                    {termName.get(t.id)}
                  </option>
                ))}
              </select>
            </div>
            <div>
              <label htmlFor="ex-cat" className="gf-label">
                Category
              </label>
              <select id="ex-cat" name="category" defaultValue={f.category} className="gf-select">
                <option value="">Any</option>
                {categories.map((c) => (
                  <option key={c.id} value={c.id}>
                    {c.name}
                  </option>
                ))}
                <option value="none">No category</option>
              </select>
            </div>
            <div className="flex flex-wrap gap-2">
              <button type="submit" className={buttonClasses({ variant: "secondary" })}>
                Show
              </button>
              {filtered ? (
                <Link href={`/admin/finance/expenses${paid === "all" ? "" : `?paid=${paid}`}`} className={buttonClasses({ variant: "ghost" })}>
                  Clear
                </Link>
              ) : null}
            </div>
          </form>
        </CardBody>
      </Card>

      <div className="hidden print:block">
        <h1 className="text-xl font-bold">Greenfield School · {title}</h1>
        <p className="text-sm">{periodText || "All dates"}</p>
      </div>

      {totals.byCurrency.length ? (
        totals.byCurrency.map((t) => (
          <Card key={t.currency}>
            <CardHeader
              title={`Totals${totals.byCurrency.length > 1 ? ` in ${t.currency}` : ""}`}
              description={`${t.count} expense${t.count === 1 ? "" : "s"}${periodText ? ` · ${periodText}` : ""}. Voided records are not counted.`}
            />
            <CardBody className="space-y-5">
              <dl className="grid gap-3 sm:grid-cols-3">
                <div className="rounded-xl border border-slate-200 p-3">
                  <dt className="text-xs font-medium text-slate-500">{paid === "all" ? "All spending" : title}</dt>
                  <dd className="mt-1 text-xl font-bold tabular-nums text-slate-900">{fmtMoney(t.total, t.currency)}</dd>
                </div>
                {paid === "all" ? (
                  <>
                    <div className="rounded-xl border border-slate-200 p-3">
                      <dt className="text-xs font-medium text-slate-500">From the bank</dt>
                      <dd className="mt-1 text-xl font-bold tabular-nums text-slate-900">{fmtMoney(t.byPaidFrom.bank, t.currency)}</dd>
                    </div>
                    <div className="rounded-xl border border-slate-200 p-3">
                      <dt className="text-xs font-medium text-slate-500">From cash</dt>
                      <dd className="mt-1 text-xl font-bold tabular-nums text-slate-900">{fmtMoney(t.byPaidFrom.cash, t.currency)}</dd>
                      {t.byPaidFrom.unknown ? (
                        <p className="mt-1 text-xs text-amber-700">Plus {fmtMoney(t.byPaidFrom.unknown, t.currency)} not yet marked bank or cash.</p>
                      ) : null}
                    </div>
                  </>
                ) : null}
              </dl>
              <div className="grid gap-5 lg:grid-cols-2">
                <div>
                  <h3 className="mb-2 text-sm font-semibold text-slate-900">By category</h3>
                  <table className="gf-table">
                    <tbody>
                      {t.byCategory.map((c) => (
                        <tr key={c.id ?? "none"}>
                          <td>
                            <Link href={`/admin/finance/expenses${filterQuery({ ...f, category: c.id ?? "none" }, { paid: paid === "all" ? "" : paid })}`} className="gf-link">
                              {c.id ? catName.get(c.id) ?? "Removed category" : "No category"}
                            </Link>
                            <span className="ml-1 text-xs text-slate-500">({c.count})</span>
                          </td>
                          <td className="text-right font-semibold tabular-nums">{fmtMoney(c.total, t.currency)}</td>
                        </tr>
                      ))}
                    </tbody>
                  </table>
                </div>
                <div>
                  <h3 className="mb-2 text-sm font-semibold text-slate-900">By how it was paid</h3>
                  <table className="gf-table">
                    <tbody>
                      {t.byMethod.map((m) => (
                        <tr key={m.method}>
                          <td>
                            {m.method === "—" ? "Not stated" : m.method} <span className="text-xs text-slate-500">({m.count})</span>
                          </td>
                          <td className="text-right font-semibold tabular-nums">{fmtMoney(m.total, t.currency)}</td>
                        </tr>
                      ))}
                    </tbody>
                  </table>
                </div>
              </div>
            </CardBody>
          </Card>
        ))
      ) : null}

      {notStated && paid === "all" ? (
        <Alert tone="warning" title={`${notStated} older expense${notStated === 1 ? " doesn't" : "s don't"} say bank or cash`}>
          Open each one marked &quot;Not stated&quot; below and choose where the money came from, so the bank and cash totals are complete.
        </Alert>
      ) : null}

      <Card>
        <CardHeader
          title={title}
          description={rows.length > SHOW ? `Showing the latest ${SHOW} of ${rows.length}. The totals, print and download include all of them.` : `${rows.length} shown`}
          action={
            rows.length ? (
              <div className="flex flex-wrap gap-2 print:hidden">
                <a href={`/admin/finance/expenses/export${qWithPaid}`} className={buttonClasses({ variant: "secondary", size: "sm" })}>
                  <Download className="h-4 w-4" aria-hidden="true" />
                  Download (Excel)
                </a>
                <PrintButton label="Print" variant="secondary" />
              </div>
            ) : null
          }
        />
        {rows.length ? (
          <div className="gf-table-wrap">
            <table className="gf-table min-w-[820px]">
              <thead>
                <tr>
                  <th>Date</th>
                  {paid === "all" ? <th>From</th> : null}
                  <th>How</th>
                  <th>Category</th>
                  <th>What for</th>
                  <th>Term</th>
                  <th className="text-right">Amount</th>
                </tr>
              </thead>
              <tbody>
                {rows.map((e, i) => (
                  <tr key={e.id} className={[e.voided_at ? "text-slate-400" : "", i >= SHOW ? "hidden print:table-row" : ""].join(" ").trim() || undefined}>
                    <td className="whitespace-nowrap">
                      <Link href={`/admin/finance/expenses/${e.id}`} className="gf-link">
                        {formatLagosDate(e.spent_at)}
                      </Link>
                    </td>
                    {paid === "all" ? (
                      <td>
                        {e.paid_from ? PAID_FROM_LABEL[e.paid_from] : <Badge tone="gold">Not stated</Badge>}
                      </td>
                    ) : null}
                    <td className="whitespace-nowrap">
                      {methodLabel(e.method)}
                      {e.cheque_number ? <span className="ml-1 font-mono text-xs text-slate-500">#{e.cheque_number}</span> : null}
                    </td>
                    <td className="max-w-[180px] truncate">{e.category_id ? catName.get(e.category_id) ?? "—" : "—"}</td>
                    <td className="max-w-[320px]">
                      <span className="line-clamp-2" title={e.description ?? ""}>
                        {e.spending_request_id ? <span className="mr-1 text-xs font-semibold text-slate-500">{e.spending_requests?.request_no ?? "Request"}</span> : null}
                        {e.description ?? "—"}
                        {e.vendor_name ? <span className="text-slate-500"> · {e.vendor_name}</span> : null}
                      </span>
                      {e.attachment_path ? <Paperclip className="ml-1 inline h-3.5 w-3.5 text-slate-400" aria-label="Has a supporting document" /> : null}
                      {e.voided_at ? <Badge tone="slate" className="ml-1">Voided</Badge> : null}
                    </td>
                    <td className="whitespace-nowrap text-xs">{e.academic_term_id ? termName.get(e.academic_term_id) ?? "—" : "—"}</td>
                    <td className={`whitespace-nowrap text-right font-semibold tabular-nums ${e.voided_at ? "line-through" : "text-slate-900"}`}>
                      {fmtMoney(e.amount, e.currency)}
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        ) : (
          <EmptyState
            icon={Receipt}
            title={filtered ? "No expenses match" : paid === "cash" ? "No cash expenses yet" : paid === "bank" ? "No bank expenses yet" : "No expenses yet"}
            description={filtered ? "Try other dates or clear the filters." : "Spending you record will show up here."}
            action={
              <ButtonLink href={`/admin/finance/expenses/new${paid === "all" ? "" : `?paid_from=${paid}`}`} size="sm">
                <Plus className="h-4 w-4" aria-hidden="true" />
                New expense
              </ButtonLink>
            }
          />
        )}
      </Card>

      <p className="text-xs text-slate-500 print:hidden">
        {f.showVoided ? (
          <Link href={`/admin/finance/expenses${filterQuery({ ...f, showVoided: false }, { paid: paid === "all" ? "" : paid })}`} className="gf-link">
            Hide voided records
          </Link>
        ) : (
          <Link href={`/admin/finance/expenses${filterQuery({ ...f, showVoided: true }, { paid: paid === "all" ? "" : paid })}`} className="gf-link">
            Show voided records too
          </Link>
        )}
      </p>
    </div>
  );
}
