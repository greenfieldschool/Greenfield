"use client";

import { useState } from "react";
import { FileText, Loader2, Paperclip, X } from "lucide-react";
import SubmitButton from "@/components/submit-button";
import { buttonClasses } from "@/components/ui/button";
import { getSupabaseBrowserClient } from "@/lib/supabase/client";
import { shrinkPhoto } from "@/components/spending-receipts";
import { BANK_METHODS, CURRENCIES, EXPENSE_BUCKET, EXPENSE_MAX_FILE_BYTES, type PaidFrom } from "@/lib/expenses";
import { saveExpenseAction } from "./actions";

type Option = { id: string; name: string };

export type ExpenseFormValues = {
  id?: string;
  paid_from: PaidFrom | null;
  method: string | null;
  cheque_number: string | null;
  category_id: string | null;
  description: string | null;
  vendor_name: string | null;
  remarks: string | null;
  reference: string | null;
  currency: string;
  amount: number | null;
  spent_on: string;
  spent_time: string;
  academic_term_id: string | null;
  has_file: boolean;
};

// Files go from the browser straight to the private "expense-files" store (Vercel caps what a form can send).
async function uploadFile(file: File): Promise<{ path: string } | string> {
  const supabase = getSupabaseBrowserClient();
  if (!supabase) return "Files can't be uploaded right now (the database isn't connected).";
  const isPdf = file.type === "application/pdf" || /\.pdf$/i.test(file.name);
  let blob: Blob | null;
  if (isPdf) {
    if (file.size > EXPENSE_MAX_FILE_BYTES) return "The PDF is over 5MB. Take a photo of it instead, or make the PDF smaller.";
    blob = file;
  } else {
    blob = await shrinkPhoto(file);
    if (!blob) return "The file couldn't be read. Use a photo (JPEG or PNG) or a PDF.";
  }
  const type = isPdf ? "application/pdf" : blob.type || "image/jpeg";
  const ext = isPdf ? "pdf" : type === "image/png" ? "png" : type === "image/webp" ? "webp" : "jpg";
  const path = `expenses/${crypto.randomUUID()}.${ext}`;
  const { error } = await supabase.storage.from(EXPENSE_BUCKET).upload(path, blob, { contentType: type, upsert: false });
  if (error) return /row-level security|not authorized|Bucket not found/i.test(error.message)
    ? "The file couldn't be saved. The expenses database update may not have been run yet, or you're not signed in as an admin."
    : `The file didn't upload: ${error.message}`;
  return { path };
}

