import Link from "next/link";
import { notFound } from "next/navigation";
import { FileText } from "lucide-react";
import { getSupabaseServerClient } from "@/lib/supabase/server";
import UrlToast from "@/components/url-toast";
import { PageHeader } from "@/components/ui/page-header";
import { Card, CardBody, CardHeader } from "@/components/ui/card";
import { Badge } from "@/components/ui/badge";
import { Alert } from "@/components/ui/alert";
import SubmitButton from "@/components/submit-button";
import { LEARN } from "@/lib/learn-guides";
import { VOID_EXPENSE_REASONS } from "@/lib/spending";
import { formatLagosDate, formatLagosDateTime } from "@/lib/lagos-dates";
import { EXPENSE_BUCKET, EXPENSE_COLUMNS, PAID_FROM_LABEL, lagosDateOf, methodLabel, type ExpenseRow } from "@/lib/expenses";
import { fmtMoney } from "../../_components/finance-ui";
import { ExpenseForm } from "../expense-form";
import { voidExpenseFromPageAction } from "../actions";

type Option = { id: string; name: string };
type EventRow = { id: string; action: string; changes: Record<string, [unknown, unknown]>; reason: string | null; done_by_name: string | null; created_at: string };

const FIELD_LABEL: Record<string, string> = {
  category_id: "Category",
  vendor_name: "Paid to",
  description: "What it was for",
  amount: "Amount",
  currency: "Currency",
  method: "How paid",
  paid_from: "Paid from",
  cheque_number: "Cheque number",
  reference: "Reference",
  remarks: "Remarks",
  spent_at: "Date",
  academic_term_id: "Term",
  attachment_path: "Supporting document"
};

