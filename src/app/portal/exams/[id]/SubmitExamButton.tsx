"use client";

import { useState } from "react";
import { Loader2, Send } from "lucide-react";
import { buttonClasses } from "@/components/ui/button";

// Two-step submit: the first tap asks for confirmation inline (no browser dialog, which would blur the window and
// count as leaving the page), the second tap hands the exam in with every answer still waiting on the device.
export default function SubmitExamButton({ onSubmit, busy }: { onSubmit: () => Promise<void>; busy: boolean }) {
  const [confirming, setConfirming] = useState(false);

  if (!confirming) {
    return (
      <button
        type="button"
        onClick={() => setConfirming(true)}
        className={buttonClasses({ size: "lg", className: "w-full sm:w-auto" })}
      >
        <Send className="h-5 w-5" aria-hidden="true" />
        Submit exam
      </button>
    );
  }

  return (
    <div className="flex w-full flex-col gap-3 sm:w-auto sm:items-end" role="group" aria-label="Confirm submission">
      <p className="text-sm font-medium text-slate-700">Are you sure? You can&apos;t change answers after submitting.</p>
      <div className="flex flex-col-reverse gap-2 sm:flex-row">
        <button
          type="button"
          onClick={() => setConfirming(false)}
          disabled={busy}
          className={buttonClasses({ variant: "secondary", size: "lg" })}
        >
          Keep working
        </button>
        <button
          type="button"
          onClick={() => void onSubmit()}
          disabled={busy}
          aria-busy={busy}
          className={buttonClasses({ variant: "primary", size: "lg" })}
        >
          {busy ? <Loader2 className="h-5 w-5 animate-spin motion-reduce:animate-none" aria-hidden="true" /> : null}
          {busy ? "Submitting…" : "Yes, submit"}
        </button>
      </div>
    </div>
  );
}
