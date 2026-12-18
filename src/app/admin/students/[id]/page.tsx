import Link from "next/link";
import { ExternalLink, Send, UserMinus, Users } from "lucide-react";
import { revalidatePath } from "next/cache";
import { redirect } from "next/navigation";
import { getSupabaseServerClient } from "@/lib/supabase/server";
import { getSupabaseServiceClient } from "@/lib/supabase/service";
import SubmitButton from "@/components/submit-button";
import StudentPhotoUploader from "./StudentPhotoUploader";
import UrlToast from "@/components/url-toast";
import { AccountQuickActions } from "../../accounts/accounts-table";
import { untilLabel } from "@/lib/account-dates";
import ConfirmSubmitButton from "@/components/confirm-submit-button";
import { firstOrNull } from "@/lib/relations";
import { formatLagosDate } from "@/lib/lagos-dates";
import { PageHeader } from "@/components/ui/page-header";
import { Card, CardBody, CardHeader } from "@/components/ui/card";
import { FormSection, Field } from "@/components/ui/form-section";
import { Badge, type BadgeTone } from "@/components/ui/badge";
import { Alert } from "@/components/ui/alert";
import { Avatar } from "@/components/ui/avatar";
import { EmptyState } from "@/components/ui/empty-state";
import { buttonClasses } from "@/components/ui/button";
import { DetailList } from "../../applications/_ui";
import { LEARN } from "@/lib/learn-guides";
import { fetchAllRows } from "@/lib/fetch-all";
import { STATUS_LABELS, isOffRoll, reasonLabel, usageSummary } from "@/lib/student-deactivation";
import { DeactivatePanel, type KeepOption } from "./deactivate-panel";
import { reactivateStudentAction, requestDeleteAction, withdrawDeleteRequestAction } from "./deactivation-actions";
import { ClassHistoryCard } from "./class-history-card";

function studentStatusTone(status: string): BadgeTone {
  switch (status) {
    case "active":
      return "green";
    case "enrolled":
      return "blue";
    case "applied":
      return "gold";
    case "graduated":
      return "violet";
    case "withdrawn":
    case "transferred":
      return "red";
    default:
      return "slate";
  }
}

const STATUS_LOG_ACTIONS: Record<string, string> = {
  deactivated: "Deactivated",
  reactivated: "Reactivated",
  deleted: "Deleted",
  delete_requested: "Developers asked to delete it",
  delete_request_withdrawn: "Delete request withdrawn",
  delete_rejected: "Developers said no to deleting it"
};

function capitalize(v: string) {
  return v ? v.charAt(0).toUpperCase() + v.slice(1) : v;
}

const BACK = { href: "/admin/students", label: "Back to learners" };

function toastUrl(studentId: string, message: string, type: "success" | "error" = "error") {
  return `/admin/students/${studentId}?toast=${encodeURIComponent(message)}&toast_type=${type}`;
}

const NO_DB = "Database is not configured — nothing was saved";

const STAFF_ROLES = ["super_admin", "admin", "teacher", "front_desk", "nurse", "clerk", "security", "cleaner"];

// Server-side guard for actions any staff member may take on a student (mirrors middleware).
async function isStaffUser(supabase: NonNullable<ReturnType<typeof getSupabaseServerClient>>) {
  const {
    data: { user }
  } = await supabase.auth.getUser();
  if (!user) return false;
  const { data } = await supabase.from("profiles").select("role").eq("id", user.id).maybeSingle();
  return STAFF_ROLES.includes(String(data?.role ?? ""));
}

type StudentRow = {
  id: string;
  first_name: string;
  middle_name?: string | null;
  last_name: string;
  admission_number: string | null;
  profile_photo_url: string | null;
  hobbies: string[];
  passport_photo_url?: string | null;
  favorite_sports?: string | null;
  future_aspiration?: string | null;
  child_with?: string | null;
  sex?: string | null;
  religion?: string | null;
  admissions_application_id?: string | null;
  level: string;
  class_id: string | null;
  classes: Array<{ id: string; level: string; name: string }>;
  status: string;
  date_of_birth: string | null;
  deactivation_reason?: string | null;
  deactivation_note?: string | null;
  deactivated_at?: string | null;
  duplicate_of?: string | null;
  class_before_deactivation?: string | null;
};

type StatusLogRow = {
  id: string;
  action: string;
  reason: string | null;
  reason_other: string | null;
  done_by_name: string | null;
  created_at: string;
};

type AdmissionsApplicationRow = {
  id: string;
  status: string;
  section: string | null;
  parent_name: string | null;
  phone: string | null;
  email: string | null;
  desired_start: string | null;
  preferred_contact: string | null;
  data: Record<string, unknown>;
};

type ClassRow = {
  id: string;
  level: string;
  name: string;
  active: boolean;
};

type GuardianRow = {
  id: string;
  full_name: string;
  email: string | null;
  phone: string | null;
};

type StudentGuardianRow = {
  student_id: string;
  guardian_id: string;
  relationship: string | null;
  is_primary: boolean;
};

