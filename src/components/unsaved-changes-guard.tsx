"use client";

import { useEffect, useState } from "react";

const LEAVE_MESSAGE = "Leave this page? Your changes haven't been saved and will be lost.";

/**
 * While `active`, asks before following a link away from the page, including the app's own client-side links, which
 * skip beforeunload. Same-page anchors, new tabs and downloads are left alone.
 */
export function useLinkLeaveWarning(active: boolean, message = LEAVE_MESSAGE) {
  useEffect(() => {
    if (!active) return;
    // Capture on the document runs before the link's own handler (and before Next's router).
    const onClick = (e: MouseEvent) => {
      if (e.defaultPrevented || e.button !== 0 || e.metaKey || e.ctrlKey || e.shiftKey || e.altKey) return;
      const a = (e.target as Element | null)?.closest?.("a[href]") as HTMLAnchorElement | null;
      if (!a || a.target === "_blank" || a.hasAttribute("download")) return;
      const url = new URL(a.href, window.location.href);
      if (url.origin === window.location.origin && url.pathname === window.location.pathname && url.search === window.location.search) return;
      if (!window.confirm(message)) {
        e.preventDefault();
        e.stopPropagation();
      }
    };
    document.addEventListener("click", onClick, true);
    return () => document.removeEventListener("click", onClick, true);
  }, [active, message]);
}

/** While `active`, warns before the page is left: closing or reloading the tab, or following a link. */
export function useLeaveWarning(active: boolean, message = LEAVE_MESSAGE) {
  useLinkLeaveWarning(active, message);
  useEffect(() => {
    if (!active) return;
    const onUnload = (e: BeforeUnloadEvent) => {
      e.preventDefault();
      e.returnValue = "";
    };
    window.addEventListener("beforeunload", onUnload);
    return () => window.removeEventListener("beforeunload", onUnload);
  }, [active]);
}

/**
 * Warns before leaving a form with unsaved edits, and says so beside the save button. Any typing in the form (or an
 * `input` event a component sends after filling a box itself) counts as an edit; submitting the form clears it.
 * Other forms marked `data-save-first` (e.g. "Submit as final") are stopped while there are unsaved edits, because
 * they would act on the saved values and drop what was typed.
 */
export default function UnsavedChangesGuard({
  formId,
  message = "Unsaved changes",
  saveFirst = "Save your changes first. This button works on what is saved, so anything typed but not saved would be lost."
}: {
  formId: string;
  message?: string;
  saveFirst?: string;
}) {
  const [dirty, setDirty] = useState(false);
  useLeaveWarning(dirty);

  useEffect(() => {
    const form = document.getElementById(formId);
    if (!form) return;
    const onInput = () => setDirty(true);
    const onSubmit = () => setDirty(false);
    form.addEventListener("input", onInput);
    form.addEventListener("submit", onSubmit);
    return () => {
      form.removeEventListener("input", onInput);
      form.removeEventListener("submit", onSubmit);
    };
  }, [formId]);

  useEffect(() => {
    if (!dirty) return;
    const stop = (e: Event) => {
      e.preventDefault();
      e.stopPropagation();
      window.alert(saveFirst);
    };
    // The click is caught first, so a button that asks "Are you sure?" doesn't ask before being refused.
    const onClick = (e: MouseEvent) => {
      const button = (e.target as Element | null)?.closest?.("button, input[type=submit]") as HTMLButtonElement | null;
      if (!button || button.type !== "submit" || button.form?.id === formId || !button.form?.matches("[data-save-first]")) return;
      stop(e);
    };
    // A form sent another way (Enter in a box).
    const onSubmit = (e: SubmitEvent) => {
      const target = e.target as HTMLElement | null;
      if (!target || target.id === formId || !target.matches?.("[data-save-first]")) return;
      stop(e);
    };
    document.addEventListener("click", onClick, true);
    document.addEventListener("submit", onSubmit, true);
    return () => {
      document.removeEventListener("click", onClick, true);
      document.removeEventListener("submit", onSubmit, true);
    };
  }, [dirty, formId, saveFirst]);

  return (
    <span role="status" className="text-sm font-medium text-brand-gold-800">
      {dirty ? message : ""}
    </span>
  );
}
