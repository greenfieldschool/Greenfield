import { isValidElement, type ReactNode } from "react";
import { CREST_VIEWBOX, MARK_VIEWBOX, SEAL_VIEWBOX, crestShapes, schoolName, sealShapes, type CrestDetail, type CrestTone, type SchoolSection } from "@/components/ui/logo";

// Standalone SVG files of the crest for printers, embroiderers and sign makers (served by app/brand/[file]).
// Built from the same `crestShapes` as the site, turned into markup by the small serializer below (the drawing only
// uses plain SVG elements, strings and numbers, so a full React renderer isn't needed).

// React prop names that SVG writes with dashes. textLength, lengthAdjust, viewBox and startOffset stay as they are.
const DASHED = new Set([
  "strokeWidth",
  "strokeLinejoin",
  "strokeLinecap",
  "textAnchor",
  "fontSize",
  "fontWeight",
  "fontFamily",
  "letterSpacing"
]);
const dash = (k: string) => (DASHED.has(k) ? k.replace(/[A-Z]/g, (m) => `-${m.toLowerCase()}`) : k);
const esc = (v: string) => v.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;");

function toMarkup(node: ReactNode): string {
  if (node === null || node === undefined || typeof node === "boolean") return "";
  if (typeof node === "string" || typeof node === "number") return esc(String(node));
  if (Array.isArray(node)) return node.map(toMarkup).join("");
  if (!isValidElement(node) || typeof node.type !== "string") return "";
  const { children, style, ...rest } = node.props as Record<string, unknown> & { children?: ReactNode; style?: Record<string, string> };
  const attrs = Object.entries(rest)
    .filter(([, v]) => v !== undefined && v !== null)
    // Older Illustrator/CorelDRAW only read xlink:href, so write both.
    .map(([k, v]) => (k === "href" ? ` href="${esc(String(v))}" xlink:href="${esc(String(v))}"` : ` ${dash(k)}="${esc(String(v))}"`));
  if (style) for (const [k, v] of Object.entries(style)) attrs.push(` ${dash(k)}="${esc(v)}"`);
  return `<${node.type}${attrs.join("")}>${toMarkup(children)}</${node.type}>`;
}

export type CrestFile = { file: string; label: string; use: string; kind: "crest" | "seal" | "mark"; tone: CrestTone; detail?: CrestDetail; section?: SchoolSection };

// Every downloadable version, with what it is for (shown in docs/brand.md and the preview).
const CREST_ONLY: CrestFile[] = [
  { file: "greenfield-crest", label: "Crest, colour", use: "Letterheads, signs, banners, prospectus, blazer badges, white or light fabric (from 60mm wide)", kind: "crest", tone: "color" },
  { file: "greenfield-crest-dark", label: "Crest, dark fabric", use: "Embroidery and print on green, navy or black polos, jackets, bags", kind: "crest", tone: "reverse" },
  { file: "greenfield-crest-mono", label: "Crest, one colour", use: "Rubber stamps, engraving, one-colour screen print, photocopies", kind: "crest", tone: "mono" },
  { file: "greenfield-crest-merch", label: "Merch crest, colour", use: "Small embroidery and print on light fabric: polo chests and caps from 60mm, mugs, notebooks", kind: "crest", tone: "color", detail: "merch" },
  { file: "greenfield-crest-merch-dark", label: "Merch crest, dark fabric", use: "Small embroidery on green, navy or black polos, caps and bags (from 60mm)", kind: "crest", tone: "reverse", detail: "merch" },
  { file: "greenfield-crest-merch-mono", label: "Merch crest, one colour", use: "One-thread embroidery, one-colour heat transfer or vinyl, small stamps", kind: "crest", tone: "mono", detail: "merch" }
];

// The seal carries the name round its ring: GREENFIELD SCHOOL for the whole school, creche and primary, and
// GREENFIELD COLLEGE for the secondary section.
const SEAL_FILES: CrestFile[] = [
  { file: "greenfield-seal", label: "Seal, colour", use: "Certificates, report cards, official letters, medals", kind: "seal", tone: "color" },
  { file: "greenfield-seal-dark", label: "Seal, dark background", use: "Print or embroidery on green, navy or black", kind: "seal", tone: "reverse" },
  { file: "greenfield-seal-mono", label: "Seal, one colour", use: "Official rubber stamps, embossing, engraving, photocopies", kind: "seal", tone: "mono" }
];
const COLLEGE_SEAL_FILES: CrestFile[] = SEAL_FILES.map((f) => ({
  ...f,
  file: f.file.replace("greenfield-seal", "greenfield-college-seal"),
  label: `College ${f.label.charAt(0).toLowerCase()}${f.label.slice(1)}`,
  use: `Secondary section: ${f.use.charAt(0).toLowerCase()}${f.use.slice(1)}`,
  section: "secondary" as const
}));

const MARK_FILES: CrestFile[] = [
  { file: "greenfield-mark", label: "Shield, colour", use: "Very small spots: pens, badges, ID cards, profile pictures, embroidery under 60mm", kind: "mark", tone: "color" },
  { file: "greenfield-mark-dark", label: "Shield, dark fabric", use: "Small spots on dark fabric: caps, sleeves, lanyards", kind: "mark", tone: "reverse" },
  { file: "greenfield-mark-mono", label: "Shield, one colour", use: "Small stamps, embossing, laser engraving", kind: "mark", tone: "mono" }
];

export const CREST_FILES: CrestFile[] = [...CREST_ONLY, ...SEAL_FILES, ...COLLEGE_SEAL_FILES, ...MARK_FILES];

export function crestSvg({ kind, tone, detail = "full", section }: Pick<CrestFile, "kind" | "tone" | "detail" | "section">) {
  const viewBox = kind === "seal" ? SEAL_VIEWBOX : kind === "crest" ? CREST_VIEWBOX : MARK_VIEWBOX;
  const [, , w, h] = viewBox.split(" ").map(Number);
  // 1 unit = 1px; files are vector, so printers scale them freely. Text uses Fraunces and Plus Jakarta Sans
  // (free from Google Fonts); printers should convert text to outlines before production.
  const body = toMarkup(
    kind === "seal"
      ? sealShapes({ uid: "seal", tone, fonts: "file", section })
      : crestShapes({ words: kind === "crest", ribbonId: "ribbon", tone, fonts: "file", detail })
  );
  const title = kind === "seal" ? `${schoolName(section)} seal` : "Greenfield crest";
  return (
    `<?xml version="1.0" encoding="UTF-8"?>\n` +
    `<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" viewBox="${viewBox}" width="${w * 4}" height="${h * 4}">` +
    `<title>${title}</title>${body}</svg>\n`
  );
}
