"use client";

import { useId, useMemo, useRef, useState } from "react";
import { AlertTriangle, Wand2 } from "lucide-react";
import { commentWarnings, type CommentFacts } from "@/lib/comment-checks";

const textarea =
  "w-full min-h-[5.5rem] rounded-lg border border-slate-300 bg-white px-3 py-2 text-sm text-slate-900 shadow-sm outline-none transition focus:border-brand-green-500 focus:ring-4 focus:ring-brand-green-500/15 disabled:bg-slate-50 disabled:text-slate-500";

/**
 * One comment box. Checks the wording against the learner's term record as the teacher types (never blocks
 * saving), and can put the suggested wording in. `sameAsOthers` counts other learners with the same saved comment;
 * it only applies while the text is still the saved text.
 */
export default function CommentField({
  name,
  label,
  learner,
  defaultValue,
  facts,
  suggestion,
  sameAsOthers,
  line,
  disabled = false
}: {
  name: string;
  label: string;
  /** Read out with the label, so each box names the learner it belongs to. */
  learner: string;
  defaultValue: string;
  facts: CommentFacts;
  suggestion?: string;
  sameAsOthers: number;
  line: "class_teacher" | "head";
  disabled?: boolean;
}) {
  const id = useId();
  const box = useRef<HTMLTextAreaElement>(null);
  const [text, setText] = useState(defaultValue);
  const warnings = useMemo(
    () => (disabled ? [] : commentWarnings(text, facts, text.trim() === defaultValue.trim() ? sameAsOthers : 0, line)),
    [text, facts, sameAsOthers, defaultValue, disabled, line]
  );

  const useSuggestion = () => {
    if (!suggestion) return;
    if (text.trim() && !window.confirm("Replace what is written here with the suggested wording? You can edit it afterwards.")) return;
    setText(suggestion);
    // Filling the box isn't typing: tell the form so the unsaved-changes warning knows.
    box.current?.dispatchEvent(new Event("input", { bubbles: true }));
  };

  return (
    <div>
      <div className="mb-1 flex items-center justify-between gap-2">
        <label htmlFor={id} className="text-xs font-semibold text-slate-600">
          {label}
          <span className="sr-only"> for {learner}</span>
        </label>
        {suggestion && !disabled ? (
          <button
            type="button"
            onClick={useSuggestion}
            aria-label={`Suggest a comment for ${learner}`}
            className="inline-flex items-center gap-1 rounded-md px-1.5 py-0.5 text-xs font-semibold text-brand-green-700 hover:bg-brand-green-50"
          >
            <Wand2 className="h-3.5 w-3.5" aria-hidden="true" />
            Suggest
          </button>
        ) : null}
      </div>
      <textarea
        ref={box}
        id={id}
        name={name}
        className={textarea}
        value={text}
        onChange={(e) => setText(e.target.value)}
        maxLength={600}
        disabled={disabled}
        aria-describedby={warnings.length ? `${id}-warn` : undefined}
      />
      <div className="mt-1 flex justify-between gap-2 text-[11px] text-slate-400">
        <span aria-live="polite" id={`${id}-warn`} className="space-y-0.5">
          {warnings.map((w) => (
            <span key={w.key} className="flex items-start gap-1 text-brand-gold-800">
              <AlertTriangle className="mt-0.5 h-3 w-3 shrink-0" aria-hidden="true" />
              {w.text}
            </span>
          ))}
        </span>
        {!disabled ? <span className="shrink-0 tabular-nums">{text.length}/600</span> : null}
      </div>
    </div>
  );
}
