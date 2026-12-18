import { useId } from "react";
import { cn } from "@/lib/cn";

// The Greenfield crest: "the light oak" (approved Dec 2026; docs/proposals/greenfield-crest-proposal.pdf and
// docs/crest-brief.md). A golden oak gives off light (Knowledge is Light; learning that lasts for generations); its
// white trunk rises with spread roots out of an open, ploughed field (anyone, from any background, can grow here). On
// a green shield with a gold edge and the motto ribbon. The school's name sits outside the shield (beside it, or round
// the seal), so the only words on the crest are the motto.
//
// Versions of the same drawing:
// - `Crest`     shield with the "Knowledge is Light" ribbon. Website, logins, footer, letterheads, signs, blazer badges.
// - `Seal`      the oak in a round seal with the name and motto round the ring. Report cards, certificates, stamps.
//               Secondary reads GREENFIELD COLLEGE (SECTION_WORD); creche and primary GREENFIELD SCHOOL.
// - `LogoMark`  the shield without the ribbon, simplified (no branches, three rays, two rows): nav bars, buttons,
//               the browser tab and home-screen icons.
// - `detail="merch"` the shield with ribbon made bolder for small embroidery (polo chests and caps from 60mm).
// - `tone="mono"`    one colour (green, with the paper or fabric showing as white): stamps, engraving, photocopies.
// - `tone="reverse"` for dark fabric: the green shield sits on the fabric and the gold edge and ring carry it.
// Flat green, gold and white only; nothing thinner than ~1.5 units, so it stitches and photocopies (docs/brand.md).
// Plain SVG (no clip paths or gradients), so many can sit on one page and next/og can draw it (app-icon-art.tsx).
// Print files: /brand/<name>.svg (app/brand/[file]/route.ts, lib/crest-svg.ts).

export type CrestTone = "color" | "mono" | "reverse";
export type CrestDetail = "full" | "merch";

export const CREST = {
  // The name, written beside the crest or round the seal ("GREENFIELD" + the section word). The ribbon carries the
  // crest's one motto; "Excellence in Character & Academics" is the strapline for letterheads and the website.
  name: ["GREENFIELD", "SCHOOL"],
  motto: "Excellence in Character & Academics",
  ribbon: "KNOWLEDGE IS LIGHT"
} as const;

// Sections match the database's `school_level` enum (classes.level).
export type SchoolSection = "creche" | "primary" | "secondary";
// The second word of the name for each section. Secondary pupils are "Greenfield College" (as on the school's original
// certificate artwork); creche and primary stay "Greenfield School". Used round the seal and in headings.
export const SECTION_WORD: Record<SchoolSection, string> = { creche: "SCHOOL", primary: "SCHOOL", secondary: "COLLEGE" };

const isSection = (v: unknown): v is SchoolSection => v === "creche" || v === "primary" || v === "secondary";
/** The name's second word for a section; the whole-school word when the section is unknown. */
export function crestWord(section?: string | null) {
  return isSection(section) ? SECTION_WORD[section] : CREST.name[1];
}
/** "Greenfield School" / "Greenfield College", for headings next to the crest. */
export function schoolName(section?: string | null) {
  const w = crestWord(section);
  return `Greenfield ${w.charAt(0)}${w.slice(1).toLowerCase()}`;
}

const GREEN = "#0B3D2E";
const GOLD = "#C9961A";
const WHITE = "#FFFFFF";

