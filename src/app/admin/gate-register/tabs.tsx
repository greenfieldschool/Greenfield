import { LinkTabs } from "@/components/ui/tabs";
import { Alert } from "@/components/ui/alert";

export type GateTab = "day" | "report" | "settings";

export function GateRegisterTabs({ active }: { active: GateTab }) {
  return (
    <LinkTabs
      className="print:hidden"
      active={active}
      tabs={[
        { key: "day", label: "Day register", href: "/admin/gate-register" },
        { key: "report", label: "Report", href: "/admin/gate-register/report" },
        { key: "settings", label: "Times & log", href: "/admin/gate-register/settings" }
      ]}
    />
  );
}

export function GateMissingUpdate() {
  return (
    <Alert tone="warning" title="Database update needed">
      The learner gate register needs its database update (20261218d_learner_gate_register.sql) before it can be used. Ask the person who looks after
      the website to run it.
    </Alert>
  );
}

export function isMissingTable(message: string | undefined | null) {
  return Boolean(message && /relation .* does not exist|schema cache|could not find the table/i.test(message));
}
