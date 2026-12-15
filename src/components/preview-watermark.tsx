// Across a report card or certificate that shows a signature before it is given (Preview on Sign results), so a
// preview can't pass for the real, signed copy, on screen or on paper. The page itself explains it in words.
// Sized to the card (container units), so it fits a phone screen, an A4 page and a landscape certificate alike.
export default function PreviewWatermark() {
  return (
    <div
      aria-hidden="true"
      className="pointer-events-none absolute inset-0 z-20 flex items-center justify-center overflow-hidden"
      style={{ containerType: "inline-size" }}
    >
      <span
        className="-rotate-[24deg] whitespace-nowrap rounded-[2cqw] border-red-600/35 font-black uppercase text-red-600/35"
        style={{ fontSize: "6.5cqw", borderWidth: "0.8cqw", padding: "1.2cqw 3cqw", letterSpacing: "0.15em" }}
      >
        Preview · not signed
      </span>
    </div>
  );
}
