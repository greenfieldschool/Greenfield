import Link from "next/link";
import { PenLine } from "lucide-react";
import { getSupabaseServerClient } from "@/lib/supabase/server";
import UrlToast from "@/components/url-toast";
import SubmitButton from "@/components/submit-button";
import AutoSubmitSelect from "@/components/auto-submit-select";
import { PageHeader } from "@/components/ui/page-header";
import { Card, CardHeader } from "@/components/ui/card";
import { Alert } from "@/components/ui/alert";
import { Badge } from "@/components/ui/badge";
import { EmptyState } from "@/components/ui/empty-state";
import { LEARN } from "@/lib/learn-guides";
import { formatLagosDate } from "@/lib/lagos-dates";
import { sectionLabel } from "@/lib/result-display";
import { signResults, withdrawSignature } from "./actions";

// Sign results (migration 20261210_result_signing.sql): class teachers sign their classes, and each class's Head
// Teacher / Principal signs the head's line, for a whole term in one go. Results must be final first (every subject
// sheet submitted, or published). If they change afterwards the signature is removed and must be given again.

type MineRow = {
  class_id: string;
  class_name: string;
  section: string;
  line: "class_teacher" | "head";
  title: string;
  is_final: boolean;
  subjects_total: number;
  subjects_submitted: number;
  published: boolean;
  signoff_id: string | null;
  signed_by_me: boolean | null;
  signed_name: string | null;
  signed_at: string | null;
  last_ended_reason: string | null;
  last_ended_at: string | null;
};

type OverviewRow = {
  class_id: string;
  class_name: string;
  section: string;
  is_final: boolean;
  class_teacher_names: string | null;
  class_teacher_signoff_id: string | null;
  class_teacher_signed_name: string | null;
  class_teacher_signed_at: string | null;
  head_title: string;
  head_name: string | null;
  head_signoff_id: string | null;
  head_signed_name: string | null;
  head_signed_at: string | null;
};

function str(v: string | string[] | undefined) {
  return (Array.isArray(v) ? v[0] : v)?.trim() ?? "";
}