// field: the shield; edge: its outer rim; line: the thin inner line; crown: the oak's leaves; branch: lines on the
// crown; trunk: trunk and roots; accent: rays and field rows; ribbon / ribbonEdge / ribbonText: the motto ribbon.
type ShieldInk = { field: string; edge: string; line: string; crown: string; branch: string; trunk: string; accent: string; ribbon: string; ribbonEdge: string; ribbonText: string };
const SHIELD_INK: Record<CrestTone, ShieldInk> = {
  color: { field: GREEN, edge: GOLD, line: WHITE, crown: GOLD, branch: GREEN, trunk: WHITE, accent: GOLD, ribbon: WHITE, ribbonEdge: GOLD, ribbonText: GREEN },
  mono: { field: GREEN, edge: GREEN, line: WHITE, crown: WHITE, branch: GREEN, trunk: WHITE, accent: WHITE, ribbon: WHITE, ribbonEdge: GREEN, ribbonText: GREEN },
  reverse: { field: GREEN, edge: GOLD, line: WHITE, crown: GOLD, branch: GREEN, trunk: WHITE, accent: GOLD, ribbon: WHITE, ribbonEdge: GOLD, ribbonText: GREEN }
};
// The oak on white paper (inside the seal): green trunk, white branches on the gold crown. Gold on white turns pale
// grey on a black-and-white printer and vanishes on a photocopy, so on paper the gold parts (crown, rays, field rows)
// get a thin green `outline`; in colour it reads as a fine edge, in black and white it keeps the tree's shape.
type OakInk = { crown: string; branch: string; trunk: string; accent: string; outline?: string };
const PAPER_INK: Record<CrestTone, OakInk> = {
  color: { crown: GOLD, branch: WHITE, trunk: GREEN, accent: GOLD, outline: GREEN },
  mono: { crown: GREEN, branch: WHITE, trunk: GREEN, accent: GREEN },
  reverse: { crown: GOLD, branch: WHITE, trunk: GREEN, accent: GOLD, outline: GREEN }
};
// Outline width in the oak's own units (the seal draws the oak at 0.62, so ~1.9 seal units: ~0.2mm on a report card).
const OAK_OUTLINE = 3;

// Fonts: the app uses the site's loaded fonts; standalone files (print, merch) name the fonts directly.
export type CrestFonts = "app" | "file";
const FONTS: Record<CrestFonts, { serif: string; sans: string }> = {
  app: {
    serif: "var(--font-display), Georgia, 'Times New Roman', serif",
    sans: "var(--font-sans), 'Helvetica Neue', Arial, sans-serif"
  },
  file: { serif: "Fraunces, Georgia, 'Times New Roman', serif", sans: "'Plus Jakarta Sans', 'Helvetica Neue', Arial, sans-serif" }
};

// Shield with ribbon, cropped to the drawing.
export const CREST_VIEWBOX = "16 8 168 236";
export const CREST_RATIO = 236 / 168;
// The small mark: the shield on its own.
export const MARK_VIEWBOX = "16 8 168 212";
export const MARK_RATIO = 212 / 168;
export const SEAL_VIEWBOX = "0 0 220 220";

// A shield with a flat top and a pointed base. The path starts at the top centre, so the animation can draw the gold
// edge outwards from there down both sides (see .gf-crest-anim [data-part="edge"]).
export const SHIELD = "M100 16H176V104C176 158 144 192 100 212C56 192 24 158 24 104V16Z";
// The picture sits inside the shield's thin inner line, scaled to 88% round the shield's middle.
const INSET = "translate(100 112) scale(0.88) translate(-100 -112)";
const RIBBON = "M22 206Q100 226 178 206V228Q100 248 22 228Z";
const RIBBON_TEXT_PATH = "M30 222Q100 241 170 222";

const f = (n: number) => n.toFixed(2);

function star(cx: number, cy: number, r: number) {
  const pts: string[] = [];
  for (let i = 0; i < 10; i++) {
    const rad = i % 2 === 0 ? r : r * 0.45;
    const a = (Math.PI / 5) * i - Math.PI / 2;
    pts.push(`${f(cx + rad * Math.cos(a))},${f(cy + rad * Math.sin(a))}`);
  }
  return pts.join(" ");
}

