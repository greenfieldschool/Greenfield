import Certificate from "@/components/certificate";
import { CrestLoader } from "@/components/motion/crest-loader";
import { Crest, Logo, LogoMark, Seal } from "@/components/ui/logo";
import { CREST_FILES } from "@/lib/crest-svg";
import type { ClassReport, StudentReport } from "@/lib/term-report";
import { CrestBefore, LogoMarkBefore } from "./before";

// Dev-only preview of the crest (the light oak) at the sizes it is used, with the previous drawing for comparison.

// Just the fields the certificate reads.
const report = { cls: { name: "JSS 2 Gold", level: "secondary" }, term: { name: "First Term" }, year: { name: "2026/2027" } } as unknown as ClassReport;
const student = { student: { first_name: "Adaeze", middle_name: "Chioma", last_name: "Okafor" } } as unknown as StudentReport;

function Label({ children, light = false }: { children: string; light?: boolean }) {
  return <div className={`mt-2 text-center text-xs font-semibold uppercase tracking-wider ${light ? "text-white/70" : "text-slate-500"}`}>{children}</div>;
}

export default function LogoPreview() {
  return (
    <main className="space-y-10 bg-slate-50 p-8">
      <section className="flex flex-wrap items-end gap-10">
        <div>
          <CrestBefore className="h-[300px] w-[268px]" />
          <Label>Before</Label>
        </div>
        <div>
          <Crest className="h-[300px] w-[214px]" />
          <Label>Crest</Label>
        </div>
        <div>
          <Crest tone="mono" className="h-[300px] w-[214px]" />
          <Label>One colour</Label>
        </div>
        <div className="rounded-2xl bg-[#0B3D2E] p-4">
          <Crest tone="reverse" className="h-[300px] w-[214px]" />
          <Label light>Dark fabric</Label>
        </div>
      </section>
      <section className="flex flex-wrap items-end gap-10">
        <div>
          <Seal className="h-[240px] w-[240px]" />
          <Label>Seal</Label>
        </div>
        <div>
          <Seal section="secondary" className="h-[240px] w-[240px]" />
          <Label>Seal, secondary</Label>
        </div>
        <div>
          <Seal tone="mono" className="h-[240px] w-[240px]" />
          <Label>Seal, one colour</Label>
        </div>
        <div className="rounded-2xl bg-[#0B3D2E] p-4">
          <Seal tone="reverse" className="h-[240px] w-[240px]" />
          <Label light>Seal, dark</Label>
        </div>
        <div>
          <Seal className="h-24 w-24" />
          <Label>Report card size</Label>
        </div>
      </section>
      {/* Merch edition next to the full crest at 60mm wide (≈227px at 96 dpi), the smallest polo-chest size. */}
      <section className="flex flex-wrap items-end gap-8">
        <div>
          <Crest className="h-[319px] w-[227px]" />
          <Label>Crest at 60mm</Label>
        </div>
        <div>
          <Crest detail="merch" className="h-[319px] w-[227px]" />
          <Label>Merch crest at 60mm</Label>
        </div>
        <div className="rounded-2xl bg-[#0B3D2E] p-3">
          <Crest detail="merch" tone="reverse" className="h-[319px] w-[227px]" />
        </div>
        <div>
          <Crest detail="merch" tone="mono" className="h-[319px] w-[227px]" />
          <Label>Merch, one colour</Label>
        </div>
        <div className="rounded-2xl bg-[#1e3a5f] p-3">
          <Crest detail="merch" tone="reverse" className="h-[168px] w-[120px]" />
        </div>
      </section>
      <section className="flex flex-wrap items-end gap-8">
        <div className="flex items-end gap-4">
          <LogoMarkBefore className="h-24 w-[72px]" />
          <LogoMarkBefore className="h-10 w-9" />
          <LogoMarkBefore className="h-6 w-5" />
          <Label>Before</Label>
        </div>
        <div className="flex items-end gap-4">
          <LogoMark className="h-24 w-[76px]" />
          <LogoMark className="h-10 w-8" />
          <LogoMark className="h-6 w-[19px]" />
          <LogoMark className="h-4 w-[13px]" />
          <LogoMark tone="mono" className="h-10 w-8" />
          <Label>Shield</Label>
        </div>
        <div className="rounded-xl bg-brand-green-900 p-5">
          <Crest className="h-40 w-[114px]" />
        </div>
        <Logo />
        <span className="rounded-xl bg-brand-green-900 p-4">
          <Logo inverted subtitle="Staff dashboard" />
        </span>
        {/* eslint-disable-next-line @next/next/no-img-element */}
        <img src="/icon" alt="" className="h-16 w-16" />
        {/* eslint-disable-next-line @next/next/no-img-element */}
        <img src="/icon" alt="" className="h-4 w-4" />
        {/* eslint-disable-next-line @next/next/no-img-element */}
        <img src="/app-icon/192-maskable" alt="" className="h-16 w-16 rounded-full" />
      </section>
      <section id="loader" className="rounded-2xl border border-slate-200 bg-white">
        <CrestLoader className="py-12" />
      </section>
      <section>
        <h2 className="font-semibold">Print files</h2>
        <ul className="mt-2 grid gap-1 text-sm">
          {CREST_FILES.map((f) => (
            <li key={f.file}>
              <a className="gf-link" href={`/brand/${f.file}.svg`}>
                {f.label}
              </a>{" "}
              — {f.use}
            </li>
          ))}
        </ul>
      </section>
      <section className="max-w-4xl">
        <Certificate
          report={report}
          student={student}
          award={{ key: "x", kind: "position" as never, tier: "gold", heading: "Certificate of Excellence", title: "Overall Best in Class", reason: "being the overall best in JSS 2 Gold" }}
          issuedOn="2026-12-12"
        />
      </section>
    </main>
  );
}
