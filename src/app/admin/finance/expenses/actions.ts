"use server";

import { redirect } from "next/navigation";
import { revalidatePath } from "next/cache";
import { getSupabaseServerClient } from "@/lib/supabase/server";
import { lagosLocalToDate, toastUrl } from "../_components/finance-server";

const LIST = "/admin/finance/expenses";

const str = (fd: FormData, k: string) => String(fd.get(k) ?? "").trim();

function go(path: string, message: string, type: "success" | "error" = "error"): never {
  redirect(toastUrl(path, message, type));
}

/** Only paths back into the expenses pages. */
function safeBack(raw: string, fallback: string) {
  return raw.startsWith("/admin/finance/expenses") && !raw.includes("//") ? raw : fallback;
}

function friendly(message: string) {
  if (/Could not find the function|does not exist|schema cache/i.test(message)) {
    return "The expenses need a database update first. Ask the person who looks after the website to run it.";
  }
  if (/permission denied|row-level security/i.test(message)) return "Only admins can record or change expenses.";
  return message.replace(/^.*?ERROR:\s*/i, "") || "Something went wrong. Please try again.";
}

/** New expense, or a change to one (with a reason). */
export async function saveExpenseAction(fd: FormData) {
  const id = str(fd, "id");
  const back = safeBack(str(fd, "return_to"), id ? `${LIST}/${id}` : `${LIST}/new`);
  const supabase = getSupabaseServerClient();
  if (!supabase) go(back, "The database isn't connected.");

  const day = str(fd, "spent_on");
  if (!/^\d{4}-\d{2}-\d{2}$/.test(day)) go(back, "Enter the date the money was spent.");
  const time = /^\d{2}:\d{2}$/.test(str(fd, "spent_time")) ? str(fd, "spent_time") : "12:00";
  const spentAt = lagosLocalToDate(`${day}T${time}`);
  if (!spentAt) go(back, "Enter a valid date.");

  const amount = Number(str(fd, "amount").replace(/,/g, ""));
  if (!Number.isFinite(amount) || amount <= 0) go(back, "Enter an amount greater than zero.");

  const payload = {
    paid_from: str(fd, "paid_from"),
    method: str(fd, "method"),
    cheque_number: str(fd, "cheque_number"),
    category_id: str(fd, "category_id"),
    description: str(fd, "description"),
    vendor_name: str(fd, "vendor_name"),
    remarks: str(fd, "remarks"),
    reference: str(fd, "reference"),
    currency: str(fd, "currency") || "NGN",
    amount,
    spent_at: spentAt.toISOString(),
    academic_term_id: str(fd, "academic_term_id"),
    attachment_path: str(fd, "attachment_path")
  };

  const { data, error } = await supabase.rpc("finance_save_expense", {
    p_id: id || null,
    p: payload,
    p_reason: str(fd, "change_reason") || null
  });
  if (error) go(back, friendly(error.message));

  revalidatePath(LIST);
  const savedId = typeof data === "string" ? data : id;
  if (id) go(`${LIST}/${id}`, "Changes saved. The expense's history shows what changed and why.", "success");
  if (str(fd, "and_another") === "1") {
    go(`${LIST}/new?paid_from=${encodeURIComponent(payload.paid_from)}`, "Expense recorded. Add the next one.", "success");
  }
  go(savedId ? `${LIST}/${savedId}` : LIST, "Expense recorded.", "success");
}

export async function voidExpenseFromPageAction(fd: FormData) {
  const id = str(fd, "id");
  const back = `${LIST}/${id}`;
  const supabase = getSupabaseServerClient();
  if (!supabase) go(back, "The database isn't connected.");
  if (!str(fd, "reason")) go(back, "Choose why this expense is being voided.");
  const { error } = await supabase.rpc("finance_void_expense", { p_id: id, p_reason: str(fd, "reason"), p_note: str(fd, "note") || null });
  if (error) go(back, friendly(error.message));
  revalidatePath(LIST);
  go(back, "Expense voided. It stays on record, marked as a mistake, and no longer counts in the totals.", "success");
}

export async function saveCashEntryAction(fd: FormData) {
  const back = `${LIST}/cash-book`;
  const supabase = getSupabaseServerClient();
  if (!supabase) go(back, "The database isn't connected.");
  const amount = Number(str(fd, "amount").replace(/,/g, ""));
  if (!Number.isFinite(amount) || amount < 0) go(back, "Enter the amount.");
  const { error } = await supabase.rpc("finance_cash_entry_save", {
    p_kind: str(fd, "kind"),
    p_date: str(fd, "entry_date"),
    p_amount: amount,
    p_note: str(fd, "note") || null
  });
  if (error) go(back, friendly(error.message));
  revalidatePath(back);
  go(back, "Added to the cash book.", "success");
}

export async function voidCashEntryAction(fd: FormData) {
  const back = `${LIST}/cash-book`;
  const supabase = getSupabaseServerClient();
  if (!supabase) go(back, "The database isn't connected.");
  const { error } = await supabase.rpc("finance_cash_entry_void", { p_id: str(fd, "id"), p_reason: str(fd, "reason") });
  if (error) go(back, friendly(error.message));
  revalidatePath(back);
  go(back, "Entry removed from the book. It stays on record with your reason.", "success");
}