// The oak's crown: wider than tall, lobed all round, centred on (cx, cy). One path, so it stitches as one shape.
function oak(cx: number, cy: number, rx: number, ry: number, lobes: number, lobeR: number) {
  let d = "";
  for (let i = 0; i <= lobes; i++) {
    const a = (Math.PI * 2 * i) / lobes - Math.PI / 2;
    const x = f(cx + rx * Math.cos(a));
    const y = f(cy + ry * Math.sin(a));
    d += i === 0 ? `M${x} ${y}` : `A${lobeR} ${lobeR} 0 0 1 ${x} ${y}`;
  }
  return d + "Z";
}
// Rays of light round the top of the crown: tapered wedges a fixed gap outside its edge (strong, not hairlines). One
// path per ray, each with its distance from the middle ray (`order`), so the animation can light them centre-out.
function halo(cx: number, cy: number, rx: number, ry: number, gap: number, len: number, degs: number[], half: number) {
  return degs.map((deg) => {
    const a = (deg * Math.PI) / 180;
    const w = (half * Math.PI) / 180;
    const edge = (rx * ry) / Math.sqrt((ry * Math.cos(a)) ** 2 + (rx * Math.sin(a)) ** 2);
    const p = (r: number, ang: number) => `${f(cx + r * Math.cos(ang))} ${f(cy + r * Math.sin(ang))}`;
    return { d: `M${p(edge + gap, a)}L${p(edge + gap + len, a - w)}L${p(edge + gap + len, a + w)}Z`, order: Math.round(Math.abs(deg + 90) / 30) };
  });
}

// The light oak, drawn in a 200-wide box (crown centred on 100, 92). `small` drops the branches, keeps three rays and
// two rows, and thickens everything, for icons and the browser tab. `bold` is the merch weight.
function lightOak(ink: OakInk, { small = false, bold = false }: { small?: boolean; bold?: boolean } = {}) {
  const rows = small
    ? "M38 182Q100 164 162 182M60 198Q100 186 140 198"
    : "M40 180Q100 166 160 180M54 193Q100 182 146 193M70 205Q100 197 130 205";
  const rowWidth = small ? 7 : bold ? 5.5 : 4.5;
  const o = ink.outline;
  const trunk = small
    ? "M80 174C89 171 94 165 95 156C96 146 96 136 95.5 122H104.5C104 136 104 146 105 156C106 165 111 171 120 174Z"
    : bold
      ? "M81 174C89.5 171 94.5 166 95.5 157C96.5 147 96.6 137 96.2 124H103.8C103.4 137 103.5 147 104.5 157C105.5 166 110.5 171 119 174Z"
      : "M82 174C90 171 95 166 96 157C97 147 97.2 137 97 124H103C102.8 137 103 147 104 157C105 166 110 171 118 174Z";
  return (
    <g>
      {/* The field: open ground, ploughed into rows (drawn left to right, row by row, in the animation). */}
      {o ? <path data-part="hill" d={rows} pathLength={1} fill="none" stroke={o} strokeWidth={rowWidth + OAK_OUTLINE} strokeLinecap="round" /> : null}
      <path data-part="hill" d={rows} pathLength={1} fill="none" stroke={ink.accent} strokeWidth={rowWidth} strokeLinecap="round" />
      {/* The light the oak gives off. */}
      <g data-part="rays" fill={ink.accent} stroke={o ?? "none"} strokeWidth={o ? OAK_OUTLINE * 0.8 : undefined} strokeLinejoin="round">
        {halo(100, 92, 46, 34, 9, small ? 18 : bold ? 16 : 15, small ? [-145, -90, -35] : [-150, -120, -90, -60, -30], small ? 9 : bold ? 7 : 6).map((r) => (
          <path key={r.d} data-ray={r.order} d={r.d} />
        ))}
      </g>
      {/* The tree: the trunk rising out of the field with its roots spread, then the gold crown with its branches. */}
      <path data-part="trunk" d={trunk} fill={ink.trunk} />
      <g data-part="crown">
        <path d={oak(100, 92, 46, 34, small ? 9 : 13, small ? 18 : 13)} fill={ink.crown} stroke={o ?? "none"} strokeWidth={o ? OAK_OUTLINE : undefined} strokeLinejoin="round" />
        {small ? null : (
          <path d="M100 126V96M100 116L84 101M100 111L116 96" fill="none" stroke={ink.branch} strokeWidth={bold ? 5.2 : 4.2} strokeLinecap="round" />
        )}
      </g>
    </g>
  );
}