export function ExpenseForm({
  values,
  categories,
  terms,
  returnTo
}: {
  values: ExpenseFormValues;
  categories: Option[];
  terms: Option[];
  returnTo: string;
}) {
  const editing = Boolean(values.id);
  const [paidFrom, setPaidFrom] = useState<PaidFrom | "">(values.paid_from ?? "");
  const [method, setMethod] = useState(values.method && values.method !== "cash" ? values.method : "transfer");
  const [file, setFile] = useState<{ path: string; name: string } | null>(null);
  const [fileBusy, setFileBusy] = useState(false);
  const [fileMsg, setFileMsg] = useState("");
  const idp = values.id ? `exp-${values.id.slice(0, 6)}` : "exp-new";

  async function pick(f: File | undefined) {
    if (!f) return;
    setFileBusy(true);
    setFileMsg("");
    const res = await uploadFile(f);
    setFileBusy(false);
    if (typeof res === "string") setFileMsg(res);
    else setFile({ path: res.path, name: f.name });
  }

  return (
    <form action={saveExpenseAction} className="space-y-6">
      {values.id ? <input type="hidden" name="id" value={values.id} /> : null}
      <input type="hidden" name="return_to" value={returnTo} />
      <input type="hidden" name="attachment_path" value={file?.path ?? ""} />

      <fieldset>
        <legend className="gf-label">Where did the money come from?</legend>
        <div className="mt-1 grid gap-2 sm:grid-cols-2">
          {(
            [
              { v: "bank", t: "Bank", d: "Transfer, cheque, POS or card, or taken by the bank (charges, direct debits)." },
              { v: "cash", t: "Cash", d: "Paid from the school's cash box." }
            ] as const
          ).map((o) => (
            <label
              key={o.v}
              className={`flex cursor-pointer gap-3 rounded-xl border p-3 text-sm transition ${
                paidFrom === o.v ? "border-brand-green bg-brand-green-50" : "border-slate-200 hover:border-slate-300"
              }`}
            >
              <input
                type="radio"
                name="paid_from"
                value={o.v}
                required
                checked={paidFrom === o.v}
                onChange={() => setPaidFrom(o.v)}
                className="mt-0.5 h-4 w-4"
              />
              <span>
                <span className="block font-semibold text-slate-900">{o.t}</span>
                <span className="text-slate-600">{o.d}</span>
              </span>
            </label>
          ))}
        </div>
      </fieldset>

      {paidFrom === "bank" ? (
        <div className="grid gap-4 sm:grid-cols-2">
          <div>
            <label htmlFor={`${idp}-method`} className="gf-label">
              How the bank paid
            </label>
            <select id={`${idp}-method`} name="method" className="gf-select" value={method} onChange={(e) => setMethod(e.target.value)}>
              {BANK_METHODS.map((m) => (
                <option key={m.value} value={m.value}>
                  {m.label}
                </option>
              ))}
            </select>
          </div>
          {method === "cheque" ? (
            <div>
              <label htmlFor={`${idp}-cheque`} className="gf-label">
                Cheque number
              </label>
              <input id={`${idp}-cheque`} name="cheque_number" required maxLength={40} defaultValue={values.cheque_number ?? ""} className="gf-input font-mono" />
            </div>
          ) : null}
        </div>
      ) : null}

      <div className="grid gap-4 sm:grid-cols-2">
        <div>
          <label htmlFor={`${idp}-category`} className="gf-label">
            Category
          </label>
          <select id={`${idp}-category`} name="category_id" required className="gf-select" defaultValue={values.category_id ?? ""}>
            <option value="" disabled>
              Choose…
            </option>
            {categories.map((c) => (
              <option key={c.id} value={c.id}>
                {c.name}
              </option>
            ))}
          </select>
          <p className="gf-hint">
            Missing one? Add it under{" "}
            <a href="/admin/finance/fees/budget-sectors" className="gf-link">
              Budget sectors
            </a>
            .
          </p>
        </div>
        <div>
          <label htmlFor={`${idp}-vendor`} className="gf-label">
            Paid to <span className="font-normal text-slate-400">(optional)</span>
          </label>
          <input id={`${idp}-vendor`} name="vendor_name" maxLength={200} defaultValue={values.vendor_name ?? ""} placeholder="Person or business" className="gf-input" />
        </div>
        <div className="sm:col-span-2">
          <label htmlFor={`${idp}-description`} className="gf-label">
            What was it for?
          </label>
          <input
            id={`${idp}-description`}
            name="description"
            required
            maxLength={500}
            defaultValue={values.description ?? ""}
            placeholder={paidFrom === "cash" ? "For example: 2 cartons of chalk and 4 markers" : "For example: November salaries, 14 staff"}
            className="gf-input"
          />
        </div>
      </div>

      <div className="grid gap-4 sm:grid-cols-3">
        <div>
          <label htmlFor={`${idp}-amount`} className="gf-label">
            Amount
          </label>
          <input
            id={`${idp}-amount`}
            name="amount"
            required
            inputMode="decimal"
            pattern="[0-9,]+(\.[0-9]{1,2})?"
            defaultValue={values.amount != null ? String(values.amount) : ""}
            className="gf-input tabular-nums"
          />
        </div>
        <div>
          <label htmlFor={`${idp}-currency`} className="gf-label">
            Currency
          </label>
          <select id={`${idp}-currency`} name="currency" className="gf-select" defaultValue={values.currency || "NGN"}>
            {CURRENCIES.map((c) => (
              <option key={c.value} value={c.value}>
                {c.label}
              </option>
            ))}
          </select>
        </div>
        <div>
          <label htmlFor={`${idp}-date`} className="gf-label">
            Date spent
          </label>
          <input id={`${idp}-date`} name="spent_on" type="date" required defaultValue={values.spent_on} className="gf-input" />
          <input type="hidden" name="spent_time" value={values.spent_time} />
        </div>
      </div>

      <div className="grid gap-4 sm:grid-cols-2">
        <div>
          <label htmlFor={`${idp}-term`} className="gf-label">
            Term
          </label>
          <select id={`${idp}-term`} name="academic_term_id" className="gf-select" defaultValue={values.academic_term_id ?? ""}>
            <option value="">Work it out from the date</option>
            {terms.map((t) => (
              <option key={t.id} value={t.id}>
                {t.name}
              </option>
            ))}
          </select>
          <p className="gf-hint">The academic year follows the term. A date in the holiday goes to the term just ended.</p>
        </div>
        <div>
          <label htmlFor={`${idp}-reference`} className="gf-label">
            Reference <span className="font-normal text-slate-400">(optional)</span>
          </label>
          <input
            id={`${idp}-reference`}
            name="reference"
            maxLength={120}
            defaultValue={values.reference ?? ""}
            placeholder={paidFrom === "cash" ? "Receipt or voucher number" : "Bank or transfer reference"}
            className="gf-input"
          />
        </div>
      </div>

      <div>
        <label htmlFor={`${idp}-remarks`} className="gf-label">
          Remarks <span className="font-normal text-slate-400">(optional)</span>
        </label>
        <textarea id={`${idp}-remarks`} name="remarks" rows={2} maxLength={1000} defaultValue={values.remarks ?? ""} className="gf-input" />
      </div>

      <div className="space-y-2">
        <span className="gf-label">
          Supporting document <span className="font-normal text-slate-400">(optional)</span>
        </span>
        {file ? (
          <div className="flex items-center gap-2 rounded-xl border border-slate-200 bg-slate-50 px-3 py-2 text-sm">
            <FileText className="h-4 w-4 text-slate-500" aria-hidden="true" />
            <span className="min-w-0 flex-1 truncate">{file.name}</span>
            <button type="button" onClick={() => setFile(null)} className="text-slate-500 hover:text-slate-800" aria-label="Remove this file">
              <X className="h-4 w-4" aria-hidden="true" />
            </button>
          </div>
        ) : (
          <label className={buttonClasses({ variant: "secondary", size: "sm", className: "cursor-pointer" })}>
            {fileBusy ? <Loader2 className="h-4 w-4 animate-spin motion-reduce:animate-none" aria-hidden="true" /> : <Paperclip className="h-4 w-4" aria-hidden="true" />}
            {fileBusy ? "Uploading…" : editing && values.has_file ? "Replace the document" : "Add a receipt or document"}
            <input
              type="file"
              accept="image/jpeg,image/png,image/webp,application/pdf"
              className="sr-only"
              disabled={fileBusy}
              onChange={(e) => {
                void pick(e.target.files?.[0]);
                e.target.value = "";
              }}
            />
          </label>
        )}
        <p className="gf-hint">A photo of the receipt, invoice, cheque stub or bank slip, or a PDF up to 5MB. Only admins can open it.</p>
        <p role="status" aria-live="polite" className="text-sm text-rose-700">
          {fileMsg}
        </p>
      </div>

      {editing ? (
        <div>
          <label htmlFor={`${idp}-why`} className="gf-label">
            Why are you changing it?
          </label>
          <input id={`${idp}-why`} name="change_reason" required minLength={3} maxLength={300} placeholder="For example: wrong amount typed" className="gf-input" />
          <p className="gf-hint">Kept in the expense&apos;s history with your name.</p>
        </div>
      ) : null}

      <div className="flex flex-wrap gap-2">
        <SubmitButton pendingText="Saving…" disabled={fileBusy}>
          {editing ? "Save changes" : "Record expense"}
        </SubmitButton>
        {!editing ? (
          <SubmitButton name="and_another" value="1" variant="secondary" pendingText="Saving…" disabled={fileBusy}>
            Record and add another
          </SubmitButton>
        ) : null}
      </div>
    </form>
  );
}
