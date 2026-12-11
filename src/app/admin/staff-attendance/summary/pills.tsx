import { cn } from "@/lib/cn";

/** A row of quick-range chips that scrolls sideways on phones; the chosen one is marked for screen readers. */
export function PillLinksStatic({ items }: { items: Array<{ key: string; label: string; href: string; active: boolean }> }) {
  return (
    <nav aria-label="Quick ranges" className="-mx-1 flex gap-2 overflow-x-auto px-1 pb-1">
      {items.map((i) => (
        <a
          key={i.key}
          href={i.href}
          aria-current={i.active ? "page" : undefined}
          className={cn(
            "inline-flex h-9 shrink-0 items-center rounded-full border px-3.5 text-sm font-medium transition",
            i.active ? "border-brand-green-300 bg-brand-green-50 text-brand-green-800" : "border-slate-200 bg-white text-slate-700 hover:bg-slate-50"
          )}
        >
          {i.label}
        </a>
      ))}
    </nav>
  );
}