// The shield, and with `words` the motto ribbon. Called as a function (not a component), and grouped with <g> rather
// than fragments, so next/og can render it inside <svg>. `ribbonId` must be unique on the page (the ribbon words
// follow a curve referred to by id). `data-part` names each piece for the CSS animation (.gf-crest-anim in
// globals.css); it changes nothing in the drawing.
export function crestShapes({
  words,
  ribbonId = "gf-crest-ribbon",
  tone = "color",
  fonts = "app",
  detail = "full"
}: {
  words: boolean;
  ribbonId?: string;
  tone?: CrestTone;
  fonts?: CrestFonts;
  detail?: CrestDetail;
}) {
  const c = SHIELD_INK[tone];
  const small = !words;
  const bold = words && detail === "merch";
  const edge = small ? 9 : bold ? 8 : 6;
  return (
    <g>
      <path data-part="field" d={SHIELD} fill={c.field} stroke="none" />
      <path data-part="edge" d={SHIELD} pathLength={1} fill="none" stroke={c.edge} strokeWidth={edge} strokeLinejoin="round" />
      <g transform={INSET}>
        {small ? null : <path data-part="line" d={SHIELD} fill="none" stroke={c.line} strokeWidth={bold ? 2.6 : 2} strokeLinejoin="round" />}
        {lightOak(c, { small, bold })}
      </g>
      {words ? (
        <g>
          <path data-part="ribbon" d={RIBBON} fill={c.ribbon} stroke={c.ribbonEdge} strokeWidth={bold ? 4 : 3} strokeLinejoin="round" />
          <path id={ribbonId} d={RIBBON_TEXT_PATH} fill="none" />
          {/* Held to the ribbon's clear middle whatever font loads. */}
          <text
            data-part="ribbon-words"
            fill={c.ribbonText}
            textAnchor="middle"
            fontSize={bold ? 14 : 12.5}
            fontWeight={800}
            textLength={bold ? 134 : 128}
            lengthAdjust="spacingAndGlyphs"
            style={{ fontFamily: FONTS[fonts].sans }}
          >
            <textPath href={`#${ribbonId}`} startOffset="50%">
              {CREST.ribbon}
            </textPath>
          </text>
        </g>
      ) : null}
    </g>
  );
}

// The seal: the oak on white inside a green ring, with the name over the top and the motto round the bottom.
// `uid` must be unique on the page (the words follow curves referred to by id).
export function sealShapes({
  uid = "gf-seal",
  tone = "color",
  fonts = "app",
  section
}: {
  uid?: string;
  tone?: CrestTone;
  fonts?: CrestFonts;
  /** creche / primary / secondary: GREENFIELD SCHOOL or GREENFIELD COLLEGE. Leave out for the whole school. */
  section?: string | null;
}) {
  const mono = tone === "mono";
  const accent = mono ? WHITE : GOLD;
  const name = `${CREST.name[0]} ${crestWord(section)}`;
  const top = `${uid}-top`;
  const bottom = `${uid}-bottom`;
  return (
    <g>
      <circle cx={110} cy={110} r={106} fill={GREEN} stroke={tone === "reverse" ? GOLD : "none"} strokeWidth={3} />
      <circle cx={110} cy={110} r={101} fill="none" stroke={accent} strokeWidth={2.5} />
      <circle cx={110} cy={110} r={70} fill={WHITE} stroke={mono ? GREEN : GOLD} strokeWidth={4} />
      <path id={top} d="M30 110A80 80 0 0 1 190 110" fill="none" />
      <path id={bottom} d="M17 110A93 93 0 0 0 203 110" fill="none" />
      <text fill={WHITE} fontSize={17} fontWeight={700} textLength={name.length > 17 ? 226 : 214} lengthAdjust="spacingAndGlyphs" style={{ fontFamily: FONTS[fonts].serif }}>
        <textPath href={`#${top}`} startOffset="50%" textAnchor="middle">
          {name}
        </textPath>
      </text>
      <text fill={WHITE} fontSize={11.5} fontWeight={700} textLength={168} lengthAdjust="spacingAndGlyphs" style={{ fontFamily: FONTS[fonts].sans }}>
        <textPath href={`#${bottom}`} startOffset="50%" textAnchor="middle">
          {CREST.ribbon}
        </textPath>
      </text>
      <polygon points={star(21, 116, 4.6)} fill={accent} />
      <polygon points={star(199, 116, 4.6)} fill={accent} />
      <g transform="translate(110 113) scale(0.62) translate(-100 -126)">{lightOak(PAPER_INK[tone])}</g>
    </g>
  );
}

