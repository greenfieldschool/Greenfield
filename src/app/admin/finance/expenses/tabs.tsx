import { LinkTabs } from "@/components/ui/tabs";

export function ExpenseTabs({ active, query = "" }: { active: "all" | "bank" | "cash" | "cash-book"; query?: string }) {
  return (
    <LinkTabs
      active={active}
      tabs={[
        { key: "all", label: "All expenses", href: `/admin/finance/expenses${query}` },
        { key: "bank", label: "Bank", href: `/admin/finance/expenses${query ? `${query}&` : "?"}paid=bank` },
        { key: "cash", label: "Cash", href: `/admin/finance/expenses${query ? `${query}&` : "?"}paid=cash` },
        { key: "cash-book", label: "Cash book", href: "/admin/finance/expenses/cash-book" }
      ]}
    />
  );
}
