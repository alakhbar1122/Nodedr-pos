export function BrandFooter({ className }: { className?: string }) {
  return (
    <div className={`flex flex-col items-start gap-1 text-foreground/60 ${className ?? ""}`}>
      <span className="text-[10px] leading-none">Developed by</span>
      <span className="text-sm font-semibold tracking-wide text-foreground">SWIK TECH</span>
    </div>
  );
}
