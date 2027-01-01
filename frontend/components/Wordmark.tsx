import Image from "next/image";

/** Mech Gadgets logo lockup, with light-on-dark artwork for the dark theme. */
export function Wordmark({ className = "" }: { className?: string }) {
  return (
    <>
      <Image src="/wordmark.png" alt="Mech Gadgets" width={1420} height={425} priority className={`h-auto in-data-[theme=dark]:hidden ${className}`} />
      <Image src="/wordmark-dark.png" alt="Mech Gadgets" width={1420} height={425} priority className={`hidden h-auto in-data-[theme=dark]:block ${className}`} />
    </>
  );
}
