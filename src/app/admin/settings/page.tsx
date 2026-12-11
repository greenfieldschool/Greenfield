import { getSupabaseServerClient } from "@/lib/supabase/server";
import UrlToast from "@/components/url-toast";
import { PageHeader } from "@/components/ui/page-header";
import { Card, CardHeader } from "@/components/ui/card";
import { ButtonLink } from "@/components/ui/button";
import { LEARN } from "@/lib/learn-guides";
import { EmailSection } from "./email-section";

export default async function AdminSettingsPage() {
  const supabase = getSupabaseServerClient();
  if (!supabase) return null;

  return (
    <div className="space-y-6">
      <UrlToast />
      <PageHeader learn={LEARN.certificates} eyebrow="Admin" title="Settings" description="School-wide settings." />

      <Card id="certificates">
        <CardHeader
          title="Results and certificates"
          description="For each section (Nursery & Primary, Junior Secondary, Senior Secondary): class positions on report cards, which certificates are given, the title under the head's signature, and who signs as Head Teacher or Principal."
          action={
            <ButtonLink href="/admin/settings/results-and-certificates" variant="secondary" size="sm">
              Open
            </ButtonLink>
          }
        />
      </Card>

      <EmailSection />
    </div>
  );
}