export default async function ExpensePage({ params }: { params: { id: string } }) {
  const supabase = getSupabaseServerClient();
  if (!supabase) return null;
  if (!/^[0-9a-f-]{36}$/i.test(params.id)) notFound();

  const [{ data: row }, { data: categories }, { data: terms }, { data: events }] = await Promise.all([
    supabase.from("finance_expenses").select(`${EXPENSE_COLUMNS}, created_at`).eq("id", params.id).maybeSingle(),
    supabase.from("expense_categories").select("id, name").order("name"),
    supabase.from("academic_terms").select("id, name, academic_years(name)").order("starts_on", { ascending: false }),
    supabase.from("finance_expense_events").select("id, action, changes, reason, done_by_name, created_at").eq("expense_id", params.id).order("created_at", { ascending: false })
  ]);
  if (!row) notFound();
  const e = row as unknown as ExpenseRow & { created_at: string };

  const catName = new Map(((categories ?? []) as Option[]).map((c) => [c.id, c.name]));
  const termOptions: Option[] = ((terms ?? []) as unknown as Array<{ id: string; name: string; academic_years: { name: string } | null }>).map((t) => ({
    id: t.id,
    name: t.academic_years?.name ? `${t.academic_years.name} · ${t.name}` : t.name
  }));
  const termName = new Map(termOptions.map((t) => [t.id, t.name]));

  let fileUrl: string | null = null;
  if (e.attachment_path) {
    const bucket = e.attachment_path.startsWith("expenses/") ? EXPENSE_BUCKET : "spending-files";
    const { data } = await supabase.storage.from(bucket).createSignedUrl(e.attachment_path, 600);
    fileUrl = data?.signedUrl ?? null;
  }

  const show = (k: string, v: unknown): string => {
    if (v === null || v === undefined || v === "") return "—";
    if (k === "category_id") return catName.get(String(v)) ?? "A category since removed";
    if (k === "academic_term_id") return termName.get(String(v)) ?? "—";
    if (k === "paid_from") return PAID_FROM_LABEL[(v as "bank" | "cash") ?? "unknown"] ?? String(v);
    if (k === "method") return methodLabel(String(v));
    if (k === "spent_at") return formatLagosDate(String(v));
    if (k === "attachment_path") return "A document";
    if (k === "amount") return fmtMoney(Number(v), e.currency);
    return String(v);
  };

  const canEdit = !e.voided_at && !e.spending_request_id;
  const lagosTime = new Date(new Date(e.spent_at).getTime() + 3600000).toISOString().slice(11, 16);

  return (
    <div className="space-y-6">
      <UrlToast />
      <PageHeader
        learn={LEARN.expenses}
        back={{ href: `/admin/finance/expenses${e.paid_from ? `?paid=${e.paid_from}` : ""}`, label: "Back to expenses" }}
        eyebrow={`Finance · ${PAID_FROM_LABEL[e.paid_from ?? "unknown"]} expense`}
        title={fmtMoney(e.amount, e.currency)}
        description={e.description ?? undefined}
      />

      {e.voided_at ? (
        <Alert tone="warning" title="Voided">
          This record was a mistake and no longer counts in any total. Reason: {e.void_reason ?? "—"}.
        </Alert>
      ) : null}
      {e.spending_request_id ? (
        <Alert tone="info" title="From a spending request">
          This expense was added when{" "}
          <Link href={`/admin/spending/${e.spending_request_id}`} className="gf-link">
            {e.spending_requests?.request_no ?? "the request"}
          </Link>{" "}
          closed. Correct it on the request, so the two stay the same.
        </Alert>
      ) : null}
      {!e.paid_from && canEdit ? (
        <Alert tone="warning" title="Where did this money come from?">
          This older record doesn&apos;t say whether it was paid from the bank or from cash, so it is left out of the bank and cash totals. Choose
          one below.
        </Alert>
      ) : null}

      <div className="grid gap-6 lg:grid-cols-3">
        <Card className="lg:col-span-1">
          <CardHeader title="Details" />
          <CardBody>
            <dl className="space-y-3 text-sm">
              {(
                [
                  ["Paid from", PAID_FROM_LABEL[e.paid_from ?? "unknown"]],
                  ["How", methodLabel(e.method)],
                  ...(e.cheque_number ? [["Cheque number", e.cheque_number]] : []),
                  ["Category", e.category_id ? catName.get(e.category_id) ?? "—" : "—"],
                  ["Paid to", e.vendor_name ?? "—"],
                  ["Date", formatLagosDate(e.spent_at)],
                  ["Term", e.academic_term_id ? termName.get(e.academic_term_id) ?? "—" : "—"],
                  ["Reference", e.reference ?? "—"],
                  ["Remarks", e.remarks ?? "—"]
                ] as Array<[string, string]>
              ).map(([k, v]) => (
                <div key={k}>
                  <dt className="text-xs font-medium text-slate-500">{k}</dt>
                  <dd className="mt-0.5 whitespace-pre-wrap text-slate-900">{v}</dd>
                </div>
              ))}
              <div>
                <dt className="text-xs font-medium text-slate-500">Supporting document</dt>
                <dd className="mt-0.5">
                  {fileUrl ? (
                    <a href={fileUrl} target="_blank" rel="noreferrer" className="gf-link inline-flex items-center gap-1">
                      <FileText className="h-4 w-4" aria-hidden="true" /> Open it
                    </a>
                  ) : e.attachment_path ? (
                    "Couldn't be opened"
                  ) : (
                    "None"
                  )}
                </dd>
              </div>
            </dl>
          </CardBody>
        </Card>

        <div className="space-y-6 lg:col-span-2">
          {canEdit ? (
            <Card>
              <CardHeader title="Change this expense" description="Every change needs a reason and is kept in the history below." />
              <CardBody>
                <ExpenseForm
                  values={{
                    id: e.id,
                    paid_from: e.paid_from,
                    method: e.method,
                    cheque_number: e.cheque_number,
                    category_id: e.category_id,
                    description: e.description,
                    vendor_name: e.vendor_name,
                    remarks: e.remarks,
                    reference: e.reference,
                    currency: e.currency,
                    amount: Number(e.amount),
                    spent_on: lagosDateOf(e.spent_at),
                    spent_time: lagosTime,
                    academic_term_id: e.academic_term_id,
                    has_file: Boolean(e.attachment_path)
                  }}
                  categories={(categories ?? []) as Option[]}
                  terms={termOptions}
                  returnTo={`/admin/finance/expenses/${e.id}`}
                />
              </CardBody>
            </Card>
          ) : null}

          <Card>
            <CardHeader title="History" description="Who recorded and changed this expense, and why." />
            <CardBody>
              {(events ?? []).length ? (
                <ol className="space-y-4">
                  {((events ?? []) as EventRow[]).map((ev) => (
                    <li key={ev.id} className="text-sm">
                      <div className="flex flex-wrap items-center gap-2">
                        <Badge tone={ev.action === "voided" ? "red" : ev.action === "edited" ? "gold" : "green"}>
                          {ev.action === "created" ? "Recorded" : ev.action === "edited" ? "Changed" : "Voided"}
                        </Badge>
                        <span className="text-slate-700">{ev.done_by_name ?? "Someone"}</span>
                        <span className="text-slate-500">{formatLagosDateTime(ev.created_at)}</span>
                      </div>
                      {ev.reason ? <p className="mt-1 text-slate-700">Why: {ev.reason}</p> : null}
                      {ev.action === "edited" && ev.changes ? (
                        <ul className="mt-1 space-y-0.5 text-slate-600">
                          {Object.entries(ev.changes).map(([k, pair]) => (
                            <li key={k}>
                              {FIELD_LABEL[k] ?? k}: {show(k, pair?.[0])} → <span className="font-medium text-slate-900">{show(k, pair?.[1])}</span>
                            </li>
                          ))}
                        </ul>
                      ) : null}
                    </li>
                  ))}
                </ol>
              ) : (
                <p className="text-sm text-slate-600">Recorded {formatLagosDateTime(e.created_at)}. Changes made from now on are kept here.</p>
              )}
            </CardBody>
          </Card>

          {canEdit ? (
            <Card>
              <CardHeader title="Void this expense" description="Only for a record made by mistake (a duplicate, or money that was never spent). It stays on record but stops counting." />
              <CardBody>
                <form action={voidExpenseFromPageAction} className="grid gap-3 sm:grid-cols-[1fr_1fr_auto] sm:items-end">
                  <input type="hidden" name="id" value={e.id} />
                  <div>
                    <label htmlFor="void-reason" className="gf-label">
                      Why?
                    </label>
                    <select id="void-reason" className="gf-select" name="reason" required defaultValue="">
                      <option value="" disabled>
                        Choose…
                      </option>
                      {VOID_EXPENSE_REASONS.map((r) => (
                        <option key={r.value} value={r.value}>
                          {r.label}
                        </option>
                      ))}
                    </select>
                  </div>
                  <div>
                    <label htmlFor="void-note" className="gf-label">
                      Note <span className="font-normal text-slate-400">(for Other)</span>
                    </label>
                    <input id="void-note" className="gf-input" name="note" maxLength={300} />
                  </div>
                  <SubmitButton variant="danger" pendingText="Voiding…">
                    Void
                  </SubmitButton>
                </form>
              </CardBody>
            </Card>
          ) : null}
        </div>
      </div>
    </div>
  );
}
