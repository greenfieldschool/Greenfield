import Link from "next/link";
import { BookOpen, CalendarCheck, ScrollText } from "lucide-react";
import UrlToast from "@/components/url-toast";
import { PageHeader } from "@/components/ui/page-header";
import { Alert } from "@/components/ui/alert";
import type { MyToday } from "@/lib/staff-attendance";
import { TodayCard } from "./my-attendance/today-card";

// The dashboard for support staff (clerk, security, cleaner): their own sign-in and a few links, nothing about
// learners, classes or money. See supportPrefixes in src/lib/route-access.ts.
export default function SupportDashboard({ name, myToday }: { name: string; myToday: MyToday }) {
  const first = name.trim().split(/\s+/)[0];
  const links = [
    { href: "/admin/my-attendance", label: "My sign-in record", hint: "Your days, times and any absences", icon: CalendarCheck },
    { href: "/admin/policies", label: "School policies", hint: "Working hours and staff rules", icon: ScrollText },
    { href: "/admin/learn#staff-attendance", label: "How signing in works", hint: "Step-by-step guide", icon: BookOpen }
  ];
  return (
    <div className="space-y-6">
      <UrlToast />
      <PageHeader eyebrow="Staff dashboard" title={first ? `Welcome, ${first}` : "Welcome"} description="Sign in when you arrive and sign out when you leave. You can only sign in and out inside the school compound." />
      {myToday.missing ? (
        <Alert tone="warning">Signing in isn&apos;t available right now. Please tell an admin.</Alert>
      ) : (
        <TodayCard t={myToday} returnTo="/admin" />
      )}
      <div className="grid gap-3 sm:grid-cols-3">
        {links.map((l) => (
          <Link
            key={l.href}
            href={l.href}
            className="flex items-start gap-3 rounded-2xl border border-slate-200/80 bg-white p-4 shadow-card transition hover:border-brand-green-200 hover:shadow-lift"
          >
            <span className="inline-flex h-9 w-9 shrink-0 items-center justify-center rounded-xl bg-brand-green-50 text-brand-green-700">
              <l.icon className="h-5 w-5" aria-hidden="true" />
            </span>
            <span>
              <span className="block text-sm font-semibold text-slate-900">{l.label}</span>
              <span className="block text-xs text-slate-500">{l.hint}</span>
            </span>
          </Link>
        ))}
      </div>
    </div>
  );
}
