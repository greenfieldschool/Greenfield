// Expenses: bank and cash, filters, totals, CSV and the cash book (20261218c_expenses_bank_cash.sql).
// The finance-payments skill describes the rules; this file holds the labels and the arithmetic in one place.

import type { SupabaseClient } from "@supabase/supabase-js";
import { fetchAllRows } from "@/lib/fetch-all";
import { lagosEndOfDayIso, lagosStartOfDayIso } from "@/lib/lagos-dates";

export const EXPENSE_BUCKET = "expense-files";
export const EXPENSE_MAX_FILE_BYTES = 5 * 1024 * 1024;

export type PaidFrom = "bank" | "cash";
export const PAID_FROM_LABEL: Record<PaidFrom | "unknown", string> = { bank: "Bank", cash: "Cash", unknown: "Not stated" };

export const BANK_METHODS = [
  { value: "transfer", label: "Transfer" },
  { value: "cheque", label: "Cheque" },
  { value: "pos", label: "POS or card" },
  { value: "direct_debit", label: "Direct debit (taken by the bank)" }
] as const;

export const CURRENCIES = [
  { value: "NGN", label: "Naira (NGN)" },
  { value: "USD", label: "US dollar (USD)" },
  { value: "GBP", label: "Pound sterling (GBP)" },
  { value: "EUR", label: "Euro (EUR)" }
] as const;

/** How the money left, in words (older records may hold free text). */
export function methodLabel(method: string | null | undefined): string {
  const m = (method ?? "").trim();
  if (!m) return "—";
  const known: Record<string, string> = {
    transfer: "Transfer",
    cheque: "Cheque",
    pos: "POS or card",
    direct_debit: "Direct debit",
    cash: "Cash",
    paystack: "Paystack wallet",
    bank_app: "Bank app"
  };
  return known[m.toLowerCase()] ?? m;
}

export const CASH_ENTRY_KINDS = [
  { value: "withdrawal", label: "Cash drawn from the bank", sign: 1, hint: "Money taken out of the school's bank account into the cash box." },
  { value: "received", label: "Other cash received", sign: 1, hint: "Cash that came in some other way. Cash fee payments are added by themselves." },
  { value: "deposit", label: "Cash paid into the bank", sign: -1, hint: "Cash taken from the box and paid into the school's bank account." },
  { value: "count", label: "Cash count", sign: 0, hint: "The cash actually in the box when it was counted. The book shows any difference." },
  { value: "opening", label: "Opening balance", sign: 0, hint: "The cash in the box on the day the book starts. Movements before it are not counted." }
] as const;
export type CashEntryKind = (typeof CASH_ENTRY_KINDS)[number]["value"];
export const CASH_ENTRY_LABEL: Record<string, string> = Object.fromEntries(CASH_ENTRY_KINDS.map((k) => [k.value, k.label]));

export type ExpenseRow = {
  id: string;
  category_id: string | null;
  vendor_name: string | null;
  description: string | null;
  amount: number;
  currency: string;
  method: string | null;
  paid_from: PaidFrom | null;
  cheque_number: string | null;
  reference: string | null;
  remarks: string | null;
  spent_at: string;
  academic_year_id: string | null;
  academic_term_id: string | null;
  attachment_path: string | null;
  voided_at: string | null;
  void_reason: string | null;
  spending_request_id: string | null;
  spending_requests?: { request_no: string } | null;
};

export const EXPENSE_COLUMNS =
  "id, category_id, vendor_name, description, amount, currency, method, paid_from, cheque_number, reference, remarks, spent_at, academic_year_id, academic_term_id, attachment_path, voided_at, void_reason, spending_request_id, spending_requests(request_no)";

export type ExpenseFilters = {
  view: "all" | "bank" | "cash";
  from: string;
  to: string;
  category: string;
  year: string;
  term: string;
  showVoided: boolean;
};

const isDate = (v: string) => /^\d{4}-\d{2}-\d{2}$/.test(v);
const isId = (v: string) => /^[0-9a-f-]{36}$/i.test(v);