// Shield with the motto ribbon.
export function Crest({
  className,
  title = "Greenfield crest",
  tone = "color",
  detail = "full"
}: {
  className?: string;
  title?: string;
  tone?: CrestTone;
  detail?: CrestDetail;
}) {
  const ribbonId = `gf-ribbon-${useId().replace(/:/g, "")}`;
  return (
    <svg viewBox={CREST_VIEWBOX} className={className ?? "h-28 w-20"} role="img" aria-label={title}>
      {crestShapes({ words: true, ribbonId, tone, detail })}
    </svg>
  );
}

// The round seal, for report cards, certificates and stamps. Pass the pupil's section (classes.level).
export function Seal({ className, title, tone = "color", section }: { className?: string; title?: string; tone?: CrestTone; section?: string | null }) {
  const uid = `gf-seal-${useId().replace(/:/g, "")}`;
  return (
    <svg viewBox={SEAL_VIEWBOX} className={className ?? "h-24 w-24"} role="img" aria-label={title ?? `${schoolName(section)} seal`}>
      {sealShapes({ uid, tone, section })}
    </svg>
  );
}

// The shield without the ribbon, simplified for small sizes. `inverted` is kept for older callers: the gold-edged green
// shield reads on both light and dark backgrounds, so it draws the same either way.
export function LogoMark({ className, tone = "color" }: { className?: string; inverted?: boolean; tone?: CrestTone }) {
  return (
    <svg viewBox={MARK_VIEWBOX} className={className ?? "h-10 w-8"} aria-hidden="true">
      {crestShapes({ words: false, tone })}
    </svg>
  );
}

export function Logo({
  className,
  inverted,
  subtitle = "School"
}: {
  className?: string;
  inverted?: boolean;
  subtitle?: string;
}) {
  return (
    <span className={cn("gf-logo-hover inline-flex items-center gap-2.5", className)}>
      <LogoMark className="h-10 w-8 shrink-0" />
      <span className="leading-none">
        <span className={cn("block font-display text-[1.15rem] font-semibold", inverted ? "text-white" : "text-brand-green")}>
          Greenfield
        </span>
        <span
          className={cn(
            "mt-0.5 block text-[0.62rem] font-semibold uppercase tracking-[0.22em]",
            inverted ? "text-brand-gold-300" : "text-brand-gold-700"
          )}
        >
          {subtitle}
        </span>
      </span>
    </span>
  );
}

// Login screens: the full crest assembling itself (.gf-crest-anim), with the area's name under it ("Staff dashboard",
// "Parent & student portal"). The animation plays once as the page opens and never delays the form.
export function CrestLockup({
  subtitle,
  inverted,
  align = "center",
  size = "md",
  animate = true
}: {
  subtitle: string;
  inverted?: boolean;
  align?: "center" | "start";
  size?: "sm" | "md";
  animate?: boolean;
}) {
  return (
    <div className={cn("flex flex-col gap-3", align === "center" ? "items-center text-center" : "items-start")}>
      <Crest
        className={cn(
          size === "md" ? "h-32 w-[91px] sm:h-36 sm:w-[103px]" : "h-24 w-[68px]",
          inverted && "drop-shadow-[0_12px_28px_rgba(0,0,0,0.35)]",
          animate && "gf-crest-anim"
        )}
        title="Greenfield crest"
      />
      <span
        className={cn(
          "text-[0.68rem] font-semibold uppercase tracking-[0.24em]",
          inverted ? "text-brand-gold-300" : "text-brand-gold-700",
          animate && "animate-fade-up [animation-delay:1s]"
        )}
      >
        {subtitle}
      </span>
    </div>
  );
}
