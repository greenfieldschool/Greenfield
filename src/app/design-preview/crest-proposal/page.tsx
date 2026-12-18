import { readFileSync } from "fs";
import { Fraunces } from "next/font/google";
import path from "path";
import type { CSSProperties, ReactNode } from "react";
import { Crest, LogoMark, Seal } from "@/components/ui/logo";
import { CrestBefore, LogoMarkBefore } from "../logo/before";
import { OptionA, OptionB, OptionC } from "../logo-options/options";
import { ConceptDShield, ConceptEShield, Seal as DraftSeal } from "../logo-options/round2";

// Dev-only print page for the crest proposal (docs/proposals/greenfield-crest-proposal.pdf). Print it to A4 PDF with
// headless Chrome (see the brand-logo skill). Drawings come from the live crest code, so the PDF always matches the site.

function dataUri(file: string, type: string) {
  const b64 = readFileSync(path.join(process.cwd(), "docs/brand-history", file)).toString("base64");
  return `data:${type};base64,${b64}`;
}

const GREEN = "#0B3D2E";
const GOLD = "#9A6B0E";
// Loaded here as well as in the root layout, so the headings are certain to print in Fraunces.
const fraunces = Fraunces({ subsets: ["latin"], display: "block" });
const SERIF: CSSProperties = { fontFamily: fraunces.style.fontFamily };
const GREY: CSSProperties = { filter: "grayscale(1)" };
const COPY: CSSProperties = { filter: "grayscale(1) contrast(5) brightness(1.1)" };

function Page({ children, n }: { children: ReactNode; n?: number }) {
  return (
    <section className="proposal-page relative mx-auto bg-white" style={{ width: 794, height: 1123, padding: "60px 72px 56px" }}>
      {children}
      {n ? (
        <div className="absolute bottom-6 left-[72px] right-[72px] flex justify-between border-t border-slate-200 pt-2 text-[10px] text-slate-400">
          <span>A new crest for Greenfield School · revised 17 December 2026</span>
          <span>{n}</span>
        </div>
      ) : null}
    </section>
  );
}

function Eyebrow({ children }: { children: string }) {
  return (
    <div className="text-[11px] font-bold uppercase tracking-[0.18em]" style={{ color: GOLD }}>
      {children}
    </div>
  );
}

function H1({ children }: { children: ReactNode }) {
  return (
    <h1 className="mb-4 mt-2 text-[26px] font-bold leading-tight" style={{ ...SERIF, color: GREEN }}>
      {children}
    </h1>
  );
}

function H2({ children }: { children: ReactNode }) {
  return (
    <h2 className="mb-2 mt-5 text-[17px] font-bold" style={{ ...SERIF, color: GREEN }}>
      {children}
    </h2>
  );
}

function P({ children, small = false }: { children: ReactNode; small?: boolean }) {
  return <p className={`mb-2 ${small ? "text-[11.5px] leading-[1.45] text-slate-600" : "text-[13px] leading-[1.55] text-slate-800"}`}>{children}</p>;
}

function Table({ head, rows, widths }: { head: string[]; rows: ReactNode[][]; widths?: string[] }) {
  return (
    <table className="mb-2 w-full border-collapse text-[12px] leading-[1.45]">
      <thead>
        <tr>
          {head.map((h, i) => (
            <th key={h} className="px-2.5 py-1.5 text-left font-semibold text-white" style={{ background: GREEN, width: widths?.[i] }}>
              {h}
            </th>
          ))}
        </tr>
      </thead>
      <tbody>
        {rows.map((r, i) => (
          <tr key={i} className={i % 2 ? "bg-white" : "bg-slate-50"}>
            {r.map((c, j) => (
              <td key={j} className="border-b border-slate-200 px-2.5 py-1.5 align-top text-slate-800">
                {c}
              </td>
            ))}
          </tr>
        ))}
      </tbody>
    </table>
  );
}

function Box({ children, gold = false }: { children: ReactNode; gold?: boolean }) {
  return (
    <div
      className="my-3 rounded-r-md border border-l-4 border-slate-200 px-4 py-3 text-[13px] leading-[1.55] text-slate-800"
      style={{ borderLeftColor: gold ? "#C9961A" : GREEN, background: gold ? "#FBF8F1" : "#F2F6F4" }}
    >
      {children}
    </div>
  );
}

