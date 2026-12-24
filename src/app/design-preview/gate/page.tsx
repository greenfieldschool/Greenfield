"use client";

import { useState } from "react";
import { ApproveDevice, LearnerPanel, LocationChip } from "@/app/admin/gate/gate-screen";
import { GateDeviceCard } from "@/app/admin/gate-register/settings/gate-device-card";
import { DEFAULT_GATE_SETTINGS, type GateDeviceRow } from "@/lib/learner-gate";
import type { GateMatch } from "@/app/admin/gate/actions";

// Preview of the gate screen's learner panel with sample learners (no database). Development only (layout).
const SAMPLE: GateMatch[] = [
  {
    student_id: "a",
    name: "Bola Adeyemi",
    class_name: "YEAR 4",
    level: "primary",
    admission_number: "GRE/2025/123",
    photo_url: null,
    signed_in_at: new Date(Date.now() - 6 * 3600000).toISOString(),
    signed_out_at: null,
    guardians: [
      { name: "Mrs Funke Adeyemi", relationship: "mother" },
      { name: "Mr Tunde Adeyemi", relationship: "father" }
    ]
  },
  {
    student_id: "b",
    name: "Ada Okafor",
    class_name: "JSS 2",
    level: "secondary",
    admission_number: "GRE/2026/123",
    photo_url: null,
    signed_in_at: null,
    signed_out_at: null,
    guardians: []
  }
];

const DEVICE: GateDeviceRow = {
  id: "d",
  name: "Security post iPad",
  max_accuracy_m: 100,
  code_expires_at: null,
  approved_by_name: "Mrs Okoro",
  paired_at: "2026-12-24T07:10:00Z",
  paired_by_name: "Musa Ibrahim",
  last_used_at: "2026-12-24T07:32:00Z",
  last_accuracy_m: 65
};
const READING = { kind: "ok" as const, reading: { lat: 0, lng: 0, accuracy: 65, at: 0 } };

export default function GatePreview() {
  const [last, setLast] = useState("");
  return (
    <div className="mx-auto max-w-xl space-y-6 p-4">
      <LocationChip loc={READING} device={{ name: "Security post iPad", maxAccuracyM: 100 }} onRetry={() => setLast("retry")} />
      <ApproveDevice onApproved={(d) => setLast(JSON.stringify(d))} />
      <GateDeviceCard device={null} waiting={null} />
      <GateDeviceCard device={DEVICE} waiting={null} />
      {SAMPLE.map((m) => (
        <LearnerPanel
          key={m.student_id}
          m={m}
          settings={DEFAULT_GATE_SETTINGS}
          today="2026-12-17"
          nowTime={m.signed_in_at ? "13:40" : "08:20"}
          pending={false}
          onCancel={() => setLast("cancel")}
          onSubmit={(x) => setLast(JSON.stringify(x))}
        />
      ))}
      <p className="text-xs text-slate-500" data-testid="last">
        {last}
      </p>
    </div>
  );
}