export function readExpenseFilters(sp: Record<string, string | string[] | undefined>, view: ExpenseFilters["view"]): ExpenseFilters {
  const one = (k: string) => {
    const v = sp[k];
    return (Array.isArray(v) ? v[0] : v ?? "").trim();
  };
  return {
    view,
    from: isDate(one("from")) ? one("from") : "",
    to: isDate(one("to")) ? one("to") : "",
    category: one("category") === "none" || isId(one("category")) ? one("category") : "",
    year: isId(one("year")) ? one("year") : "",
    term: isId(one("term")) ? one("term") : "",
    showVoided: one("voided") === "1"
  };
}

export function filterQuery(f: ExpenseFilters, extra: Record<string, string> = {}): string {
  const p = new URLSearchParams();
  if (f.from) p.set("from", f.from);
  if (f.to) p.set("to", f.to);
  if (f.category) p.set("category", f.category);
  if (f.year) p.set("year", f.year);
  if (f.term) p.set("term", f.term);
  if (f.showVoided) p.set("voided", "1");
  for (const [k, v] of Object.entries(extra)) if (v) p.set(k, v);
  const s = p.toString();
  return s ? `?${s}` : "";
}

/** Every expense matching the filters (all pages, not just the first 1000). */
export async function loadExpenses(supabase: SupabaseClient, f: ExpenseFilters): Promise<{ rows: ExpenseRow[]; error: string | null }> {
  let failed: string | null = null;
  const rows = await fetchAllRows<ExpenseRow>(() => {
    let q = supabase.from("finance_expenses").select(EXPENSE_COLUMNS).order("spent_at", { ascending: false }).order("id");
    if (f.view !== "all") q = q.eq("paid_from", f.view);
    if (f.from) q = q.gte("spent_at", lagosStartOfDayIso(f.from) ?? f.from);
    if (f.to) q = q.lte("spent_at", lagosEndOfDayIso(f.to) ?? f.to);
    if (f.category === "none") q = q.is("category_id", null);
    else if (f.category) q = q.eq("category_id", f.category);
    if (f.year) q = q.eq("academic_year_id", f.year);
    if (f.term) q = q.eq("academic_term_id", f.term);
    if (!f.showVoided) q = q.is("voided_at", null);
    return {
      range: async (a: number, b: number) => {
        const res = await q.range(a, b);
        if (res.error) failed = res.error.message;
        return { data: res.data as unknown as ExpenseRow[] | null, error: res.error };
      }
    };
  });
  return { rows, error: failed };
}

export type Totals = {
  /** Per currency: the total, then by where it came from, by category and by method. */
  byCurrency: Array<{
    currency: string;
    total: number;
    count: number;
    byPaidFrom: Record<"bank" | "cash" | "unknown", number>;
    byCategory: Array<{ id: string | null; total: number; count: number }>;
    byMethod: Array<{ method: string; total: number; count: number }>;
  }>;
};

const round2 = (n: number) => Math.round(n * 100) / 100;

/** Totals of the records given (voided ones are never counted). */
export function expenseTotals(rows: ExpenseRow[]): Totals {
  const map = new Map<string, Totals["byCurrency"][number]>();
  for (const r of rows) {
    if (r.voided_at) continue;
    const cur = (r.currency || "NGN").toUpperCase();
    let t = map.get(cur);
    if (!t) {
      t = { currency: cur, total: 0, count: 0, byPaidFrom: { bank: 0, cash: 0, unknown: 0 }, byCategory: [], byMethod: [] };
      map.set(cur, t);
    }
    const amt = Number(r.amount) || 0;
    t.total = round2(t.total + amt);
    t.count += 1;
    const pf = r.paid_from ?? "unknown";
    t.byPaidFrom[pf] = round2(t.byPaidFrom[pf] + amt);
    const c = t.byCategory.find((x) => x.id === r.category_id) ?? (t.byCategory[t.byCategory.push({ id: r.category_id, total: 0, count: 0 }) - 1]);
    c.total = round2(c.total + amt);
    c.count += 1;
    const mKey = methodLabel(r.method);
    const m = t.byMethod.find((x) => x.method === mKey) ?? (t.byMethod[t.byMethod.push({ method: mKey, total: 0, count: 0 }) - 1]);
    m.total = round2(m.total + amt);
    m.count += 1;
  }
  const out = Array.from(map.values()).sort((a, b) => (a.currency === "NGN" ? -1 : b.currency === "NGN" ? 1 : a.currency.localeCompare(b.currency)));
  for (const t of out) {
    t.byCategory.sort((a, b) => b.total - a.total);
    t.byMethod.sort((a, b) => b.total - a.total);
  }
  return { byCurrency: out };
}