function Caption({ children }: { children: ReactNode }) {
  return <div className="mt-1.5 text-center text-[10px] font-bold uppercase tracking-wider text-slate-500">{children}</div>;
}

function Bullets({ items }: { items: ReactNode[] }) {
  return (
    <ul className="mb-2 space-y-1 text-[13px] leading-[1.5] text-slate-800">
      {items.map((it, i) => (
        <li key={i} className="flex gap-2">
          <span style={{ color: "#C9961A" }}>•</span>
          <span>{it}</span>
        </li>
      ))}
    </ul>
  );
}

export default function CrestProposal() {
  const gcs = dataUri("greenfield-comprehensive-badge.svg", "image/svg+xml");
  const sealTest = dataUri("seal-outline-before-after.png", "image/png");
  const Gcs = ({ h }: { h: number }) => (
    // eslint-disable-next-line @next/next/no-img-element
    <img src={gcs} alt="Greenfield Comprehensive Schools badge" style={{ height: h, width: Math.round(h * 0.755) }} />
  );
  const marks: { name: string; big: () => ReactNode; small: () => ReactNode }[] = [
    { name: "Comprehensive Schools oval", big: () => null, small: () => null },
    { name: "Previous crest", big: () => <CrestBefore className="" title="Previous crest" />, small: () => <LogoMarkBefore className="" /> },
    { name: "The light oak", big: () => <Crest className="" />, small: () => <LogoMark className="" /> },
    { name: "The seal", big: () => <Seal className="" />, small: () => <Seal className="" /> }
  ];
  const bigSize = [
    { w: 113, h: 150 },
    { w: 134, h: 150 },
    { w: 107, h: 150 },
    { w: 140, h: 140 }
  ];
  const smallSize = (i: number, h: number) =>
    i === 0 ? { width: Math.round(h * 0.755), height: h } : i === 1 ? { width: Math.round((h * 164) / 222), height: h } : i === 2 ? { width: Math.round((h * 168) / 212), height: h } : { width: h, height: h };

  return (
    <main className="proposal bg-slate-200 py-6 print:bg-white print:py-0">
      <style>{`
        @page { size: A4; margin: 0; }
        @media print { .proposal-page { break-after: page; } .proposal-page:last-of-type { break-after: auto; } }
        @media screen { .proposal-page { margin-bottom: 24px; } }
        .proposal-page svg { display: block; }
        .proposal { -webkit-print-color-adjust: exact; print-color-adjust: exact; }
      `}</style>

      {/* Cover */}
      <Page>
        <Eyebrow>Proposal for the school&apos;s management</Eyebrow>
        <h1 className="mb-2 mt-3 text-[40px] font-bold leading-[1.05]" style={{ ...SERIF, color: GREEN }}>
          A new crest for
          <br />
          Greenfield School
        </h1>
        <div className="text-[13px] text-slate-500">First issued 22 November 2026 · Revised 17 December 2026 · For decision</div>
        <div className="my-5 flex items-center justify-center gap-14">
          <Crest className="h-[210px] w-[150px]" />
          <Seal className="h-[172px] w-[172px]" />
        </div>
        <Box>
          <b>We recommend &ldquo;the light oak&rdquo;:</b> a golden oak that gives off light, rising from an open, ploughed
          field, with the motto <b>Knowledge is Light</b>. It keeps what families already know of Greenfield (the green and
          gold, the shield, the oak and the school&apos;s first motto) and tells the school&apos;s own story in one clear
          picture. It works on a blazer, a report card, a phone screen and a gate sign.
        </Box>
        <P>
          <b>You can already see it at work.</b> The light oak is currently used on the school&apos;s website, portals and
          documents, so this proposal can show how it performs in real use, not only on paper. Using it there does not
          settle the question: if the school chooses differently, every use comes from one drawing and changes back at once.
        </P>
        <H2>What we ask the school to decide</H2>
        <ol className="mb-2 list-decimal space-y-1 pl-5 text-[13px] leading-[1.5] text-slate-800">
          <li>Adopt the light oak as Greenfield&apos;s crest.</li>
          <li>
            Confirm <b>Knowledge is Light</b> as the crest&apos;s motto, with <i>Excellence in Character &amp; Academics</i> kept
            as the school&apos;s strapline on letterheads and the website.
          </li>
          <li>Confirm the seal names: GREENFIELD COLLEGE for the secondary section, GREENFIELD SCHOOL for creche and primary, with no founding year.</li>
          <li>Agree a professional finish and embroidered samples before uniforms or signs are ordered.</li>
          <li>Agree a short announcement to families explaining the new crest.</li>
        </ol>
        <div className="absolute bottom-8 left-[72px] right-[72px] border-t border-slate-200 pt-2 text-[10.5px] leading-[1.5] text-slate-500">
          Inside: where we came from (2) · why the crest helps (3) · why change the crest (4) · the recommendation (5) ·
          what it means for the school (6) · tested where it is really used (7) · the brief (8) · other designs (9) · what we
          ask, and what follows (10).
        </div>
      </Page>

      {/* 3 · Where we came from */}
      <Page n={2}>
        <Eyebrow>1 · Where we came from</Eyebrow>
        <H1>Three marks, and what each passed on</H1>
        <div className="mb-3 mt-4 flex items-end justify-around">
          <div>
            <Gcs h={190} />
            <Caption>Greenfield Comprehensive Schools</Caption>
          </div>
          <div>
            <CrestBefore className="h-[190px] w-[170px]" title="Previous crest" />
            <Caption>Previous crest</Caption>
          </div>
          <div>
            <Crest className="h-[190px] w-[135px]" />
            <Caption>The light oak (proposed)</Caption>
          </div>
        </div>
        <P small>
          The Greenfield Comprehensive Schools badge was redrawn for this document from a small, cropped picture: we
          completed the oval from its measured shape and redrew the lettering to match. If the original artwork is found, it
          should replace our copy in the school&apos;s records.
        </P>
        <H2>What the light oak keeps</H2>
        <Table
          widths={["32%", "68%"]}
          head={["Kept", "From"]}
          rows={[
            [<b key="k">Knowledge is Light</b>, "The motto of the Greenfield Comprehensive Schools badge. Long-standing families and former learners will recognise it."],
            [<b key="g">Green and gold</b>, "Both earlier marks. The bright lime yellow of the oval becomes a deeper gold, which prints and stitches more reliably."],
            [<b key="l">The idea of light</b>, "The oval showed it as a shine across the badge; the oak now gives off real rays of light."],
            [<b key="s">The shield and the oak</b>, "The previous crest, so the new one feels like Greenfield grown up, not a stranger."]
          ]}
        />
        <H2>What we let go, and why</H2>
        <Table
          widths={["32%", "68%"]}
          head={["Let go", "Why"]}
          rows={[
            ["The oval and the GCS letters", "The school's name is now Greenfield School and Greenfield College, so the letters no longer match. The round seal echoes the oval."],
            ["The glossy shine", "A shine can't be stitched, screen-printed or photocopied; in black and white it turns into a grey smudge."],
            ["Words inside the badge", "At phone size they can't be read. The name now sits beside the crest or round the seal."],
            ["The second motto", <><i key="m">Excellence in Character &amp; Academics</i> stays the strapline on letterheads and the website. A crest carries one motto.</>]
          ]}
        />
        <P small>
          The school&apos;s own notes on the previous crest asked for &quot;a dark green background&quot; and &quot;golden
          yellow&quot;. The light oak does both.
        </P>
      </Page>

      {/* 8 · Psychology */}
      <Page n={3}>
        <Eyebrow>2 · Why the crest helps</Eyebrow>
        <H1>Why one clear crest helps families trust the school&apos;s digital tools</H1>
        <P>
          Moving to digital is a change in habit as much as in technology. Parents have to trust a portal with their
          children&apos;s results and their payments; learners have to treat it as part of school. Well-known findings in
          psychology suggest a clear, familiar crest helps with that:
        </P>
        <Table
          widths={["30%", "70%"]}
          head={["What people feel", "How the crest helps"]}
          rows={[
            [<b key="a">&quot;This is really the school&quot;</b>, "When the gate, the blazer, the sign-in page and the notification all carry the same crest, the portal feels like the school itself, not a separate app to be wary of."],
            [<b key="a">Familiar feels safe</b>, "People come to like and trust what they see often (the “mere-exposure effect”¹). Every sign-in, notification and report card repeats the same crest, so the digital tools borrow the trust families already have in the school. This matters most for parents less at ease with technology."],
            [<b key="a">Simple is believed</b>, "Pictures that are quick to take in feel more pleasant and more believable (“processing fluency”²). One tree and one motto can be taken in at a glance, even at icon size."],
            [<b key="a">Well made seems to work well</b>, "People judge a tool that looks carefully made as easier to use (the “aesthetic-usability effect”³). A clean crest and tidy screens make the portal feel dependable, so people are more willing to use it."],
            [<b key="a">&quot;This is my school&quot;</b>, "A sense of belonging at school goes with motivation⁴. A crest a six-year-old can describe (“a golden tree that gives light”) is one learners can own and be proud of."],
            [<b key="a">A daily reminder</b>, "Knowledge is Light appears at every sign-in, so the school's values are seen every day, not once a term."],
            [<b key="a">Change without loss</b>, "Keeping the green and gold, the oak, the shield and the old motto tells long-standing families the school has grown, not become a stranger. People accept change more easily when they can see what stays."]
          ]}
        />
        <Box>
          <b>To get the most from this,</b> tell families once, in plain words, what the new crest means and that real
          messages from the school always come from greenfieldschool.ng with this crest. A short announcement through the
          portal and email would do it.
        </Box>
        <div className="mt-3 border-t border-slate-200 pt-2 text-[10px] leading-[1.5] text-slate-500">
          Sources. ¹ Zajonc, R. B. (1968), Attitudinal effects of mere exposure, <i>Journal of Personality and Social Psychology</i>. ² Reber,
          R., Schwarz, N. &amp; Winkielman, P. (2004), Processing fluency and aesthetic pleasure, <i>Personality and Social Psychology
          Review</i>. ³ Kurosu, M. &amp; Kashimura, K. (1995), Apparent usability vs. inherent usability, <i>CHI &apos;95</i>. ⁴ Goodenow, C.
          (1993), The psychological sense of school membership among adolescents, <i>Psychology in the Schools</i>. These findings
          describe people in general; we have not measured them at Greenfield.
        </div>
      </Page>

      {/* 2 · Why change */}
      <Page n={4}>
        <Eyebrow>3 · Why change the crest</Eyebrow>
        <H1>The crest now lives on phones</H1>
        <P>
          For years, families saw the school&apos;s crest on a blazer, on the gate and once a term on a report card. Today they
          see it many times a week, and mostly on a phone. Each time the school reaches a family through its own digital
          tools, the crest is the first thing they see:
        </P>
        <Table
          widths={["38%", "62%"]}
          head={["Where families now see the crest", "How it is shown"]}
          rows={[
            ["Signing in to the portal", "Full size; it draws itself as the page opens"],
            ["The phone app icon", "About the size of a fingernail, next to every other app"],
            ["Phone notifications", "Tiny, beside the message"],
            ["Emails from the school", "Small, at the top of every email"],
            ["A link shared on WhatsApp", "The picture in the link preview"],
            ["The browser tab", "16 pixels: the smallest place a crest ever appears"],
            ["Report cards and certificates", "Opened on a phone, then printed, often in black and white"]
          ]}
        />
        <H2>A crest drawn for a blazer doesn&apos;t survive a phone</H2>
        <P>
          The previous crest was drawn for certificates. It carried three lines of words inside the shield, two mottos and
          five separate pictures. At app-icon size the words can&apos;t be read and the pictures merge into a green blur.
          Shield, oak, rising sun and scroll also appear on thousands of school crests, so nothing in it said
          &quot;Greenfield&quot;.
        </P>
        <H2>Three logos, one school</H2>
        <P>
          The school has used at least two marks before this one: the green and yellow Greenfield Comprehensive Schools
          oval and the white shield on the certificates. They differ in shape, colour and words, so families met a
          different mark on different things. People recognise an organisation at a glance only when they see the same mark
          every time. One crest everywhere is what the digital tools need: the same picture on the gate, the uniform, the
          portal and the notification tells a parent straight away that this is really the school.
        </P>
        <Box gold>
          <b>In short:</b> the school now meets families mainly on screens. It needs one crest that is clear at fingernail
          size, survives a black-and-white printer, and is the same everywhere. None of the earlier marks could do all three.
        </Box>
      </Page>

      {/* 6 · The light oak explained */}
      <Page n={5}>
        <Eyebrow>4 · The recommendation</Eyebrow>
        <H1>The light oak, explained</H1>
        <div className="mb-4 mt-3 flex items-end justify-between">
          <div>
            <Crest className="h-[150px] w-[107px]" />
            <Caption>Shield with ribbon</Caption>
          </div>
          <div>
            <Seal className="h-[130px] w-[130px]" />
            <Caption>Seal</Caption>
          </div>
          <div>
            <Seal section="secondary" className="h-[130px] w-[130px]" />
            <Caption>Secondary seal</Caption>
          </div>
          <div>
            <Crest tone="mono" className="h-[150px] w-[107px]" />
            <Caption>One colour</Caption>
          </div>
          <div className="rounded-xl p-2.5" style={{ background: GREEN }}>
            <Crest tone="reverse" className="h-[128px] w-[91px]" />
            <div className="mt-1 text-center text-[9px] font-bold uppercase tracking-wider text-white/70">Dark fabric</div>
          </div>
        </div>
        <Table
          widths={["22%", "38%", "40%"]}
          head={["Part", "What it means", "Design reason"]}
          rows={[
            ["Golden oak crown", "Learning that lasts for generations.", "The one warm, bright shape on the green: the eye lands here first."],
            ["Five rays of light", <>Knowledge given out to others; <i key="a">Knowledge is Light</i>.</>, "Five strong rays, not many thin ones, so they still stitch and print small."],
            ["Trunk rising, roots spread", "Character: what holds a person up.", "White on green for strong contrast; the roots plant the tree in the ground."],
            ["Three rows of a ploughed field", "Open ground where anyone, from any background, can grow.", "Simple lines that stitch well and read as a field, not a road."],
            ["Shield and ribbon", "A school, with its motto.", "Familiar to families; the only words on the crest are the motto."]
          ]}
        />
        <H2>Which version goes where</H2>
        <div className="mb-2 flex items-end gap-4">
          <LogoMark className="h-[64px] w-[51px]" />
          <LogoMark className="h-[40px] w-[32px]" />
          <LogoMark className="h-[24px] w-[19px]" />
          <LogoMark className="h-[16px] w-[13px]" />
          <span className="pb-0.5 text-[11.5px] text-slate-600">Small versions (app icon down to browser tab) drop the branches and use three rays.</span>
        </div>
        <Table
          widths={["40%", "60%"]}
          head={["Version", "Used on"]}
          rows={[
            ["Shield with ribbon", "Website, sign-in pages, letterheads, signs, prospectus, blazer badges"],
            ["Seal: GREENFIELD SCHOOL", "Creche and primary report cards and certificates, official stamps, medals"],
            ["Seal: GREENFIELD COLLEGE", "Secondary report cards and certificates"],
            ["Shield without ribbon, simplified", "Phone app icon, notifications, emails, browser tab, small embroidery (caps), social media photo"],
            ["One colour; white and gold on green", "Stamps, engraving, photocopies; dark polos, bags and caps"]
          ]}
        />
        <P small>Print files for every version are at greenfieldschool.ng/brand, with sizes and colours in the school&apos;s brand sheet.</P>
      </Page>

      {/* 7 · Impact */}
      <Page n={6}>
        <Eyebrow>5 · What it means for the school</Eyebrow>
        <H1>The impact on the school</H1>
        <Table
          widths={["27%", "73%"]}
          head={["Area", "What changes"]}
          rows={[
            [<b key="a">First impressions and admissions</b>, "Most new families first meet the school on a phone: a shared link, the website, a WhatsApp preview. A clean, distinctive crest says, before a word is read, that this is a well-run school."],
            [<b key="a">Trust in the portal and messages</b>, "Families learn that the real school always looks the same. That makes the portal feel like part of the school, and makes a fake message or payment request easier to spot."],
            [<b key="a">Report cards and certificates</b>, "Every report card and certificate carries the same seal, with the right name for each section, and stays clear when printed or photocopied in black and white."],
            [<b key="a">Uniforms and merchandise</b>, "Flat colours, three inks and a simple shape: easier and cheaper to stitch and print, and the same from one supplier to the next."],
            [<b key="a">Staff time</b>, "One master drawing feeds the website, portals, app icons, emails, report cards, certificates and print files. A change is made once and appears everywhere."],
            [<b key="a">Cost to families</b>, "None. Existing uniforms are worn out over time; nobody has to buy new ones."]
          ]}
        />
        <H2>Risks, and how we handle them</H2>
        <Table
          widths={["35%", "65%"]}
          head={["Risk", "How it is handled"]}
          rows={[
            ["It is already in use, mid-term", "Report cards printed before 11 December carry the previous crest; anything printed since carries the seal. Both are genuine."],
            ["Phones keep old icons for a while", "Phones refresh the icon over time; removing the portal from the home screen and adding it again shows the new one at once."],
            ["Old print-file links", "The old college crest files were removed. Suppliers should use the files at greenfieldschool.ng/brand."],
            ["The artwork is still a draft", "A professional finish (page 10). Because every use comes from one drawing, the finished version replaces it everywhere at once."],
            ["Smallest stitched sizes are estimates", "Embroidered samples at 60mm and 75mm before any large order."]
          ]}
        />
      </Page>

      {/* 4 · Tested */}
      <Page n={7}>
        <Eyebrow>6 · Tested where it is really used</Eyebrow>
        <H1>How each mark holds up where it is really used</H1>
        <div className="grid grid-cols-[86px_repeat(4,1fr)] items-center gap-x-2 gap-y-3 text-center">
          <div />
          {marks.map((m) => (
            <div key={m.name} className="text-[10px] font-bold uppercase leading-tight tracking-wide text-slate-600">
              {m.name}
            </div>
          ))}
          <div className="text-left text-[11px] font-semibold text-slate-700">As drawn</div>
          {marks.map((m, i) => (
            <div key={m.name} className="flex justify-center">
              <div style={{ width: bigSize[i].w * 0.6, height: bigSize[i].h * 0.6 }} className="[&>*]:h-full [&>*]:w-full">
                {i === 0 ? <Gcs h={bigSize[i].h * 0.6} /> : m.big()}
              </div>
            </div>
          ))}
          <div className="text-left text-[11px] font-semibold text-slate-700">App icon, notification, tab</div>
          {marks.map((m, i) => (
            <div key={m.name} className="flex items-end justify-center gap-2">
              {[40, 24, 16].map((h) => (
                <div key={h} style={smallSize(i, h)} className="[&>*]:h-full [&>*]:w-full">
                  {i === 0 ? <Gcs h={h} /> : m.small()}
                </div>
              ))}
            </div>
          ))}
          <div className="text-left text-[11px] font-semibold text-slate-700">Black-and-white printer</div>
          {marks.map((m, i) => (
            <div key={m.name} className="flex justify-center" style={GREY}>
              <div style={{ width: bigSize[i].w * 0.52, height: bigSize[i].h * 0.52 }} className="[&>*]:h-full [&>*]:w-full">
                {i === 0 ? <Gcs h={bigSize[i].h * 0.52} /> : m.big()}
              </div>
            </div>
          ))}
          <div className="text-left text-[11px] font-semibold text-slate-700">Poor photocopy</div>
          {marks.map((m, i) => (
            <div key={m.name} className="flex justify-center" style={COPY}>
              <div style={{ width: bigSize[i].w * 0.52, height: bigSize[i].h * 0.52 }} className="[&>*]:h-full [&>*]:w-full">
                {i === 0 ? <Gcs h={bigSize[i].h * 0.52} /> : m.big()}
              </div>
            </div>
          ))}
        </div>
        <H2>What the tests show</H2>
        <Table
          widths={["26%", "74%"]}
          head={["Mark", "Result"]}
          rows={[
            ["Comprehensive Schools oval", "At icon size, a plain green oval; the words can't be read. The shine turns grey in print."],
            ["Previous crest", "Its small version has to drop the words, sun and ribbon, so it looks like a different badge."],
            ["The light oak", "Still a tree at 16 pixels. Gold on dark green holds in grey and on a poor copy."],
            ["The seal", "Clear in colour and grey. On a poor photocopy the oak was lost; fixed below."]
          ]}
        />
        <H2>One fix from the tests: the seal</H2>
        {/* eslint-disable-next-line @next/next/no-img-element */}
        <img src={sealTest} alt="The seal before and after the outline, in colour, black and white and photocopied" style={{ width: 470 }} className="mx-auto" />
        <P small>
          Gold on white turns pale grey on a black-and-white printer and disappears on a photocopy, and many parents print
          report cards in black and white. The seal&apos;s tree, rays and field rows now have a thin dark-green edge: in colour
          it reads as a fine outline, in black and white it keeps the tree. Added 17 December 2026.
        </P>
      </Page>

      {/* 5 · Brief */}
      <Page n={8}>
        <Eyebrow>7 · The brief</Eyebrow>
        <H1>Starting from the school&apos;s own story</H1>
        <Box gold>
          Greenfield was founded to help people from any background excel through education. It was born from a love of
          educating people and of giving back to society, to leave a lasting impression that improves the value of
          individual lives. It sets out to give people good character that will help them in future, so they can be the
          best wherever they find themselves, both academically and morally.
        </Box>
        <H2>What the crest has to say</H2>
        <Table
          widths={["38%", "62%"]}
          head={["The school's idea", "How the light oak says it"]}
          rows={[
            [<>People from <b key="a">any background</b> can excel</>, "The open, ploughed field. “Green field” means open ground, full of promise, where anyone can grow."],
            [<>A <b key="a">lasting</b> impression on lives</>, "The oak: the tree that lives for generations. Its roots spread into the field."],
            [<><b key="a">Knowledge</b>, and the love of passing it on</>, <>The light the oak gives off: knowledge shared, not kept. <i key="b">Knowledge is Light.</i></>],
            [<>Be <b key="a">the best</b> anywhere, in character and in learning</>, "The tree grows tall and strong from good roots: character underneath, achievement above."]
          ]}
        />
        <H2>Rules every design had to meet</H2>
        <Table
          widths={["40%", "60%"]}
          head={["Rule", "Why"]}
          rows={[
            ["One picture, one motto", "So people remember it and can describe it."],
            ["Name outside the shield", "Written beside it, or round a seal, so it can always be read."],
            ["Green, gold and white only; flat colour", "Embroidery, screen printing and photocopies can't show shading or gradients."],
            ["Clear when stitched 60mm wide and as a 16-pixel browser icon", "Polo shirts, caps and phones are where most people see it."],
            ["Works in one colour and in black and white", "Rubber stamps, engraving and photocopied report cards."],
            ["Must not look like a religious symbol, another school's crest or a well-known brand", "A school crest must be ours alone, and welcoming to every family."]
          ]}
        />
      </Page>

      {/* 9 · Options */}
      <Page n={9}>
        <Eyebrow>8 · Options considered</Eyebrow>
        <H1>Other designs we drew, and why we did not choose them</H1>
        <P>
          We drew six options in three rounds. The first round came before we had the school&apos;s story; the second was drawn
          from it; the third refined the option the school preferred.
        </P>
        {[
          {
            pics: (
              <>
                <ConceptDShield className="h-[118px] w-[95px]" />
                <DraftSeal picture="D" uid="p-d-seal" className="h-[110px] w-[110px]" />
              </>
            ),
            title: "The seedling and the star",
            text: "A young plant whose two leaves stand for character and academics, reaching for a gold star.",
            why: "clear and simple, but seedling-and-star logos are common in education and eco branding, and it lacks the weight of a school crest. Earlier versions read as a broken heart and as a crescent and star, which taught us to check every design for unintended meanings."
          },
          {
            pics: (
              <>
                <ConceptEShield className="h-[118px] w-[95px]" />
                <DraftSeal picture="E" uid="p-e-seal" motto="KNOWLEDGE IS LIGHT" className="h-[110px] w-[110px]" />
              </>
            ),
            title: "Roots and crown",
            text: "One oak mirrored above and below the ground: many roots joining into one trunk, branches reaching into the light.",
            why: "a strong idea, but busier than the light oak and harder to read when small or stitched. Its best part, the spreading roots, is now in the light oak."
          },
          {
            pics: (
              <>
                <OptionA className="h-[100px] w-[90px]" />
                <OptionB className="h-[92px] w-[92px]" uid="p-b" />
                <OptionC className="h-[100px] w-[75px]" />
              </>
            ),
            title: "Round one: light tree, book seal, “G”",
            text: "Drawn before the brief. The light tree (left) became the recommended design. The seal (middle) used an open book and rising sun. The “G” (right) was the most modern.",
            why: "book-and-sun crests are very common among Nigerian schools; the plain geometric “G” is too close to a well-known technology logo; neither tells the school's story."
          }
        ].map((o) => (
          <div key={o.title} className="flex gap-5 border-t border-slate-200 py-4">
            <div className="flex w-[290px] shrink-0 items-center gap-3">{o.pics}</div>
            <div>
              <h3 className="mb-1 text-[15px] font-bold" style={{ ...SERIF, color: GREEN }}>
                {o.title}
              </h3>
              <P>{o.text}</P>
              <P small>
                <b>Not chosen:</b> {o.why}
              </P>
            </div>
          </div>
        ))}
      </Page>

      {/* 10 · Next steps */}
      <Page n={10}>
        <Eyebrow>9 · What we ask, and what follows</Eyebrow>
        <H1>The decision, and what follows</H1>
        <Table
          widths={["5%", "34%", "17%", "44%"]}
          head={["#", "Step", "Status", "Notes"]}
          rows={[
            ["1", "Adopt the light oak and its motto", "For decision", "This proposal."],
            ["2", "Website, portals and documents", "In use now", "Since 11 December 2026, from one master drawing: website, staff dashboard, parent and learner portal, app icons, emails, notifications, report cards, certificates, print files."],
            ["3", "Seal outline for black-and-white printing", "Ready", "17 December 2026, after the tests on page 7."],
            ["4", "Professional finish", "After decision", "A graphic designer refines the curves and draws custom lettering. This document is their brief."],
            ["5", "Test samples", "After decision", "Embroidered badges at 60mm and 75mm, and a real report card photocopied. Ask a few parents and staff what they see."],
            ["6", "Tell families", "After decision", "A short announcement: what the crest means, and that real messages come from greenfieldschool.ng."],
            ["7", "Uniforms, signs and stationery", "After decision", "Order new stock with the new crest. Existing uniforms are worn out over time."]
          ]}
        />
        <H2>How we will know it worked</H2>
        <Bullets
          items={[
            "A month after the announcement, ask ten parents and ten learners to describe the crest. If most can, it is doing its job.",
            "Over the next two terms, watch whether more families use the portal and turn on phone notifications.",
            "Ask suppliers whether the print files worked first time, and check the first embroidered badges against the samples."
          ]}
        />
        <H2>Open questions for the school</H2>
        <ol className="mb-2 list-decimal space-y-1 pl-5 text-[13px] leading-[1.5] text-slate-800">
          <li>Who signs off the finished artwork, and who briefs the designer and the uniform supplier?</li>
          <li>When should new uniform stock with the new crest start?</li>
          <li>Does anyone still have the original Greenfield Comprehensive Schools artwork, for the school&apos;s records?</li>
        </ol>
        <Box>
          <b>Note on these drawings.</b> The crest now on the site is the drawn version, made to show the idea and test it at real sizes.
          It is not yet final artwork for embroidery; step 4 provides that.
        </Box>
      </Page>
    </main>
  );
}
