import { getSupabaseServerClient } from "@/lib/supabase/server";
import UrlToast from "@/components/url-toast";
import { PageHeader } from "@/components/ui/page-header";
import { Card, CardBody } from "@/components/ui/card";
import { LEARN } from "@/lib/learn-guides";
import { lagosDateOf } from "@/lib/expenses";
import { ExpenseForm } from "../expense-form";

type Option = { id: string; name: string };

export default async function AdminNewExpensePage({ searchParams }: { searchParams: { paid_from?: string } }) {
  const supabase = getSupabaseServerClient();
  if (!supabase) return null;

  const [{ data: categories }, { data: terms }] = await Promise.all([
    supabase.from("expense_categories").select("id, name").order("name", { ascending: true }),
    supabase.from("academic_terms").select("id, name, academic_years(name)").order("starts_on", { ascending: false })
  ]);
  const termOptions: Option[] = ((terms ?? []) as unknown as Array<{ id: string; name: string; academic_years: { name: string } | null }>).map((t) => ({
    id: t.id,
    name: t.academic_years?.name ? `${t.academic_years.name} · ${t.name}` : t.name
  }));
  const paidFrom = searchParams.paid_from === "bank" || searchParams.paid_from === "cash" ? searchParams.paid_from : null;

  return (
    <div className="space-y-6">
      <UrlToast />
      <PageHeader
        learn={LEARN.expenses}
        back={{ href: "/admin/finance/expenses", label: "Back to expenses" }}
        eyebrow="Finance"
        title={paidFrom === "cash" ? "New cash expense" : paidFrom === "bank" ? "New bank expense" : "New expense"}
        description="Money the school has already spent. Staff asking for money use Spending requests instead; those become expenses by themselves when they close."
      />
      <Card>
        <CardBody>
          <ExpenseForm
            values={{
              paid_from: paidFrom,
              method: null,
              cheque_number: null,
              category_id: null,
              description: null,
              vendor_name: null,
              remarks: null,
              reference: null,
              currency: "NGN",
              amount: null,
              spent_on: lagosDateOf(new Date().toISOString()),
              spent_time: "12:00",
              academic_term_id: null,
              has_file: false
            }}
            categories={(categories ?? []) as Option[]}
            terms={termOptions}
            returnTo={`/admin/finance/expenses/new${paidFrom ? `?paid_from=${paidFrom}` : ""}`}
          />
        </CardBody>
      </Card>
    </div>
  );
}