/** CSV text (with a byte-order mark so Excel reads the naira sign and accents). */
export function expensesCsv(
  rows: ExpenseRow[],
  names: { category: Map<string, string>; term: Map<string, string>; year: Map<string, string> },
  fmtDate: (iso: string) => string
): string {
  const head = [
    "Date",
    "Paid from",
    "How",
    "Cheque number",
    "Category",
    "Description",
    "Paid to",
    "Amount",
    "Currency",
    "Academic year",
    "Term",
    "Reference",
    "Remarks",
    "Spending request",
    "Supporting document",
    "Voided"
  ];
  const cell = (v: unknown) => {
    const s = v === null || v === undefined ? "" : String(v);
    // Stop spreadsheet formulas sneaking in from typed text.
    const safe = /^[=+\-@\t\r]/.test(s) && !/^-?\d+(\.\d+)?$/.test(s) ? `'${s}` : s;
    return /[",\n\r]/.test(safe) ? `"${safe.replace(/"/g, '""')}"` : safe;
  };
  const lines = [head.map(cell).join(",")];
  for (const r of rows) {
    lines.push(
      [
        fmtDate(r.spent_at),
        PAID_FROM_LABEL[r.paid_from ?? "unknown"],
        methodLabel(r.method),
        r.cheque_number,
        r.category_id ? names.category.get(r.category_id) ?? "" : "",
        r.description,
        r.vendor_name,
        Number(r.amount).toFixed(2),
        r.currency,
        r.academic_year_id ? names.year.get(r.academic_year_id) ?? "" : "",
        r.academic_term_id ? names.term.get(r.academic_term_id) ?? "" : "",
        r.reference,
        r.remarks,
        r.spending_requests?.request_no ?? "",
        r.attachment_path ? "Yes" : "",
        r.voided_at ? `Voided: ${r.void_reason ?? ""}` : ""
      ]
        .map(cell)
        .join(",")
    );
  }
  return "\uFEFF" + lines.join("\r\n") + "\r\n";
}

// ---------------------------------------------------------------------------------------------------------------
// Cash book

export type CashLine = {
  /** Lagos date, YYYY-MM-DD. */
  date: string;
  /** For ordering within a day. */
  at: string;
  kind: "opening" | "count" | "withdrawal" | "received" | "deposit" | "fee" | "refund" | "expense" | "payout" | "change";
  label: string;
  detail: string;
  /** Money in (positive) or out (negative); 0 for openings and counts. */
  amount: number;
  /** Openings and counts: the cash in the box. */
  stated?: number;
  href?: string;
  entryId?: string;
};

export type CashBookRow = CashLine & { balance: number; difference?: number };

/**
 * Runs the book from the latest opening balance: each movement changes the balance, each count is compared with it.
 * Lines before the opening are left out (they are already in the opening figure).
 */
export function runCashBook(lines: CashLine[]): { rows: CashBookRow[]; balance: number; opened: string | null } {
  const sorted = [...lines].sort((a, b) => (a.date === b.date ? a.at.localeCompare(b.at) : a.date.localeCompare(b.date)));
  let openIdx = -1;
  sorted.forEach((l, i) => {
    if (l.kind === "opening") openIdx = i;
  });
  const start = openIdx >= 0 ? openIdx : 0;
  let balance = 0;
  const rows: CashBookRow[] = [];
  for (let i = start; i < sorted.length; i++) {
    const l = sorted[i];
    if (l.kind === "opening") {
      balance = round2(l.stated ?? 0);
      rows.push({ ...l, balance });
    } else if (l.kind === "count") {
      rows.push({ ...l, balance, difference: round2((l.stated ?? 0) - balance) });
    } else {
      balance = round2(balance + l.amount);
      rows.push({ ...l, balance });
    }
  }
  return { rows, balance, opened: openIdx >= 0 ? sorted[openIdx].date : null };
}

export function lagosDateOf(iso: string): string {
  const t = new Date(iso).getTime();
  return Number.isNaN(t) ? "" : new Date(t + 60 * 60 * 1000).toISOString().slice(0, 10);
}
