import { cookies } from "next/headers";
import { redirect } from "next/navigation";
import { getSupabaseServerClient } from "@/lib/supabase/server";
import { PageHeader } from "@/components/ui/page-header";
import { Alert } from "@/components/ui/alert";
import { DEFAULT_GATE_SETTINGS, GATE_DEVICE_COOKIE, GATE_SETTINGS_COLUMNS, type ApprovedGateDevice, type GateSettings } from "@/lib/learner-gate";
import { LEARN } from "@/lib/learn-guides";
import { GateScreen } from "./gate-screen";

// The learner gate register screen at the security post. Security accounts and admins only (gatePrefixes in
// route-access; learner_gate_* functions check again). It shows one learner at a time and never the day's list:
// only admins see the records (/admin/gate-register).

export const dynamic = "force-dynamic";

export default async function GatePage() {
  const supabase = getSupabaseServerClient();
  if (!supabase) return null;
  const {
    data: { user }
  } = await supabase.auth.getUser();
  if (!user) redirect("/admin/login?redirectTo=/admin/gate");
  const { data: profile } = await supabase.from("profiles").select("role, full_name").eq("id", user.id).maybeSingle();
  const role = String(profile?.role ?? "");
  if (role !== "security" && role !== "admin" && role !== "super_admin") redirect("/admin");

  const { data, error } = await supabase.from("learner_gate_settings").select(GATE_SETTINGS_COLUMNS).maybeSingle();
  const missing = Boolean(error && /relation|does not exist|schema cache/i.test(error.message));
  const settings: GateSettings = { ...DEFAULT_GATE_SETTINGS, ...((data ?? {}) as Partial<GateSettings>) };

  // Is this the device an admin approved? Only a device that holds a secret asks.
  const secret = cookies().get(GATE_DEVICE_COOKIE)?.value;
  let device: ApprovedGateDevice | null = null;
  let switchedOff = false;
  if (secret && !missing) {
    const res = await supabase.rpc("learner_gate_device_status", { p_device: secret });
    const j = (res.data ?? {}) as { approved?: boolean; name?: string; max_accuracy_m?: number };
    if (j.approved) device = { name: j.name ?? "Gate device", maxAccuracyM: Number(j.max_accuracy_m) || 50 };
    else switchedOff = !res.error;
  }

  return (
    <div className="space-y-5">
      <PageHeader
        eyebrow="Security post"
        title="Learner gate register"
        description="Sign learners in when they arrive and out when they leave. It only works inside the school compound."
        learn={LEARN.gateRegister}
      />
      {missing ? (
        <Alert tone="warning" title="Database update needed">
          The gate register needs its database update (20261218d_learner_gate_register.sql) before it can be used. Ask the person who looks after the
          website to run it.
        </Alert>
      ) : (
        <GateScreen settings={settings} operatorName={String(profile?.full_name ?? "")} device={device} switchedOff={switchedOff} />
      )}
    </div>
  );
}
