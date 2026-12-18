"use client";

import { useState } from "react";
import { LearnerPanel } from "@/app/admin/gate/gate-screen";
import { DEFAULT_GATE_SETTINGS } from "@/lib/learner-gate";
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

export default function GatePreview() {
  const [last, setLast] = useState("");
  return (
    <div className="mx-auto max-w-xl space-y-6 p-4">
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