export default async function SignResultsPage({ searchParams }: { searchParams?: Promise<Record<string, string | string[] | undefined>> }) {
  const supabase = getSupabaseServerClient();
  if (!supabase) return null;
  const sp = (await searchParams) ?? {};

  const {
    data: { user }
  } = await supabase.auth.getUser();
  const [{ data: me }, { data: terms }, { data: years }, { data: sigData }] = await Promise.all([
    user ? supabase.from("profiles").select("role").eq("id", user.id).maybeSingle() : Promise.resolve({ data: null }),
    supabase.from("academic_terms").select("id, name, academic_year_id, is_active").order("starts_on", { ascending: false }),
    supabase.from("academic_years").select("id, name"),
    user ? supabase.from("staff_signatures").select("signature, signed_name").eq("user_id", user.id).maybeSingle() : Promise.resolve({ data: null })
  ]);
  const role = (me as { role?: string } | null)?.role ?? null;
  const isAdmin = role === "admin" || role === "super_admin";
  const yearName = new Map(((years ?? []) as Array<{ id: string; name: string }>).map((y) => [y.id, y.name] as const));
  const termRows = (terms ?? []) as Array<{ id: string; name: string; academic_year_id: string; is_active: boolean }>;
  const wanted = str(sp.term_id);
  const termId = termRows.some((t) => t.id === wanted) ? wanted : (termRows.find((t) => t.is_active)?.id ?? termRows[0]?.id ?? "");
  const termLabel = (t: (typeof termRows)[number]) => [yearName.get(t.academic_year_id), t.name].filter(Boolean).join(" · ");
  const signature = sigData as { signature: string; signed_name: string } | null;

  const [mineRes, overviewRes] = await Promise.all([
    termId ? supabase.rpc("my_result_signing", { p_term: termId }) : Promise.resolve({ data: [], error: null }),
    termId && isAdmin ? supabase.rpc("result_signing_overview", { p_term: termId }) : Promise.resolve({ data: [], error: null })
  ]);
  const missing = mineRes.error && /could not find the function|does not exist|schema cache/i.test(mineRes.error.message);
  const mine = (mineRes.data ?? []) as MineRow[];
  const overview = (overviewRes.data ?? []) as OverviewRow[];
  // How many learners have each comment (a check, not a rule: signing doesn't need them). Missing before the
  // 20261212 update is run, then simply not shown.
  const countIds = Array.from(new Set([...mine.map((r) => r.class_id), ...overview.map((o) => o.class_id)]));
  const { data: countData } = countIds.length
    ? await supabase.rpc("result_comment_counts", { p_term: termId, p_classes: countIds })
    : { data: [] };
  const commentCounts = new Map(((countData ?? []) as CommentCount[]).map((c) => [c.class_id, c] as const));
  const headTitleOf = new Map(overview.map((o) => [o.class_id, o.head_title] as const));
  const groups = [
    { key: "class_teacher" as const, title: "As Class Teacher", rows: mine.filter((r) => r.line === "class_teacher") },
    ...Array.from(new Set(mine.filter((r) => r.line === "head").map((r) => r.title))).map((title) => ({
      key: "head" as const,
      title: `As ${title}`,
      rows: mine.filter((r) => r.line === "head" && r.title === title)
    }))
  ].filter((g) => g.rows.length);

  return (
    <div className="space-y-6">
      <UrlToast />
      <PageHeader
        learn={LEARN.signing}
        eyebrow="Result management"
        title="Sign results"
        description="Sign a whole class's report cards and certificates for the term in one go. Your saved signature is printed on every one of them. Results must be final first: every subject sheet submitted, or the results published."
      />

      <form action="/admin/academics/signing" className="max-w-sm">
        <label htmlFor="term_id" className="gf-label">
          Term
        </label>
        <AutoSubmitSelect id="term_id" name="term_id" defaultValue={termId} className="gf-select">
          {termRows.map((t) => (
            <option key={t.id} value={t.id}>
              {termLabel(t)}
            </option>
          ))}
        </AutoSubmitSelect>
        <noscript>
          <button type="submit" className="mt-2 text-sm font-semibold text-brand-green-700">
            Show
          </button>
        </noscript>
      </form>

      {missing ? (
        <Alert tone="warning" title="Needs a database update">
          Ask the school&apos;s IT person to run the result signing updates in Supabase, in order: 20261210_result_signing.sql,
          20261211_report_card_viewers.sql and 20261212_report_comment_log.sql.
        </Alert>
      ) : mineRes.error ? (
        <Alert tone="danger" title="Couldn't load your classes">
          {mineRes.error.message}
        </Alert>
      ) : null}

      {signature ? (
        <Card>
          <div className="flex flex-col gap-3 px-5 py-4 sm:flex-row sm:items-center sm:justify-between">
            <div>
              <div className="text-xs font-semibold uppercase tracking-wide text-slate-500">Your signature</div>
              {/* eslint-disable-next-line @next/next/no-img-element */}
              <img src={signature.signature} alt={`Signature of ${signature.signed_name}`} className="mt-1 h-12 max-w-[16rem] object-contain object-left" />
              <div className="border-t border-dotted border-slate-400 pt-0.5 text-sm font-medium text-slate-700">{signature.signed_name}</div>
              <p className="mt-2 max-w-prose text-xs text-slate-500">
                Before you sign, use &quot;Preview report cards&quot; and &quot;Preview certificates&quot; beside a class to see the finished copies with
                this signature in place. Previews are marked &quot;Preview · not signed&quot; and can&apos;t be printed.
              </p>
            </div>
            <Link href="/admin/profile#signature" className="gf-link text-sm font-semibold">
              Change it on My profile
            </Link>
          </div>
        </Card>
      ) : (
        <Alert tone="warning" title="Save your signature first">
          You sign with the signature saved on your profile, and it is reused every time.{" "}
          <Link href="/admin/profile#signature" className="font-semibold underline">
            Draw or upload it on My profile
          </Link>
          .
        </Alert>
      )}

      {groups.map((g, gi) => {
        const formId = `sign-${gi}`;
        const ready = g.rows.filter((r) => r.is_final && !r.signoff_id);
        return (
          <Card key={`${g.key}:${g.title}`}>
            <CardHeader
              title={g.title}
              description={
                ready.length
                  ? `${ready.length} class${ready.length === 1 ? " is" : "es are"} ready to sign. Untick any you don't want to sign now.`
                  : "Nothing to sign right now."
              }
            />
            <ul className="divide-y divide-slate-100">
              {g.rows.map((r) => (
                <li key={`${r.class_id}:${r.line}`} id={`class-${r.class_id}`} className="scroll-mt-24 px-5 py-3">
                  <div className="flex flex-col gap-2 sm:flex-row sm:items-start sm:justify-between">
                    <label className="flex min-w-0 items-start gap-3">
                      {r.is_final && !r.signoff_id ? (
                        <input
                          type="checkbox"
                          form={formId}
                          name="class_id"
                          value={r.class_id}
                          defaultChecked
                          disabled={!signature}
                          className="mt-0.5 h-4 w-4 rounded border-slate-300 text-brand-green-700"
                        />
                      ) : (
                        <span className="mt-0.5 h-4 w-4 shrink-0" aria-hidden="true" />
                      )}
                      <span className="min-w-0">
                        <span className="block font-semibold text-slate-900">{r.class_name}</span>
                        <span className="block text-xs text-slate-500">{sectionLabel(r.section)}</span>
                      </span>
                    </label>
                    <div className="text-sm sm:text-right">
                      <Status row={r} />
                      <CommentsNote counts={commentCounts.get(r.class_id)} line={r.line} headTitle={r.line === "head" ? r.title : (headTitleOf.get(r.class_id) ?? "Head")} />
                      {/* Check before signing: the finished report cards and certificates with your saved signature in place
                          (marked "Preview · not signed", no Print button), and, where you write them, the comments. */}
                      <span className="mt-1 flex flex-wrap gap-x-3 gap-y-1 text-xs font-semibold sm:justify-end">
                        <a
                          href={`/admin/academics/reports/print?class_id=${r.class_id}&term_id=${termId}${r.signoff_id ? "" : `&preview=${r.line}`}`}
                          className="gf-link"
                        >
                          {r.signoff_id ? "Read the report cards" : "Preview report cards"}
                        </a>
                        <a
                          href={`/admin/academics/reports/certificates?class_id=${r.class_id}&term_id=${termId}${r.signoff_id ? "" : `&preview=${r.line}`}`}
                          className="gf-link"
                        >
                          {r.signoff_id ? "Certificates" : "Preview certificates"}
                        </a>
                        {r.line === "class_teacher" || isAdmin ? (
                          <a href={`/admin/academics/reports/comments?class_id=${r.class_id}&term_id=${termId}`} className="gf-link">
                            Comments
                          </a>
                        ) : null}
                      </span>
                    </div>
                  </div>
                  {r.signoff_id && r.signed_by_me ? (
                    <details className="ml-7 mt-2">
                      <summary className="cursor-pointer text-xs font-semibold text-red-700">Take my signature back</summary>
                      <form action={withdrawSignature} className="mt-2 flex flex-col gap-2 sm:flex-row sm:items-end">
                        <input type="hidden" name="term_id" value={termId} />
                        <input type="hidden" name="signoff_id" value={r.signoff_id} />
                        <div className="flex-1">
                          <label htmlFor={`reason-${r.signoff_id}`} className="gf-label">
                            Why?
                          </label>
                          <input id={`reason-${r.signoff_id}`} name="reason" required minLength={3} maxLength={200} className="gf-input" placeholder="e.g. Signed the wrong class" />
                        </div>
                        <SubmitButton variant="secondary" size="sm">
                          Take back
                        </SubmitButton>
                      </form>
                    </details>
                  ) : null}
                </li>
              ))}
            </ul>
            {ready.length ? (
              <form id={formId} action={signResults} className="flex flex-wrap items-center justify-end gap-3 border-t border-slate-100 bg-slate-50/60 px-5 py-3.5">
                <input type="hidden" name="term_id" value={termId} />
                <input type="hidden" name="line" value={g.key} />
                <span className="text-xs text-slate-500">Your signature goes on every report card and certificate in the ticked classes.</span>
                <SubmitButton disabled={!signature} pendingText="Signing…">
                  Sign the ticked classes
                </SubmitButton>
              </form>
            ) : null}
          </Card>
        );
      })}

      {!missing && !mineRes.error && !groups.length ? (
        <Card>
          <EmptyState
            icon={PenLine}
            title="No classes for you to sign"
            description={
              isAdmin
                ? "You sign a class when you are its class teacher (Teacher assignments) or its Head Teacher or Principal (Settings → Results and certificates)."
                : "You sign a class when you are its class teacher, or when an admin makes you its Head Teacher or Principal."
            }
          />
        </Card>
      ) : null}

      {isAdmin && overview.length ? (
        <Card>
          <CardHeader
            title="Every class this term"
            description="Who should sign each line and who has. Only the person on the line can sign it; an admin can take a signature back."
            action={
              <Link href="/admin/settings/results-and-certificates" className="gf-link text-sm font-semibold">
                Choose who signs
              </Link>
            }
          />
          <div className="gf-table-wrap">
            <table className="gf-table">
              <thead>
                <tr>
                  <th>Class</th>
                  <th>Results</th>
                  <th>Class Teacher</th>
                  <th>Head Teacher / Principal</th>
                </tr>
              </thead>
              <tbody>
                {overview.map((o) => (
                  <tr key={o.class_id}>
                    <td>
                      <a href={`/admin/academics/reports?class_id=${o.class_id}&term_id=${termId}`} className="font-semibold text-slate-900 hover:underline">
                        {o.class_name}
                      </a>
                      <div className="text-xs text-slate-500">{sectionLabel(o.section)}</div>
                    </td>
                    <td>
                      {o.is_final ? <Badge tone="green">Final</Badge> : <Badge tone="slate">Not final</Badge>}
                      <CommentsNote counts={commentCounts.get(o.class_id)} line="head" headTitle={o.head_title ?? "Head"} />
                    </td>
                    <td>
                      <LineCell
                        who={o.class_teacher_names}
                        signedName={o.class_teacher_signed_name}
                        signedAt={o.class_teacher_signed_at}
                        signoffId={o.class_teacher_signoff_id}
                        termId={termId}
                        nobody="No class teacher"
                      />
                    </td>
                    <td>
                      <LineCell
                        who={o.head_name ? `${o.head_name} (${o.head_title})` : null}
                        signedName={o.head_signed_name}
                        signedAt={o.head_signed_at}
                        signoffId={o.head_signoff_id}
                        termId={termId}
                        nobody="Nobody chosen"
                      />
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        </Card>
      ) : null}
    </div>
  );
}

type CommentCount = { class_id: string; learners: number; class_teacher_done: number; head_done: number };

/** Comments still missing for the class. The head signs over both comments, the class teacher over theirs. */
function CommentsNote({ counts: c, line, headTitle }: { counts?: CommentCount; line: "class_teacher" | "head"; headTitle: string }) {
  if (!c || !c.learners) return null;
  const missingCt = c.learners - c.class_teacher_done;
  const missingHead = c.learners - c.head_done;
  const parts = [
    missingCt ? `${missingCt} without a Class Teacher's comment` : null,
    line === "head" && missingHead ? `${missingHead} without a ${headTitle}'s comment` : null
  ].filter(Boolean);
  if (!parts.length) return <span className="mt-1 block text-xs text-slate-500">Comments written for all {c.learners} learners</span>;
  return (
    <span className="mt-1 block text-xs text-brand-gold-800">
      Comments: {parts.join(" · ")} (of {c.learners})
    </span>
  );
}

function Status({ row: r }: { row: MineRow }) {
  if (r.signoff_id) {
    return (
      <span className="text-slate-700">
        <Badge tone="green">Signed</Badge>{" "}
        {r.signed_by_me ? "by you" : `by ${r.signed_name ?? "someone else"}`}
        {r.signed_at ? ` on ${formatLagosDate(r.signed_at)}` : ""}
      </span>
    );
  }
  const lapsed = r.last_ended_reason ? (
    <span className="block text-xs text-brand-gold-800">
      Earlier signature removed{r.last_ended_at ? ` on ${formatLagosDate(r.last_ended_at)}` : ""}: {r.last_ended_reason.replace(/^Taken back: /, "taken back, ")}.
    </span>
  ) : null;
  if (r.is_final) {
    return (
      <span className="text-slate-700">
        <Badge tone="gold">Ready to sign</Badge>
        {lapsed}
      </span>
    );
  }
  return (
    <span className="text-slate-600">
      <Badge tone="slate">Not final yet</Badge>{" "}
      {r.subjects_total ? `${r.subjects_submitted} of ${r.subjects_total} subjects submitted` : "No subjects yet"}
      {lapsed}
    </span>
  );
}

function LineCell({
  who,
  signedName,
  signedAt,
  signoffId,
  termId,
  nobody
}: {
  who: string | null;
  signedName: string | null;
  signedAt: string | null;
  signoffId: string | null;
  termId: string;
  nobody: string;
}) {
  if (signoffId) {
    return (
      <div className="space-y-1">
        <div>
          <Badge tone="green">Signed</Badge> <span className="text-slate-700">{signedName}</span>
        </div>
        {signedAt ? <div className="text-xs text-slate-500">{formatLagosDate(signedAt)}</div> : null}
        <details>
          <summary className="cursor-pointer text-xs font-semibold text-red-700">Take back</summary>
          <form action={withdrawSignature} className="mt-1 flex gap-2">
            <input type="hidden" name="term_id" value={termId} />
            <input type="hidden" name="signoff_id" value={signoffId} />
            <label htmlFor={`r-${signoffId}`} className="sr-only">
              Why?
            </label>
            <input id={`r-${signoffId}`} name="reason" required minLength={3} maxLength={200} className="gf-input py-1 text-xs" placeholder="Why?" />
            <SubmitButton variant="secondary" size="sm">
              Take back
            </SubmitButton>
          </form>
        </details>
      </div>
    );
  }
  return <span className="text-slate-500">{who ? `${who}: not signed` : nobody}</span>;
}