export default async function AdminStudentDetailPage({
  params,
  searchParams
}: {
  params: { id: string };
  searchParams?: Record<string, string | string[] | undefined>;
}) {
  // Re-mount UrlToast whenever a new toast arrives (redirects back to this same page keep client state).
  const toastKey = typeof searchParams?.toast === "string" ? searchParams.toast : "none";
  const supabase = getSupabaseServerClient();

  if (!supabase) {
    return null;
  }

  const studentId = params.id;

  const [{ data: studentData }, { data: classesData }] = await Promise.all([
    supabase
      .from("students")
      .select("*")
      .eq("id", studentId)
      .maybeSingle(),
    supabase.from("classes").select("id, level, name, active").eq("active", true).order("level").order("name")
  ]);

  const student = (studentData ?? null) as unknown as StudentRow | null;
  const classOptions = (classesData ?? []) as ClassRow[];

  const { data: guardiansData } = await supabase
    .from("guardians")
    .select("id, full_name, email, phone")
    .order("full_name", { ascending: true });

  const allGuardians = (guardiansData ?? []) as GuardianRow[];

  const { data: linksData } = await supabase
    .from("student_guardians")
    .select("student_id, guardian_id, relationship, is_primary")
    .eq("student_id", studentId);

  const links = (linksData ?? []) as StudentGuardianRow[];

  const linkedGuardianIds = new Set(links.map((l) => l.guardian_id));

  const linked = allGuardians
    .filter((g) => linkedGuardianIds.has(g.id))
    .map((g) => {
      const link = links.find((l) => l.guardian_id === g.id);
      return {
        ...g,
        relationship: link?.relationship ?? null,
        is_primary: link?.is_primary ?? false
      };
    });

  const availableGuardians = allGuardians.filter((g) => !linkedGuardianIds.has(g.id));

  const admissionsApplicationId = (student?.admissions_application_id ?? null) as string | null;
  const { data: admissionsApplicationData } = admissionsApplicationId
    ? await supabase
        .from("admissions_applications")
        .select("id,status,section,parent_name,phone,email,desired_start,preferred_contact,data")
        .eq("id", admissionsApplicationId)
        .maybeSingle()
    : { data: null as unknown };

  const admissionsApplication = (admissionsApplicationData ?? null) as AdmissionsApplicationRow | null;

  const {
    data: { user: currentUser }
  } = await supabase.auth.getUser();

  const { data: currentUserProfile } = currentUser
    ? await supabase.from("profiles").select("role").eq("id", currentUser.id).maybeSingle()
    : { data: null as { role?: string | null } | null };

  const currentRole = (currentUserProfile?.role ?? null) as string | null;
  const isAdmin = currentRole === "super_admin" || currentRole === "admin";

  const { data: existingPortalLink } = await supabase
    .from("student_user_links")
    .select("user_id")
    .eq("student_id", studentId)
    .maybeSingle();
  const existingPortalUserId = (existingPortalLink as { user_id?: string } | null)?.user_id ?? null;
  let portalLastSignIn: string | null = null;
  let portalTempUntil: string | null = null;
  if (isAdmin && existingPortalUserId) {
    const service = getSupabaseServiceClient();
    const { data: authUser } = service ? await service.auth.admin.getUserById(existingPortalUserId) : { data: null };
    portalLastSignIn = authUser?.user?.last_sign_in_at ?? null;
    const { data: temps } = await supabase.rpc("admin_temporary_passwords");
    portalTempUntil = ((temps ?? []) as Array<{ user_id: string; expires_at: string }>).find((t) => t.user_id === existingPortalUserId)?.expires_at ?? null;
  }
  const { data: viewerProfile } = currentUser
    ? await supabase.from("profiles").select("full_name, email").eq("id", currentUser.id).maybeSingle()
    : { data: null };
  const viewerName = String((viewerProfile as { full_name?: string | null } | null)?.full_name || (viewerProfile as { email?: string | null } | null)?.email || "an admin");

  // Deactivation (issue 11): admins only. The other pupils a duplicate can point to, this record's log, and what is
  // attached to it (to say whether it can be deleted outright).
  const offRoll = isOffRoll(student?.status);
  const [keepRows, statusLogRes, usageRes, keptRes, deleteReqRes] = isAdmin && student
    ? await Promise.all([
        offRoll
          ? Promise.resolve([] as Array<{ id: string; first_name: string; last_name: string; admission_number: string | null; class_id: string | null; status: string }>)
          : fetchAllRows<{ id: string; first_name: string; last_name: string; admission_number: string | null; class_id: string | null; status: string }>(() =>
              supabase
                .from("students")
                .select("id, first_name, last_name, admission_number, class_id, status")
                .in("status", ["applied", "enrolled", "active"])
                .neq("id", studentId)
                .order("last_name")
                .order("first_name")
                .order("id")
            ),
        supabase
          .from("student_status_log")
          .select("id, action, reason, reason_other, done_by_name, created_at")
          .eq("student_id", studentId)
          .order("created_at", { ascending: false })
          .limit(20),
        student.status === "inactive" ? supabase.rpc("student_usage", { p_student: studentId }) : Promise.resolve({ data: null }),
        student.duplicate_of
          ? supabase.from("students").select("id, first_name, last_name, admission_number").eq("id", student.duplicate_of).maybeSingle()
          : Promise.resolve({ data: null }),
        student.status === "inactive"
          ? supabase
              .from("student_delete_requests")
              .select("id, status, reason, requested_by_name, requested_at, decided_by_name, decision_note, decided_at")
              .eq("student_id", studentId)
              .order("requested_at", { ascending: false })
              .limit(3)
          : Promise.resolve({ data: [] })
      ])
    : [[], { data: [] }, { data: null }, { data: null }, { data: [] }];
  const deleteRequests = ((deleteReqRes as { data: unknown }).data ?? []) as Array<{
    id: string;
    status: string;
    reason: string;
    requested_by_name: string | null;
    requested_at: string;
    decided_by_name: string | null;
    decision_note: string | null;
    decided_at: string | null;
  }>;
  const pendingDelete = deleteRequests.find((r) => r.status === "pending") ?? null;
  const lastDeleteDecision = deleteRequests.find((r) => r.status === "rejected") ?? null;
  const statusLog = ((statusLogRes as { data: unknown }).data ?? []) as StatusLogRow[];
  const usage = ((usageRes as { data: unknown }).data ?? null) as Record<string, number> | null;
  const attached = usageSummary(usage);
  const keptRecord = ((keptRes as { data: unknown }).data ?? null) as { id: string; first_name: string; last_name: string; admission_number: string | null } | null;
  const nameKey = (a: string, b: string) => `${a} ${b}`.toLowerCase().replace(/[^a-z]/g, "");
  const thisNameKey = student ? nameKey(student.first_name, student.last_name) : "";
  const classNameById = new Map(classOptions.map((c) => [c.id, c.name]));
  const keepOptions: KeepOption[] = keepRows.map((k) => ({
    id: k.id,
    label: [`${k.first_name} ${k.last_name}`, k.admission_number, k.class_id ? classNameById.get(k.class_id) : null].filter(Boolean).join(" · "),
    likely: nameKey(k.first_name, k.last_name) === thisNameKey
  }));
  const lastDeactivation = statusLog.find((l) => l.action === "deactivated") ?? null;
  const canDelete = student?.status === "inactive" && ["duplicate", "test_record"].includes(student.deactivation_reason ?? "") && usage !== null && attached.length === 0;

  async function updateStudent(formData: FormData) {
    "use server";

    const supabase = getSupabaseServerClient();
    if (!supabase) redirect(toastUrl(studentId, NO_DB));

    const {
      data: { user }
    } = await supabase.auth.getUser();
    if (!user) redirect(toastUrl(studentId, "You must be logged in"));

    const { data: me } = await supabase.from("profiles").select("role").eq("id", user.id).maybeSingle();
    const role = (me?.role ?? null) as string | null;
    const isAllowed = role === "super_admin" || role === "admin";
    if (!isAllowed) redirect(toastUrl(studentId, "Only admins can edit learner details"));

    const firstName = String(formData.get("first_name") ?? "").trim();
    const middleName = String(formData.get("middle_name") ?? "").trim();
    const lastName = String(formData.get("last_name") ?? "").trim();
    const dateOfBirthRaw = String(formData.get("date_of_birth") ?? "").trim();
    const admissionNumber = String(formData.get("admission_number") ?? "").trim();
    let level = String(formData.get("level") ?? "").trim();
    const classIdRaw = String(formData.get("class_id") ?? "").trim();
    const status = String(formData.get("status") ?? "").trim();

    if (!firstName || !lastName || !level || !status) {
      redirect(toastUrl(studentId, "First name, last name, level and status are required"));
    }

    const classId = classIdRaw.length ? classIdRaw : null;
    const dateOfBirth = dateOfBirthRaw.length ? dateOfBirthRaw : null;

    // Sync student level with class level if class is assigned
    if (classId) {
      const { data: cls } = await supabase
        .from("classes")
        .select("level")
        .eq("id", classId)
        .maybeSingle();
      if (cls?.level) {
        level = cls.level;
      }
    }

    const { error: updateError } = await supabase
      .from("students")
      .update({
        first_name: firstName,
        middle_name: middleName.length ? middleName : null,
        last_name: lastName,
        date_of_birth: dateOfBirth,
        admission_number: admissionNumber.length ? admissionNumber : null,
        level,
        class_id: classId,
        status
      })
      .eq("id", studentId);

    if (updateError) redirect(toastUrl(studentId, `Could not save learner: ${updateError.message}`));

    revalidatePath(`/admin/students/${studentId}`);
    revalidatePath("/admin/students");
    redirect(`/admin/students/${studentId}?toast=${encodeURIComponent("Learner details saved")}&toast_type=success`);
  }

  async function saveStudentPhoto(formData: FormData) {
    "use server";

    if (!isAdmin) redirect(toastUrl(studentId, "Only admins can change the learner photo"));

    const photoUrlRaw = String(formData.get("profile_photo_url") ?? "").trim();
    const profilePhotoUrl = photoUrlRaw.length ? photoUrlRaw : null;

    const supabase = getSupabaseServerClient();
    if (!supabase) redirect(toastUrl(studentId, NO_DB));

    const { error: photoError } = await supabase
      .from("students")
      .update({ profile_photo_url: profilePhotoUrl })
      .eq("id", studentId);

    if (photoError) redirect(toastUrl(studentId, `Could not save photo: ${photoError.message}`));

    revalidatePath(`/admin/students/${studentId}`);
    revalidatePath("/admin/students");
    redirect(toastUrl(studentId, profilePhotoUrl ? "Photo saved" : "Photo removed", "success"));
  }

  async function updateStudentProfile(formData: FormData) {
    "use server";

    if (!isAdmin) redirect(toastUrl(studentId, "Only admins can edit the profile"));

    const photoUrlRaw = String(formData.get("profile_photo_url") ?? "").trim();
    const hobbiesRaw = String(formData.get("hobbies") ?? "").trim();

    const profilePhotoUrl = photoUrlRaw.length ? photoUrlRaw : null;
    const hobbies = hobbiesRaw.length
      ? hobbiesRaw
          .split(",")
          .map((v) => v.trim())
          .filter((v) => v.length)
      : [];

    const supabase = getSupabaseServerClient();
    if (!supabase) redirect(toastUrl(studentId, NO_DB));

    const { error: profileError } = await supabase
      .from("students")
      .update({ profile_photo_url: profilePhotoUrl, hobbies })
      .eq("id", studentId);

    if (profileError) redirect(toastUrl(studentId, `Could not save profile: ${profileError.message}`));

    revalidatePath(`/admin/students/${studentId}`);
    revalidatePath("/admin/students");
    redirect(toastUrl(studentId, "Profile saved", "success"));
  }

  async function addGuardian(formData: FormData) {
    "use server";

    const guardianId = String(formData.get("guardian_id") ?? "").trim();
    const relationship = String(formData.get("relationship") ?? "").trim();
    const isPrimary = formData.get("is_primary") === "on";

    if (!guardianId) redirect(toastUrl(studentId, "Choose a guardian to link"));

    const supabase = getSupabaseServerClient();
    if (!supabase) redirect(toastUrl(studentId, NO_DB));
    if (!(await isStaffUser(supabase))) redirect(toastUrl(studentId, "You don't have permission to change guardians"));

    const { error: linkError } = await supabase.from("student_guardians").insert({
      student_id: studentId,
      guardian_id: guardianId,
      relationship: relationship.length ? relationship : null,
      is_primary: isPrimary
    });

    if (linkError) redirect(toastUrl(studentId, `Could not link guardian: ${linkError.message}`));

    revalidatePath(`/admin/students/${studentId}`);
    redirect(`/admin/students/${studentId}?toast=${encodeURIComponent("Guardian linked")}&toast_type=success`);
  }

  async function removeGuardian(formData: FormData) {
    "use server";

    const guardianId = String(formData.get("guardian_id") ?? "").trim();
    if (!guardianId) redirect(toastUrl(studentId, "No guardian selected"));

    const supabase = getSupabaseServerClient();
    if (!supabase) redirect(toastUrl(studentId, NO_DB));
    if (!(await isStaffUser(supabase))) redirect(toastUrl(studentId, "You don't have permission to change guardians"));

    const { error: unlinkError } = await supabase
      .from("student_guardians")
      .delete()
      .eq("student_id", studentId)
      .eq("guardian_id", guardianId);

    if (unlinkError) redirect(toastUrl(studentId, `Could not remove guardian: ${unlinkError.message}`));

    revalidatePath(`/admin/students/${studentId}`);
    redirect(`/admin/students/${studentId}?toast=${encodeURIComponent("Guardian removed")}&toast_type=success`);
  }

  if (!student) {
    return (
      <div className="space-y-6">
        <PageHeader
          learn={LEARN.studentAccounts} back={BACK} eyebrow="Learner" title="Learner not found" />
        <Alert tone="warning" title="We couldn't find this learner.">
          They may have been removed, or the link is incorrect.
        </Alert>
      </div>
    );
  }

  // `select("*")` doesn't embed `classes`, so fall back to the already-loaded class list for display.
  const currentClassName =
    firstOrNull(student.classes)?.name ?? classOptions.find((c) => c.id === student.class_id)?.name ?? null;
  // Leavers and deactivated records leave their class; show the class they were in.
  const lastClassName =
    !student.class_id && student.class_before_deactivation
      ? classOptions.find((c) => c.id === student.class_before_deactivation)?.name ?? null
      : null;
  const classLabel = currentClassName ?? (lastClassName ? `Was in ${lastClassName}` : null);
  const fullName = `${student.first_name} ${student.last_name}`;
  const app = admissionsApplication;

  const mainColumn = (
    <div className="space-y-6">
      {isAdmin ? (
      <form action={updateStudent}>
        <FormSection
          title="Edit learner"
          description={`Current class: ${currentClassName ?? "—"}. Choosing a class also updates the level to match.`}
          footer={
            <SubmitButton variant="primary" pendingText="Saving…">
              Save changes
            </SubmitButton>
          }
        >
          <div className="grid gap-4 sm:grid-cols-2">
            <Field label="First name" htmlFor="student-first_name" required>
              <input id="student-first_name" className="gf-input" name="first_name" defaultValue={student.first_name} required />
            </Field>
            <Field label="Middle name" htmlFor="student-middle_name">
              <input
                id="student-middle_name"
                className="gf-input"
                name="middle_name"
                defaultValue={student.middle_name ?? ""}
                placeholder="(optional)"
              />
            </Field>
            <Field label="Last name" htmlFor="student-last_name" required>
              <input id="student-last_name" className="gf-input" name="last_name" defaultValue={student.last_name} required />
            </Field>
            <Field label="Date of birth" htmlFor="student-date_of_birth">
              <input
                id="student-date_of_birth"
                className="gf-input"
                name="date_of_birth"
                type="date"
                defaultValue={student.date_of_birth ?? ""}
              />
            </Field>
            <Field
              label="Admission number"
              htmlFor="student-admission_number"
              hint={
                existingPortalUserId
                  ? "Also the learner's portal sign-in: if you change it, they sign in with the new number and the same password."
                  : "Leave empty for an enrolled learner and the next number is given automatically."
              }
            >
              <input
                id="student-admission_number"
                className="gf-input font-mono uppercase"
                name="admission_number"
                defaultValue={student.admission_number ?? ""}
                autoCapitalize="characters"
                spellCheck={false}
              />
            </Field>
            {offRoll ? (
              <Field label="Status" htmlFor="student-status" hint="Use Reactivate at the top of the page to bring this learner back.">
                <input type="hidden" name="status" value={student.status} />
                <input id="student-status" className="gf-input" value={STATUS_LABELS[student.status] ?? student.status} readOnly disabled />
              </Field>
            ) : (
              <Field label="Status" htmlFor="student-status" required hint="To mark a learner as left, graduated or a duplicate, use Deactivate learner.">
                <select id="student-status" className="gf-select" name="status" required defaultValue={student.status}>
                  <option value="applied">Applied</option>
                  <option value="enrolled">Enrolled</option>
                  <option value="active">Active</option>
                </select>
              </Field>
            )}
            <Field label="Level" htmlFor="student-level" required>
              <select id="student-level" className="gf-select" name="level" required defaultValue={student.level}>
                <option value="creche">Creche</option>
                <option value="primary">Primary</option>
                <option value="secondary">Secondary</option>
              </select>
            </Field>
            <Field
              label="Class"
              htmlFor="student-class_id"
              hint={isOffRoll(student.status) ? "Learners who have left aren't in a class. Reactivate them to put them back in one." : undefined}
            >
              <select
                id="student-class_id"
                className="gf-select"
                name="class_id"
                defaultValue={student.class_id ?? ""}
                disabled={isOffRoll(student.status)}
              >
                <option value="">(none)</option>
                {classOptions.map((c) => (
                  <option key={c.id} value={c.id}>
                    {c.level} - {c.name}
                  </option>
                ))}
              </select>
            </Field>
          </div>
        </FormSection>
      </form>
      ) : (
        <Card>
          <CardHeader title="Learner details" />
          <CardBody className="space-y-5">
            <Alert tone="info">Only admins can edit learner details.</Alert>
            <DetailList
              items={[
                { label: "First name", value: student.first_name },
                { label: "Middle name", value: student.middle_name },
                { label: "Last name", value: student.last_name },
                { label: "Date of birth", value: student.date_of_birth ? formatLagosDate(student.date_of_birth) : null },
                { label: "Admission number", value: student.admission_number },
                { label: "Status", value: capitalize(student.status) },
                { label: "Level", value: capitalize(student.level) },
                { label: "Class", value: classLabel }
              ]}
            />
          </CardBody>
        </Card>
      )}

      <Card>
        <CardHeader title="Linked guardians" description="Parents and guardians connected to this learner." />
        {linked.length ? (
          <ul className="divide-y divide-slate-100">
            {linked.map((g) => (
              <li key={g.id} className="flex flex-col gap-3 px-5 py-4 sm:flex-row sm:items-center sm:justify-between sm:px-6">
                <div className="flex min-w-0 items-center gap-3">
                  <Avatar name={g.full_name} size="md" />
                  <div className="min-w-0">
                    <div className="flex flex-wrap items-center gap-2">
                      <span className="truncate text-sm font-semibold text-slate-900">{g.full_name}</span>
                      {g.is_primary ? <Badge tone="green">Primary</Badge> : null}
                    </div>
                    <div className="mt-0.5 text-sm text-slate-600">
                      {g.relationship ? `Relationship: ${g.relationship}` : "Relationship: —"}
                    </div>
                    <div className="mt-0.5 break-words text-xs text-slate-500">
                      {g.email ?? "—"} {g.phone ? ` • ${g.phone}` : ""}
                    </div>
                  </div>
                </div>
                <form action={removeGuardian} className="shrink-0">
                  <input type="hidden" name="guardian_id" value={g.id} />
                  <ConfirmSubmitButton
                    confirmMessage={`Unlink ${g.full_name} from ${student.first_name} ${student.last_name}?`}
                    className={buttonClasses({
                      variant: "secondary",
                      size: "sm",
                      className: "text-red-600 hover:border-red-300 hover:bg-red-50 hover:text-red-700"
                    })}
                  >
                    <UserMinus className="h-4 w-4" aria-hidden="true" />
                    Remove
                  </ConfirmSubmitButton>
                </form>
              </li>
            ))}
          </ul>
        ) : (
          <EmptyState
            icon={Users}
            title="No guardians linked yet"
            description="Link a parent or guardian below so they appear on this learner's record."
          />
        )}
      </Card>

      <ClassHistoryCard studentId={studentId} isAdmin={isAdmin} />

      <form action={addGuardian}>
        <FormSection
          title="Link a guardian"
          description="Choose an existing guardian record to connect to this learner."
          footer={
            <SubmitButton variant="primary" pendingText="Linking…" disabled={!availableGuardians.length}>
              Link guardian
            </SubmitButton>
          }
        >
          <div className="grid gap-4 sm:grid-cols-2">
            <Field label="Guardian" htmlFor="guardian_id">
              <select
                id="guardian_id"
                className="gf-select"
                name="guardian_id"
                required
                defaultValue=""
                disabled={!availableGuardians.length}
              >
                <option value="" disabled>
                  {availableGuardians.length ? "Select a guardian" : "No available guardians"}
                </option>
                {availableGuardians.map((g) => (
                  <option key={g.id} value={g.id}>
                    {g.full_name}
                  </option>
                ))}
              </select>
            </Field>
            <Field label="Relationship" htmlFor="relationship">
              <input id="relationship" className="gf-input" name="relationship" placeholder="e.g. Mother, Father, Guardian" />
            </Field>
            <label htmlFor="is_primary" className="flex items-center gap-2.5 text-sm font-medium text-slate-700 sm:col-span-2">
              <input className="gf-checkbox" name="is_primary" type="checkbox" id="is_primary" />
              Primary guardian
            </label>
          </div>
        </FormSection>
      </form>

      {isAdmin && app ? (
        <Card>
          <CardHeader
            title="Admissions bio"
            description="Pulled from the original application."
            action={
              <Link className="gf-link inline-flex items-center gap-1 text-sm" href={`/admin/students/applications/${app.id}`}>
                View application
                <ExternalLink className="h-3.5 w-3.5" aria-hidden="true" />
              </Link>
            }
          />
          <CardBody className="space-y-6">
            <DetailList
              items={[
                {
                  label: "Learner name",
                  value: `${String(app.data.first_name ?? student.first_name)} ${String(app.data.middle_name ?? student.middle_name ?? "")} ${String(app.data.last_name ?? student.last_name)}`
                },
                { label: "DOB", value: String(app.data.dob ?? student.date_of_birth ?? "—") },
                { label: "Sex", value: String(app.data.sex ?? student.sex ?? "—") },
                { label: "Religion", value: String(app.data.religion ?? student.religion ?? "—") },
                { label: "Seeking admission into", value: String(app.data.seeking_class ?? "—") },
                { label: "Passport photo URL", value: String(app.data.passport_photo_url ?? "—") },
                { label: "Favorite sports", value: String(app.data.favorite_sports ?? "—") },
                { label: "Future aspiration", value: String(app.data.future_aspiration ?? "—") },
                { label: "Hobbies", value: String(app.data.hobbies ?? "—") },
                { label: "Child is with", value: String(app.data.child_with ?? "—") }
              ]}
            />
            <div className="border-t border-slate-100 pt-6">
              <DetailList
                items={[
                  {
                    label: "Referral",
                    node: (
                      <>
                        <span className="block">{String(app.data.referred ?? "—")}</span>
                        <span className="block font-normal text-slate-600">
                          {String(app.data.referrer_name ?? "—")} • {String(app.data.referrer_ref ?? "—")}
                        </span>
                      </>
                    )
                  },
                  { label: "Discovery", value: String(app.data.discovery_source ?? "—") },
                  { label: "Pickup details", value: String(app.data.pickup_details ?? "—"), wide: true, multiline: true },
                  {
                    label: "Learner signature",
                    node: (
                      <>
                        <span className="block">{String(app.data.student_signature_name ?? "—")}</span>
                        <span className="block text-xs font-normal text-slate-500">
                          {String(app.data.student_signature_date ?? "—")}
                        </span>
                      </>
                    )
                  },
                  {
                    label: "Parent signature",
                    node: (
                      <>
                        <span className="block">{String(app.data.parent_signature_name ?? "—")}</span>
                        <span className="block text-xs font-normal text-slate-500">
                          {String(app.data.parent_signature_date ?? "—")}
                        </span>
                      </>
                    )
                  }
                ]}
              />
            </div>
          </CardBody>
        </Card>
      ) : null}
    </div>
  );

  const sideColumn = isAdmin ? (
    <div className="space-y-6">
      <Card>
        <CardHeader
          title="Portal account"
          description="Learners sign in with their admission number and a password."
          action={
            <Link href={`/admin/accounts?q=${encodeURIComponent(student.admission_number ?? `${student.first_name} ${student.last_name}`)}`} className="gf-link text-sm">
              All accounts
            </Link>
          }
        />
        <CardBody className="space-y-4">
          <div className="flex flex-wrap items-center gap-2 text-sm">
            {existingPortalUserId ? <Badge tone="green" dot>Has an account</Badge> : <Badge tone="slate">No account yet</Badge>}
            {existingPortalUserId ? <span className="text-slate-600">{portalLastSignIn ? `Last signed in ${formatLagosDate(portalLastSignIn)}` : "Never signed in"}</span> : null}
            {portalTempUntil ? <Badge tone="gold">School password until {untilLabel(portalTempUntil)}</Badge> : null}
          </div>
          <div>
            <div className="text-xs font-medium uppercase tracking-wide text-slate-500">Signs in with</div>
            <div className="mt-0.5 font-mono text-lg font-semibold text-slate-900">{student.admission_number ?? "No admission number yet"}</div>
          </div>
          <AccountQuickActions
            kind="pupil"
            id={studentId}
            hasAccount={Boolean(existingPortalUserId)}
            tempUntil={portalTempUntil}
            canCreate={Boolean(student.admission_number) && student.status !== "inactive"}
            cannotCreateReason={student.admission_number ? "This record is deactivated." : "Give the learner an admission number first (edit their details, or Accounts & passwords → Give them numbers)."}
            schoolName="Greenfield School"
            printedBy={viewerName}
          />
          <p className="gf-hint">
            A temporary password from the school works until the end of term, and admins can look it up again until
            then. Once the learner chooses their own, nobody can see it. Changing the admission number moves the sign-in
            too; the password stays the same.
          </p>
        </CardBody>
      </Card>

      <FormSection title="Profile" description="Profile enrichment fields (admin-managed).">
        <div className="space-y-5">
          <StudentPhotoUploader studentId={studentId} initialUrl={student.profile_photo_url ?? null} saveAction={saveStudentPhoto} />
          <form action={updateStudentProfile} className="space-y-4 border-t border-slate-100 pt-5">
            <Field label="Profile photo URL (optional)" htmlFor="profile_photo_url">
              <input
                id="profile_photo_url"
                className="gf-input"
                name="profile_photo_url"
                defaultValue={student.profile_photo_url ?? ""}
                placeholder="https://..."
              />
            </Field>
            <Field label="Hobbies" htmlFor="hobbies" hint="Separate with commas.">
              <input
                id="hobbies"
                className="gf-input"
                name="hobbies"
                defaultValue={(student.hobbies ?? []).join(", ")}
                placeholder="e.g. Chess, Reading, Football"
              />
            </Field>
            <div className="flex justify-end">
              <SubmitButton variant="secondary" pendingText="Saving…">
                Save profile
              </SubmitButton>
            </div>
          </form>
        </div>
      </FormSection>

      {!offRoll ? (
        <FormSection
          title="Deactivate learner"
          description="For duplicate or test records, and learners who have left. Choose the reason from the list; it is recorded with your name."
        >
          <DeactivatePanel studentId={studentId} studentName={fullName} keepOptions={keepOptions} />
        </FormSection>
      ) : null}

      {statusLog.length ? (
        <Card>
          <CardHeader title="Deactivation history" description="Every deactivation and reactivation of this record." />
          <CardBody>
            <ul className="space-y-3 text-sm">
              {statusLog.map((l) => (
                <li key={l.id} className="border-l-2 border-slate-200 pl-3">
                  <div className="font-semibold text-slate-900">
                    {STATUS_LOG_ACTIONS[l.action] ?? l.action}
                    {l.action === "deactivated" ? ` · ${reasonLabel(l.reason, l.reason_other)}` : ""}
                    {l.action.startsWith("delete") && l.reason_other ? `: “${l.reason_other}”` : ""}
                  </div>
                  <div className="text-xs text-slate-500">
                    {formatLagosDate(l.created_at)} · {l.done_by_name ?? "Admin"}
                  </div>
                </li>
              ))}
            </ul>
          </CardBody>
        </Card>
      ) : null}
    </div>
  ) : null;

  return (
    <div className="space-y-6">
      <UrlToast key={toastKey} />
      <PageHeader
        learn={LEARN.deactivatePupils} back={BACK} eyebrow="Learner" title={fullName} />

      <Card>
        <CardBody className="flex flex-col gap-5 sm:flex-row sm:items-center">
          <Avatar name={fullName} src={student.profile_photo_url} size="xl" />
          <dl className="grid flex-1 grid-cols-2 gap-x-6 gap-y-4 lg:grid-cols-5">
            <div>
              <dt className="text-xs font-medium text-slate-500">Status</dt>
              <dd className="mt-1">
                <Badge tone={studentStatusTone(student.status)} dot>
                  {STATUS_LABELS[student.status] ?? capitalize(student.status)}
                </Badge>
              </dd>
            </div>
            <div>
              <dt className="text-xs font-medium text-slate-500">Level</dt>
              <dd className="mt-0.5 text-sm font-semibold text-slate-900">{capitalize(student.level)}</dd>
            </div>
            <div>
              <dt className="text-xs font-medium text-slate-500">Class</dt>
              <dd className="mt-0.5 text-sm font-semibold text-slate-900">{classLabel ?? "—"}</dd>
            </div>
            <div>
              <dt className="text-xs font-medium text-slate-500">Admission number</dt>
              <dd className="mt-0.5 font-mono text-sm font-semibold text-slate-900">{student.admission_number ?? "—"}</dd>
            </div>
            <div>
              <dt className="text-xs font-medium text-slate-500">Date of birth</dt>
              <dd className="mt-0.5 text-sm font-semibold text-slate-900">
                {student.date_of_birth ? formatLagosDate(student.date_of_birth) : "—"}
              </dd>
            </div>
          </dl>
        </CardBody>
      </Card>

      {isAdmin && offRoll ? (
        <Alert tone="warning" title={student.status === "inactive" ? "This record is deactivated" : `Marked as ${(STATUS_LABELS[student.status] ?? student.status).toLowerCase()}`}>
          <div className="space-y-3">
            <p>
              Reason: <strong>{reasonLabel(student.deactivation_reason, student.deactivation_note)}</strong>
              {student.deactivated_at ? ` · ${formatLagosDate(student.deactivated_at)}` : ""}
              {lastDeactivation?.done_by_name ? ` · by ${lastDeactivation.done_by_name}` : ""}
            </p>
            {keptRecord ? (
              <p>
                The record kept is{" "}
                <Link className="gf-link" href={`/admin/students/${keptRecord.id}`}>
                  {keptRecord.first_name} {keptRecord.last_name}
                  {keptRecord.admission_number ? ` (${keptRecord.admission_number})` : ""}
                </Link>
                . Parents linked here were also linked there.
              </p>
            ) : null}
            {student.status === "inactive" ? (
              <p>It is off class lists, registers, result sheets and report cards, and parents no longer see it in the portal.</p>
            ) : (
              <p>Their records are kept and they stay on past report cards.</p>
            )}
            <div className="flex flex-wrap items-start gap-3 pt-1">
              <form action={reactivateStudentAction}>
                <input type="hidden" name="student_id" value={studentId} />
                <ConfirmSubmitButton
                  className={buttonClasses({ variant: "secondary", size: "sm" })}
                  confirmMessage={`Reactivate ${fullName}? They go back to ${student.status === "inactive" ? "their class and " : ""}the list of current learners.`}
                >
                  Reactivate
                </ConfirmSubmitButton>
              </form>
            </div>
            {student.status === "inactive" && ["duplicate", "test_record"].includes(student.deactivation_reason ?? "") ? (
              pendingDelete ? (
                <div className="space-y-2 border-t border-amber-200 pt-3 text-sm">
                  <p>
                    <strong>Waiting for the developers to delete it.</strong> Asked by {pendingDelete.requested_by_name ?? "an admin"} on{" "}
                    {formatLagosDate(pendingDelete.requested_at)}: &ldquo;{pendingDelete.reason}&rdquo;
                  </p>
                  <form action={withdrawDeleteRequestAction}>
                    <input type="hidden" name="student_id" value={studentId} />
                    <input type="hidden" name="request_id" value={pendingDelete.id} />
                    <SubmitButton variant="ghost" size="sm" pendingText="Withdrawing…">
                      Withdraw the request
                    </SubmitButton>
                  </form>
                </div>
              ) : canDelete ? (
                <form action={requestDeleteAction} className="space-y-3 border-t border-amber-200 pt-3">
                  <input type="hidden" name="student_id" value={studentId} />
                  <p className="text-sm">
                    Only the developers can delete a record permanently. If this one should go, ask them here; it stays
                    deactivated (and hidden everywhere) until they decide.
                  </p>
                  {lastDeleteDecision ? (
                    <p className="text-xs">
                      Last time the developers said no ({lastDeleteDecision.decided_by_name}, {formatLagosDate(lastDeleteDecision.decided_at)}): {lastDeleteDecision.decision_note}
                    </p>
                  ) : null}
                  <div className="grid gap-3 sm:grid-cols-2">
                    <div>
                      <label htmlFor="confirm-name" className="gf-label">
                        Type <strong>{fullName}</strong> to confirm
                      </label>
                      <input id="confirm-name" name="confirm_name" className="gf-input" autoComplete="off" required />
                    </div>
                    <div>
                      <label htmlFor="delete-reason" className="gf-label">
                        Why should it be deleted?
                      </label>
                      <input id="delete-reason" name="reason" className="gf-input" autoComplete="off" required minLength={5} placeholder="e.g. Made while training staff" />
                    </div>
                  </div>
                  <SubmitButton variant="secondary" size="sm" pendingText="Sending…">
                    <Send className="h-4 w-4" aria-hidden="true" />
                    Ask the developers to delete
                  </SubmitButton>
                </form>
              ) : attached.length ? (
                <p className="border-t border-amber-200 pt-3 text-xs">
                  It can&apos;t be deleted permanently because it has {attached.join(", ")} attached. Leaving it deactivated is safe: it
                  appears nowhere.
                </p>
              ) : null
            ) : null}
          </div>
        </Alert>
      ) : null}

      {sideColumn ? (
        <div className="grid gap-6 lg:grid-cols-3">
          <div className="lg:col-span-2">{mainColumn}</div>
          <div>{sideColumn}</div>
        </div>
      ) : (
        mainColumn
      )}
    </div>
  );
}
